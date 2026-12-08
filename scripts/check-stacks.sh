#!/usr/bin/env bash
# Lint every *compose*.yaml in the repo for things that break Portainer git
# stacks or Renovate.
#
#   ./scripts/check-stacks.sh                                  # all compose files
#   ./scripts/check-stacks.sh servarr/plex/plex-compose.yaml   # only these files
#
# ERROR (exit 1):
#   - secrets written literally in the compose file (use ${VAR}, set it in Portainer)
#   - relative bind mounts (./config:/config). Portainer CE clones the repo inside
#     its own container, so Docker cannot see those paths. Use absolute host paths.
# WARN:
#   - image without a tag, or on :latest (Renovate gets no release notes for those)
#   - image tag taken from a variable (Renovate cannot update it)
#   - env_file other than stack.env (only stack.env exists in a git stack)
#   - build: sections (images are not built from the repo here)

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [[ $# -gt 0 ]]; then
  files=("$@")
else
  mapfile -t files < <(find . -path ./.git -prune -o -path ./.portainer-export -prune -o \
    -type f \( -name '*compose*.yaml' -o -name '*compose*.yml' \) -print | sed 's|^\./||' | sort)
fi

if [[ ${#files[@]} -eq 0 ]]; then
  echo "No compose files found."
  exit 0
fi

errors=0
warnings=0

for f in "${files[@]}"; do
  [[ -f $f ]] || { echo "missing: $f"; errors=$((errors + 1)); continue; }

  out="$(awk -v file="$f" '
    function trim(s) { gsub(/^[ \t"'\'']+|[ \t"'\'']+$/, "", s); return s }
    {
      line = $0
      sub(/[ \t]+#.*$/, "", line)          # drop trailing comments
      if (line ~ /^[ \t]*#/) next

      # --- literal secrets: "- KEY=value" or "KEY: value"
      secret = "(PASSWORD|PASSWD|SECRET|TOKEN|API_?KEY|APIKEY|PRIVATE_KEY|PRESHARED_KEY)"
      if (match(line, /^[ \t]*-[ \t]*["'\'']?[A-Za-z0-9_]+=/)) {
        kv = line; sub(/^[ \t]*-[ \t]*["'\'']?/, "", kv)
        key = kv; sub(/=.*/, "", key)
        val = kv; sub(/^[^=]*=/, "", val); val = trim(val)
        if (toupper(key) ~ secret && toupper(key) !~ /_FILE$/ && val != "" && val !~ /^\$/)
          printf "ERROR %s:%d: %s has a literal value; use %s=${%s} and set it on the Portainer stack\n", file, NR, key, key, key
      } else if (match(line, /^[ \t]+[A-Za-z0-9_]+[ \t]*:[ \t]*[^ \t]/)) {
        key = line; sub(/^[ \t]+/, "", key); sub(/[ \t]*:.*/, "", key)
        val = line; sub(/^[^:]*:/, "", val); val = trim(val)
        if (toupper(key) ~ ("^[A-Z0-9_]*" secret "[A-Z0-9_]*$") && toupper(key) !~ /_FILE$/ && val != "" && val !~ /^\$/ && val !~ /^[|>]/)
          printf "ERROR %s:%d: %s has a literal value; use ${%s} and set it on the Portainer stack\n", file, NR, key, key
      }

      # --- relative bind mounts (short and long syntax)
      if (line ~ /^[ \t]*-[ \t]*["'\'']?(\.\.?\/|~\/|\$\{?PWD)/ || line ~ /^[ \t]*source:[ \t]*["'\'']?(\.\.?\/|~\/|\$\{?PWD)/)
        printf "ERROR %s:%d: relative bind mount (%s); use an absolute host path\n", file, NR, trim(line)

      # --- env_file other than stack.env
      if (line ~ /env_file:/ && line !~ /stack\.env/) {
        v = line; sub(/.*env_file:[ \t]*/, "", v)
        if (v != "") printf "WARN  %s:%d: env_file %s; in a git stack only stack.env exists\n", file, NR, trim(v)
        else inenv = 1
        next
      }
      if (inenv) {
        if (line ~ /^[ \t]*-/) {
          if (line !~ /stack\.env/) printf "WARN  %s:%d: env_file entry %s; in a git stack only stack.env exists\n", file, NR, trim(substr(line, index(line, "-") + 1))
          next
        }
        inenv = 0
      }

      # --- build sections
      if (line ~ /^[ \t]+build:/)
        printf "WARN  %s:%d: build: section; build the image elsewhere and reference it by tag\n", file, NR

      # --- image tags
      if (line ~ /^[ \t]+image:/) {
        img = line; sub(/^[ \t]+image:[ \t]*/, "", img); img = trim(img)
        if (img ~ /\$/) { printf "WARN  %s:%d: %s takes its tag from a variable; Renovate cannot update it\n", file, NR, img; next }
        if (img ~ /@sha256:/) next
        ref = img; n = split(ref, parts, "/"); last = parts[n]
        if (last !~ /:/)            printf "WARN  %s:%d: %s has no tag (means :latest)\n", file, NR, img
        else if (last ~ /:latest$/) printf "WARN  %s:%d: %s is on :latest\n", file, NR, img
      }
    }' "$f")"

  if [[ -n $out ]]; then
    echo "$out"
    errors=$((errors + $(grep -c '^ERROR' <<<"$out")))
    warnings=$((warnings + $(grep -c '^WARN' <<<"$out")))
  else
    echo "ok    $f"
  fi
done

echo
echo "$errors error(s), $warnings warning(s)"
[[ $errors -eq 0 ]]
