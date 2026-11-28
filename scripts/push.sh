#!/usr/bin/env bash
# Push config/ to HA, then run HA's config check. Reloading is up to you:
# push, check, then a targeted reload (see CLAUDE.md).
#
# Pulls first, so an edit made in HA's UI is never overwritten: a file
# changed on both sides stops the push. Sends every file git sees under
# config/ (tracked or new, minus .gitignore, so never secrets.yaml) except
# .storage/, which is never written back.
#
# tar never deletes: files removed here since the last commit are listed
# with the command that removes them on HA.
# shellcheck source=scripts/env.sh
source "$(dirname "$0")/env.sh"
cd "$REPO"

"$REPO/scripts/pull.sh" || { echo "Push aborted." >&2; exit 1; }

files=()
while IFS= read -r -d '' f; do
  [[ -e $f ]] && files+=("${f#config/}")
done < <(git ls-files -z --cached --others --exclude-standard -- config ':!config/.storage')
(( ${#files[@]} )) || { echo "Nothing to push under config/." >&2; exit 1; }

echo "Pushing ${#files[@]} files to $HA_HOST:$HA_CONFIG_DIR"
printf '%s\0' "${files[@]}" \
  | (cd config && tar cf - --null -T -) \
  | ha_ssh "tar xf - -C '$HA_CONFIG_DIR'"

# What HA has now is the base of the next pull.
rm -rf "$HA_BASE.new"
ha_snapshot "$HA_BASE.new"
rm -rf "$HA_BASE"
mv "$HA_BASE.new" "$HA_BASE"

if git rev-parse -q --verify HEAD >/dev/null; then
  gone="$(git diff --name-only --no-renames --diff-filter=D HEAD -- config ':!config/.storage')"
  if [[ -n $gone ]]; then
    echo "Removed here, still on HA (tar never deletes):"
    while IFS= read -r f; do
      echo "  ./scripts/ha-ssh rm '$HA_CONFIG_DIR/${f#config/}'"
    done <<<"$gone"
  fi
fi

echo "Checking the configuration..."
ha_ssh ha core check

# Your installation's own steps after a good push (HOUSE.md says what they
# are): an executable local/post-push, which upstream never ships.
if [[ -x $REPO/local/post-push ]]; then
  echo "Running local/post-push..."
  "$REPO/local/post-push"
fi
echo "Pushed and checked. Now reload what changed (CLAUDE.md, \"Reload\")."
