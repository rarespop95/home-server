#!/usr/bin/env bash
# Export what Portainer actually runs today, so it can be compared with the
# compose files in this repo before switching the stacks to git stacks.
#
# Run from the repo root, on any machine that can reach Portainer:
#   export PORTAINER_URL=https://<portainer-host>:9443
#   export PORTAINER_TOKEN=ptr_xxx     # Portainer > My account > Access tokens
#   ./scripts/export-portainer-stacks.sh
#
# For each stack it writes, under .portainer-export/ (gitignored as a whole):
#   <name>/compose.yaml        - the compose file as Portainer has it
#   <name>/stack.env.example   - env var names only
#   <name>/stack.env.local     - env var names AND values (upload this to the git stack)
#
# Then compare, e.g.:
#   diff -u servarr/plex/plex-compose.yaml .portainer-export/plex/compose.yaml
#
# Run on a Docker host, it also lists compose projects started outside Portainer
# (docker compose CLI) and copies them when their compose file is readable.
# Existing <name>/compose.yaml files in the output folder are never overwritten.

set -euo pipefail

PORTAINER_URL="${PORTAINER_URL:-https://localhost:9443}"
: "${PORTAINER_TOKEN:?Set PORTAINER_TOKEN (Portainer > My account > Access tokens)}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/.portainer-export}"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing dependency: $1" >&2; exit 1; }; }
need curl
need jq

# -k: Portainer usually runs with its self-signed certificate on the LAN.
api() { curl -fsSk -H "X-API-Key: $PORTAINER_TOKEN" "$PORTAINER_URL/api/$1"; }

write_env() { # $1 = stack json, $2 = target dir
  if jq -e '(.Env // []) | length > 0' <<<"$1" >/dev/null; then
    jq -r '.Env[] | "\(.name)=\(.value)"' <<<"$1" >"$2/stack.env.local"
    chmod 600 "$2/stack.env.local"
    jq -r '.Env[] | "\(.name)="' <<<"$1" >"$2/stack.env.example"
  fi
}

mkdir -p "$OUT_DIR"
stacks_json="$(api stacks)"
echo "Portainer stacks: $(jq length <<<"$stacks_json")"
echo

exported=0
while read -r s; do
  [[ -z $s ]] && continue
  id="$(jq -r .Id <<<"$s")"
  name="$(jq -r .Name <<<"$s")"
  type="$(jq -r .Type <<<"$s")"
  git_url="$(jq -r '.GitConfig.URL // empty' <<<"$s")"
  extra="$(jq -r '(.AdditionalFiles // []) | join(", ")' <<<"$s")"
  dir="$OUT_DIR/$name"

  if [[ $type != 2 ]]; then echo "skip  $name: not a compose stack (type $type)"; continue; fi
  if [[ -n $git_url ]]; then echo "skip  $name: already a git stack ($git_url)"; continue; fi
  if [[ -e $dir/compose.yaml ]]; then echo "skip  $name: $dir/compose.yaml already exists"; continue; fi

  mkdir -p "$dir"
  api "stacks/$id/file" | jq -r .StackFileContent >"$dir/compose.yaml"
  write_env "$s" "$dir"
  exported=$((exported + 1))
  echo "ok    $name (stack id $id, environment id $(jq -r .EndpointId <<<"$s"))"
  [[ -n $extra ]] && echo "      note: stack also uses additional files: $extra (copy them by hand)"
done < <(jq -c '.[]' <<<"$stacks_json")

echo
echo "Exported $exported stack(s) to $OUT_DIR"

# Compose projects that run on this host but are not Portainer stacks.
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  echo
  echo "Compose projects not managed by Portainer:"
  portainer_names="$(jq -r '.[].Name' <<<"$stacks_json")"
  found=0
  while read -r p; do
    [[ -z $p ]] && continue
    pname="$(jq -r .Name <<<"$p")"
    files="$(jq -r .ConfigFiles <<<"$p")"
    grep -qxF "$pname" <<<"$portainer_names" && continue
    found=1
    echo "  $pname -> $files"
    if [[ $pname == *portainer* ]]; then
      echo "    left out: Portainer should not manage its own stack"
      continue
    fi
    first="${files%%,*}"
    if [[ -r $first && ! -e $OUT_DIR/$pname/compose.yaml ]]; then
      mkdir -p "$OUT_DIR/$pname"
      cp "$first" "$OUT_DIR/$pname/compose.yaml"
      envfile="$(dirname "$first")/.env"
      if [[ -r $envfile ]]; then
        cp "$envfile" "$OUT_DIR/$pname/stack.env.local"
        chmod 600 "$OUT_DIR/$pname/stack.env.local"
        sed -E 's/^([A-Za-z_][A-Za-z0-9_]*)=.*/\1=/' "$envfile" >"$OUT_DIR/$pname/stack.env.example"
      fi
      echo "    copied"
    fi
  done < <(docker compose ls --all --format json 2>/dev/null | jq -c '.[]')
  [[ $found == 0 ]] && echo "  (none)"
else
  echo
  echo "docker compose not available to this user; skipped the check for non-Portainer projects."
fi

echo
echo "Next: diff each export against its file in the repo, then ./scripts/check-stacks.sh"
