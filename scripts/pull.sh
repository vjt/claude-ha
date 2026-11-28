#!/usr/bin/env bash
# Pull what HA writes (UI edits, imported blueprints, the .storage mirror)
# into config/. The paths are HA_PULL_PATHS (see env.sh).
#
# Three-way, per file. The base is HA's copy at the last pull or push
# (kept in .git/ha-base; before the first sync, the last commit):
#   - changed on HA only    -> take HA's copy (or delete, if HA deleted it)
#   - changed here only     -> keep yours
#   - changed on both sides -> CONFLICT: nothing is overwritten, exit 1
# config/.storage/ is a read-only mirror: always HA's copy.
#
#   ./scripts/pull.sh       # the normal case (push.sh runs it first)
#   ./scripts/pull.sh -f    # take every file from HA, discarding local edits
# shellcheck source=scripts/env.sh
source "$(dirname "$0")/env.sh"
cd "$REPO"

force=0
[[ ${1:-} == -f ]] && force=1

# .storage holds credentials: never let one land in the tree unless the
# redaction filter is there to strip them on `git add`.
if [[ $HA_PULL_PATHS == *.storage* ]] && ! git config --get filter.redact-secrets.clean >/dev/null; then
  echo "The redact-secrets git filter is not configured: refusing to pull .storage." >&2
  echo "Set it up first (README, \"Credential redaction\")." >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
ha_snapshot "$tmp/ha"

# same A B: same content, or both missing.
same() {
  if [[ -e $1 || -e $2 ]]; then cmp -s "$1" "$2"; fi
}

# base_of F: path of HA's copy of F at the last sync (may not exist).
base_of() {
  if [[ -d $HA_BASE ]]; then
    echo "$HA_BASE/$1"
    return
  fi
  mkdir -p "$(dirname "$tmp/head/$1")"
  git show "HEAD:config/$1" >"$tmp/head/$1" 2>/dev/null || rm -f "$tmp/head/$1"
  echo "$tmp/head/$1"
}

conflicts=0
while IFS= read -r -d '' f; do
  f="${f#./}"
  ours="config/$f"
  theirs="$tmp/ha/$f"
  same "$theirs" "$ours" && continue
  base="$(base_of "$f")"
  if (( force )) || [[ $f == .storage/* ]] || same "$ours" "$base"; then
    if [[ -e $theirs ]]; then
      mkdir -p "$(dirname "$ours")"
      cp "$theirs" "$ours"
      echo "pulled    $f"
    else
      rm "$ours"
      echo "deleted   $f (deleted on HA)"
    fi
  elif ! same "$theirs" "$base"; then
    echo "CONFLICT  $f: changed here and on HA since the last sync" >&2
    [[ -e $ours ]] || ours=/dev/null
    [[ -e $theirs ]] || theirs=/dev/null
    diff -u -L "local/$f" -L "ha/$f" "$ours" "$theirs" >&2 || true
    conflicts=1
  fi
done < <(
  { (cd "$tmp/ha" && find . -type f -print0)
    if [[ -d $HA_BASE ]]; then (cd "$HA_BASE" && find . -type f -print0); fi
  } | sort -zu
)

if (( conflicts )); then
  cat >&2 <<'EOF'

Nothing was overwritten. To take HA's side first and replay your edits on top:
  git stash push -u -- config ':!config/.storage'
  ./scripts/pull.sh -f && git add config && git commit -m "Sync drift from HA"
  git stash pop    # resolve as any git merge, then push
EOF
  exit 1
fi

rm -rf "$HA_BASE"
mv "$tmp/ha" "$HA_BASE"
