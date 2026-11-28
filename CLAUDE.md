# Home Assistant configuration — operating manual

This repo holds a Home Assistant configuration in git. `config/` mirrors the
config directory on the HA host. You edit files here and push them to HA;
nothing is edited in place on the host.

If `HOUSE.md` exists, read it before anything else: it describes this
installation (people, rooms, entities, conventions). This file is the method
and stays generic. What is yours alone goes in `HOUSE.md` and `local/`
(`local/post-push`, if executable, runs after every good push): upstream
never ships either, so pulling a new version of the method never touches them.

## Access

All settings come from `.env` (see `.env.example`). Never hardcode a host or
a token in a file or a command.

| What | Command |
|---|---|
| Pull HA's changes into `config/` | `./scripts/pull.sh` |
| Push `config/` to HA + config check | `./scripts/push.sh` |
| Shell command on the HA host | `./scripts/ha-ssh <cmd>` |
| REST API | `./scripts/ha-api GET states/<entity_id>` |
| WebSocket API (registries) | `./scripts/ha-ws <type> [key=value ...]` |

- The HA host is reached as root over SSH (port 22222 by default). It has the
  `ha` CLI, `jq` and `tar`. The config directory there is `$HA_CONFIG_DIR`.
- `ha-ws` needs the venv: `python3 -m venv .venv && .venv/bin/pip install -r requirements.txt`.
- Registries live behind the WebSocket API: `config/entity_registry/list`,
  `config/entity_registry/update`, `config/entity_registry/remove`,
  `config/device_registry/list`, `config/area_registry/list`,
  `config/label_registry/list`, `get_states`.

## The work cycle

1. **Pull before editing.** `./scripts/pull.sh`. HA's UI writes
   `automations.yaml`, `scripts.yaml`, `scenes.yaml` and `blueprints/`. If the
   pull brings changes, show them (`git diff`) and commit them as their own
   commit ("Sync drift from HA") before your edit.
2. **Edit locally** with the Edit tool.
3. **Push**: `./scripts/push.sh`. It pulls again (a file changed both here
   and on HA stops it), sends `config/` with tar over SSH, then runs
   `ha core check`. A failed check means the broken file is already on disk on
   HA: fix it and push again now, before anything restarts HA.
4. **Reload only what changed** (table below). Restart only when nothing
   else applies.
5. **Verify**: the entity's state (`ha-api GET states/<id>`), the core log,
   and for an automation its last trace in the UI or its `last_triggered`.
6. **Commit** with a message that says why. One logical change per commit.

### Reload

| Changed | Call |
|---|---|
| automations | `./scripts/ha-api POST services/automation/reload` |
| scripts | `./scripts/ha-api POST services/script/reload` |
| scenes | `./scripts/ha-api POST services/scene/reload` |
| template entities | `./scripts/ha-api POST services/template/reload` (read the gotcha below first) |
| groups, input_* helpers | `services/group/reload`, `services/input_boolean/reload`, ... |
| `homeassistant:` core section, customize | `services/homeassistant/reload_core_config` |
| one integration set up in the UI | `services/homeassistant/reload_config_entry` with `{"entry_id": "..."}` |
| `recorder:`, `http:`, a new YAML integration, `custom_components/` | restart: `./scripts/ha-ssh ha core restart` |

A 200 from a reload means the call was accepted, not that your YAML loaded:
check the core log right after.

## Engineering rules

- **Never round-trip YAML through PyYAML** (or any YAML library). It drops
  comments, reorders keys and mangles `!include`, `!secret` and Jinja
  templates. Edit the text.
- **`.storage/` is read-only.** It is HA's internal state; HA rewrites it
  from memory. Change registries through `ha-ws`, never by editing a file.
  The only exception is the procedure in `docs/storage-surgery.md`, for what
  no API exposes, and only when the user asks for it.
- **Never write to the recorder database.** Read history through the API;
  see `docs/recorder.md`.
- **Reload, don't restart.** A restart takes everything down and fires every
  startup trigger.
- **Before a restart** (or a template reload, or a `.storage` edit), turn off
  the automations that act on presence, alarms, locks or anything else that
  must not fire on a transient state, and turn them back on once HA is up
  and the states have settled.
- **Never install Python packages system-wide.** Use `.venv/`.
- **Secrets stay on HA.** `secrets.yaml` is gitignored and never pushed:
  reference values with `!secret name`, and the user adds the value on HA
  (never paste a secret into a command or a file here). If a diff of
  `config/.storage/` shows a credential in clear, the redaction filter is
  missing a key: fix `scripts/redact-secrets.py` before committing.

## Push gotchas

- **tar never deletes.** A file removed or renamed here stays on HA;
  `push.sh` prints the `rm` for files deleted since the last commit; after
  the commit it can no longer tell. Push a deletion or rename before
  committing it, and run the `rm` it prints.
- **A removed automation leaves an orphan.** It stays in the entity registry
  as `unavailable` with `restored: true`, labels and area included, and
  label-targeted actions and templates still see it. Remove it with
  `ha-ws config/entity_registry/remove`. See `docs/registry-cleanup.md`.
- **Labels live in the registry, not in YAML.** An automation defined in
  YAML gets a label only after HA has loaded it: reload first, then label.
- **A template reload recreates every template entity.** For about a second
  they read `unavailable`, then their new value. An automation triggering on
  `to: "off"` can fire, and one on `from: "off"` misses `unavailable -> on`.
  Give off-triggers a `for:` and give important templates an
  `availability:`.
- **`ha core check` can itself be broken** on a release. If it fails on a
  config you know is valid, use `./scripts/ha-api POST config/core/check_config`.

## Automation rules learned the hard way

- Skip transitions from `unavailable` / `unknown` in anything that notifies
  or acts (a restart or a cloud hiccup produces them).
- A service call that changes a state may block until the new state is
  written. A `wait_for_trigger` after it waits for a transition that already
  happened, and times out. Check the resulting state instead, after a short
  `delay` if the integration settles asynchronously (`wait_template` was
  seen racing a state transition too).
- An automation that follows another entity fires once per change, with no
  retry. If a missed change matters, add one that reconciles at startup and
  on a time pattern.
- Judge an action by its outcome (the state it should produce, or the
  integration's failure event), not by the call returning.

## Logs

- Core: `./scripts/ha-ssh ha core logs` (add `| grep -i <integration>`)
- Supervisor: `./scripts/ha-ssh ha supervisor logs`
- Host, all services: `./scripts/ha-ssh journalctl --no-pager -n 200`
- Strip colours: `| sed 's/\x1b\[[0-9;]*m//g'`

## Commits

- The `.storage` mirror changes whenever HA does; commit it on its own
  ("storage: sync mirror"), after reading the diff for credentials.
- Never commit `.env`, `secrets.yaml`, databases or backups (`.gitignore`
  has them).
