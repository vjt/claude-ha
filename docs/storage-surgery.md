# Editing `.storage/` by hand

`.storage/` is where Home Assistant keeps what the UI manages: the entity,
device, area and label registries, config entries, dashboards, helpers. The
rule in this repo is that it is read-only. This page is the exception: the
one procedure for the rare change no API can make, and why each step is
there.

## First, use the API

Almost everything has an API, and the API keeps HA's in-memory state and
the file consistent:

| Want to | Use |
|---|---|
| rename, relabel, move, disable, hide an entity | `ha-ws config/entity_registry/update entity_id=... name=... labels='[...]' area_id=...` |
| delete an entity whose integration no longer provides it | `ha-ws config/entity_registry/remove entity_id=...` |
| detach a device from an integration | `ha-ws config/device_registry/remove_config_entry device_id=... config_entry_id=...` |
| areas, labels, floors | `config/area_registry/*`, `config/label_registry/*`, `config/floor_registry/*` |
| delete an integration entry | the UI, or `DELETE /api/config/config_entries/entry/<entry_id>` |

## What only a hand edit reaches

**Tombstones.** When an entity is removed, the entity registry keeps a
record of it in `deleted_entities` (devices: `deleted_devices` in the device
registry), with its entity_id, name, area and labels. If an entity with the
same platform and unique_id comes back, it gets all of that back. That is
usually what you want, and it is the wrong thing when you are removing a
person or a device for good, or when a stale record keeps handing an old
entity_id or label to a new entity. No API lists or clears tombstones.

HA clears some by itself: one that belonged to no config entry (a YAML
automation, say) is dropped 30 days after it was orphaned. One that belonged
to an integration entry stays as long as that entry exists.

## Why HA must be stopped

HA reads `.storage` at startup and then works from memory. It writes a file
back with a short delay after each change and once more when it shuts down.
An edit made while core runs is overwritten by the next save, or by the
shutdown, and you cannot tell which change won. Stop core, edit, start.

## Why the automations go off first

Stopping and starting core is a restart. On the way up, template sensors
start `unknown` or `unavailable`, integrations reconnect, and every
automation that triggers on a state change sees transitions that are not
real. An automation acting on "nobody home" can fire with everyone home: a
template reload, a much smaller blip than a restart, was enough to do it.
Turn off what must not fire on a transient before you stop core, and turn
it back on once the states have settled.

## The procedure

The example removes the tombstones of every entity whose entity_id contains
`old_device` from `core.entity_registry`.

```bash
# 0. Look first: what will be removed?
./scripts/ha-ssh "jq -c '.data.deleted_entities[] | select(.entity_id | contains(\"old_device\")) | {entity_id, platform, orphaned_timestamp}' $HA_CONFIG_DIR/.storage/core.entity_registry"

# 1. Turn off what must not fire on startup transients (one switch, a
#    label, or a list of automations).
./scripts/ha-api POST services/automation/turn_off '{"entity_id": "automation.example_away_mode"}'

# 2-6 in one SSH session, stopping at the first error:
./scripts/ha-ssh "set -e
  ha core stop
  cd $HA_CONFIG_DIR/.storage
  cp core.entity_registry /tmp/core.entity_registry.bak
  jq --indent 2 '.data.deleted_entities |= map(select(.entity_id | contains(\"old_device\") | not))' \
     core.entity_registry > /tmp/er.new
  jq empty /tmp/er.new
  cat /tmp/er.new > core.entity_registry && rm /tmp/er.new
  grep -c old_device core.entity_registry || true
  ha core start"

# 7. Wait for the API, check the result, turn the automations back on.
until ./scripts/ha-api GET '' >/dev/null 2>&1; do sleep 5; done
sleep 20
./scripts/ha-api POST services/automation/turn_on '{"entity_id": "automation.example_away_mode"}'

# 8. Once all is well, drop the backup.
./scripts/ha-ssh rm /tmp/core.entity_registry.bak
```

(`$HA_CONFIG_DIR` expands locally: `source .env` first, or type the path.)

Why each detail:

- **`set -e` and one session**: if `ha core stop` fails, nothing is edited.
  If `jq` fails, the original is untouched.
- **A backup copy outside `.storage/`**: to undo, stop core, copy it back,
  start core.
- **`jq empty` before replacing**: never write a file HA cannot parse. HA
  renames such a file to `<name>.corrupt.<time>` and starts with an empty
  one: an empty entity registry.
- **`cat new > file`, not `mv`**: the file keeps its owner and mode.
- **`--indent 2`**: HA writes 2-space JSON; the diff stays readable.
- **Do not touch `version` / `minor_version`**: HA migrates the schema on
  load. Edit only a file written by the HA version that is running.

## Related: things that come back

An entity can also come back from outside HA. An MQTT device that announced
itself with a *retained* discovery message is re-created at every restart
until the retained message is cleared on the broker:

```bash
mosquitto_pub -h <broker> -u <user> -P <password> -t '<discovery topic>' -r -n
```

The same goes for retained state topics a bridge left behind.
