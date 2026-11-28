# shellcheck shell=bash
# Sourced by every script: repo paths, .env, and the two ways to reach HA
# (SSH to the host for files and the `ha` CLI, REST for the API).

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ -f "$REPO/.env" ]]; then
  set -a
  # shellcheck source=/dev/null
  source "$REPO/.env"
  set +a
fi

: "${HA_HOST:?set HA_HOST in .env (see .env.example)}"
HA_URL="${HA_URL:-http://$HA_HOST:8123}"
HA_SSH_USER="${HA_SSH_USER:-root}"
HA_SSH_PORT="${HA_SSH_PORT:-22222}"
HA_CONFIG_DIR="${HA_CONFIG_DIR:-/mnt/data/supervisor/homeassistant}"
# What HA itself writes: UI-managed YAML, imported blueprints, the .storage mirror.
HA_PULL_PATHS="${HA_PULL_PATHS:-configuration.yaml automations.yaml scripts.yaml scenes.yaml blueprints .storage/core.config_entries}"

# HA's copy of HA_PULL_PATHS at the last pull or push: the base of pull.sh's
# three-way comparison. Local to this clone, never committed.
# shellcheck disable=SC2034  # used by pull.sh and push.sh
HA_BASE="$(git -C "$REPO" rev-parse --absolute-git-dir)/ha-base"

ha_ssh() {
  ssh -o BatchMode=yes -p "$HA_SSH_PORT" "$HA_SSH_USER@$HA_HOST" "$@"
}

# ha_snapshot DIR: copy HA_PULL_PATHS from HA into DIR. The list is split on
# purpose by the remote shell.
ha_snapshot() {
  mkdir -p "$1"
  ha_ssh "tar cf - -C '$HA_CONFIG_DIR' $HA_PULL_PATHS" | tar xf - -C "$1"
}

# ha_api METHOD PATH [JSON]: the token goes in a header file, not on argv.
ha_api() {
  : "${HA_TOKEN:?set HA_TOKEN in .env (a long-lived access token)}"
  local args=(-sS --fail-with-body -X "$1" -H 'Content-Type: application/json')
  [[ $# -ge 3 ]] && args+=(-d "$3")
  curl "${args[@]}" -H @<(printf 'Authorization: Bearer %s\n' "$HA_TOKEN") \
    "$HA_URL/api/$2"
}
