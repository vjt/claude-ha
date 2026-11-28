# Registry cleanup

The entity registry outlives your YAML. Deleting an automation, a template
sensor or a script from a file does not delete its registry entry, and
labels, areas, names and icons live only in that entry. This page is what
that means in practice and how to clean up.

## Orphans of removed YAML entities

**What went wrong.** An automation was deleted from YAML and pushed. HA kept
its registry entry, showed the automation as `unavailable` with the
attribute `restored: true`, and kept its labels. A template switch that read
"on when every automation with label X is on" then read off, because one of
them was a ghost that would never be on again. Label-targeted actions
(`automation.turn_off` with `target: label_id: ...`) still target such
ghosts too.

**Find them.** An entity in the registry that no integration provides any
more is restored by HA as `unavailable` with `restored: true`:

```bash
./scripts/ha-ws get_states \
  | jq -r '.[] | select(.attributes.restored == true) | .entity_id'
```

**Remove one.** Only once you are sure it is gone from YAML for good:

```bash
./scripts/ha-ws config/entity_registry/remove entity_id=automation.removed_one
```

After a restart, an entity whose integration loads late (a cloud
integration still connecting) can look restored for a while. Check
again after a few minutes before removing anything that is not yours.

## Removed is not forgotten

A removed entity goes into the registry's `deleted_entities` with its
entity_id, name, area and labels. If an entity with the same platform and
unique_id reappears (an automation re-added with the same `id:`), it comes
back with all of them. Tombstones of entities that belonged to no
integration entry are purged 30 days after removal; the others stay as long
as their entry exists. No API clears them: see `storage-surgery.md`.

## Labels on YAML automations

Labels are registry data, so YAML cannot set them, and a new automation has
no registry entry until HA loads it. To keep "every automation in
`automations/security.yaml` carries the label `security`" true:

1. push and reload automations;
2. map the file's `id:` values to entity_ids: each automation state has the
   YAML `id` in its `id` attribute;
3. add the label with `config/entity_registry/update` to each one that
   lacks it (send the full list: `labels` replaces, it does not append);
4. remove the restored orphans that still carry it.

```bash
# id -> entity_id for every loaded automation
./scripts/ha-ws get_states \
  | jq -r '.[] | select(.entity_id | startswith("automation.")) | "\(.attributes.id) \(.entity_id)"'

# current labels of one entity
./scripts/ha-ws config/entity_registry/get entity_id=automation.example | jq .labels
```

If a label drives anything safety-related, run this after every push that
touches the file, not "when you remember".

## Devices

A device whose integration no longer reports it stays in the device
registry. Remove it from the integration with
`config/device_registry/remove_config_entry device_id=... config_entry_id=...`
(the integration has to support it; the UI's "Delete" button is the same
call). Its tombstone goes to `deleted_devices`.

## MQTT discovery

An MQTT entity announced with a retained discovery message is re-created at
every restart, whatever you remove in HA. Clear the retained message on the
broker (`mosquitto_pub -t <topic> -r -n`), then remove the entity.
