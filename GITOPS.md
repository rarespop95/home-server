# GitOps: Portainer git stacks + Renovate

Every compose file in this repo is deployed by Portainer as a **git stack**
with GitOps polling. Renovate opens PRs for image updates; merging a PR to
`main` redeploys that stack on the next poll.

```
merge PR on GitHub ──► main changes ──► Portainer polls (5 min) ──► stack redeployed
        ▲
Renovate PR (Saturday morning)
```

## Compose file → Portainer stack

One compose file = one Portainer stack. **Keep each stack's current name.**
Portainer uses it as the compose project name, which names the networks and
named volumes (`<stack>_<volume>`), so a new name means new, empty volumes.

| Host | Compose path in Portainer | Stack name |
|------|---------------------------|------------|
| servarr | `servarr/servarr-compose.yaml` | `arr_services` (creates network `arr_services_servarrnetwork`) |
| servarr | `servarr/other/other-composer.yaml` | `other` |
| servarr | `servarr/plex/plex-compose.yaml` | `plex` |
| servarr | `servarr/jellyfin/jellyfin-compose.yaml` | `jellyfin` |
| cloud | `cloud/cloud-compose.yaml` | `nextcloud` |
| cloud | `cloud/immich-compose.yaml` | `immich` |
| cloud | `cloud/other-compose.yaml` | `other` |
| monitoring | `monitoring/monitoring-compose.yaml` | `monitor`: **stopped, not migrated to git (creating a git stack would start it)**. Replaced by Beszel; Renovate is disabled for this file. Uses named volumes. |
| monitoring | `monitoring/beszel-compose.yaml` | `beszel` (uses named volume `beszel_data`) |

Two stacks are named `other` (servarr and cloud); that is fine, they live in
different Portainer environments.

**arr_services: move two config dirs first.** Today gluetun and qbittorrent
keep their config in Portainer's stack folder (`/data/compose/4/...`); the
compose file now mounts `/docker/gluetun` and `/docker/qbittorrent`. Before
creating the git stack: stop arr_services, then
`cp -a /data/compose/4/gluetun /docker/gluetun` and
`cp -a /data/compose/4/qbittorrent /docker/qbittorrent`, then deploy.

`./scripts/export-portainer-stacks.sh` prints the current names.

When you add a compose file, add a matching `matchFileNames` rule in
`renovate.json` so it gets its own PRs.

## Rules for every compose file

1. **No secrets in the file.** Write `${VAR}`; the value is set on the stack in
   Portainer (Environment variables). The per-folder READMEs list the variables.
2. **Absolute host paths for bind mounts** (`/docker/qbittorrent:/config`).
   Portainer CE clones the repo inside its own container, so `./config` points
   at a path Docker cannot see. Relative path volumes are a Business Edition
   feature.
3. **Pinned image tags** (`qmcgaw/gluetun:v3.40.0`, not `:latest`). Renovate can
   only show release notes when it knows which version runs. Where an image has
   no useful version tags (Plex from linuxserver), pin the digest:
   `lscr.io/linuxserver/plex:latest@sha256:...`.
4. **No image tags from variables** (`${IMMICH_VERSION}`): Renovate cannot
   update them. Write the version in the file.

`./scripts/check-stacks.sh` checks all four and runs in CI on every PR, together
with `docker compose config`, the Renovate config validator and gitleaks.

### Config files that live next to the compose files

`monitoring/folder/*`, `servarr/other/glance/` (the whole folder, to
`/docker/glance`) and `servarr/other/filebrowser-config.yaml` are mounted from
fixed host paths (`/opt/monitoring/...`, `/docker/...`). Portainer CE does not
mount files from the repo, so after changing one of these, copy it to the host
by hand. Glance reloads its config by itself when the files change.

## One-time setup

### 1. Compare the repo with what runs today

```bash
export PORTAINER_URL=https://<portainer-host>:9443
export PORTAINER_TOKEN=ptr_...        # Portainer > My account > Access tokens
./scripts/export-portainer-stacks.sh  # writes .portainer-export/ (gitignored)
diff -u servarr/plex/plex-compose.yaml .portainer-export/<plex-stack>/compose.yaml
```

Bring the repo in line with what really runs before moving any stack.
`.portainer-export/<stack>/stack.env.local` holds that stack's current env
values; you upload it in step 4.

### 2. Fix what `./scripts/check-stacks.sh` reports

Pin each image to the version **running now** (not the newest), so moving a
stack to git does not also update it. `docker inspect <container>` shows the
image and its `org.opencontainers.image.version` label.

### 3. Enable Renovate

Install the Renovate GitHub App (https://github.com/apps/renovate) on this repo
only. Merge its onboarding PR (`renovate.json` is already here). The
**Dependency Dashboard** issue lists everything Renovate tracks, including the
updates waiting for approval.

### 4. Move each stack to a git stack

Create a fine-grained GitHub token first: access to this repo only,
**Contents: Read-only**. Note its expiry date; Portainer stops pulling when it
expires.

Portainer cannot convert an existing stack, so each one is recreated under the
same name. Per stack:

1. Back up its named volumes (bind mounts under `/docker` are untouched):
   ```bash
   docker volume ls --filter label=com.docker.compose.project=<stack>
   docker run --rm -v <volume>:/v -v /root/backup:/b alpine tar czf /b/<volume>.tgz -C /v .
   ```
2. In Portainer, **delete** the old stack.
3. **Add stack > Repository**:
   - Name: the old stack name, exactly
   - Repository URL: `https://github.com/rarespop95/home-server`
   - Repository reference: `refs/heads/main`
   - Compose path: from the table above
   - Authentication: on, GitHub username + the fine-grained token
   - GitOps updates: on, Mechanism **Polling**, interval `5m`
   - Environment variables: load `.portainer-export/<stack>/stack.env.local`
4. Deploy, then check the containers and that the volumes came back.

Suggested order: monitoring/beszel, servarr/other, cloud/other, servarr/jellyfin,
servarr/plex, servarr (arr_services), cloud (nextcloud), cloud/immich last.
Portainer itself stays outside the repo (see README).

## Day to day

- Renovate runs Saturday 00:00–06:59 (Europe/Bucharest).
- **minor/patch/digest**: one PR per compose file, labelled with the host.
- **major**: one PR per image, labelled `major`. Read the release notes in the
  PR body before merging.
- **Immich**: server (cloud) and machine-learning (servarr) always come in one PR,
  labelled `read-release-notes`. Merging it redeploys both hosts. Immich's own
  Postgres image is ignored; follow Immich's upgrade notes for it.
- **Nextcloud majors** and **database majors** (postgres, mariadb, mysql, redis,
  valkey, influxdb) only get a PR after you tick them in the Dependency
  Dashboard. Nextcloud must go one major at a time; databases need a
  dump/restore.
- Merge = deploy. Rollback = revert the merge commit; Portainer redeploys the
  previous tag.
- Nothing automerges yet.
