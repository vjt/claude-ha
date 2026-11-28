# The recorder database

The recorder writes every state change to an SQLite database,
`home-assistant_v2.db` in the config directory. History graphs, the
logbook and long-term statistics all read it. It is never in git
(`*.db` is ignored) and never written by hand.

## Retention: decide before you need the data

**What went wrong.** Months after an appliance integration went in, the
question came: how is it used, at what times of day, by whom? The answer
was "the last ten days", because `purge_keep_days` defaults to **10**. The
older data could only be dug out of backups (below).

If there is any chance you will want to analyse something (appliance
cycles, presence, energy, heating), set the retention when you add it:

```yaml
recorder:
  purge_keep_days: 365
```

`recorder:` is not reloadable: push, check, restart (with the automations
that must not see startup transients turned off, see `CLAUDE.md`).
Long-term statistics (hourly mean/min/max for sensors with a
`state_class`) are kept forever regardless.

## Size: keep the noise out

A year of retention multiplies every noisy entity by 365. One image entity
updating every 15 seconds wrote a row per frame, timestamps only, worth
nothing. Exclude such entities, then purge what was already stored:

```yaml
recorder:
  purge_keep_days: 365
  exclude:
    entities:
      - image.example_camera_snapshot
    entity_globs:
      - sensor.*_signal_strength
```

```bash
# after the restart that applies the exclude:
./scripts/ha-api POST services/recorder/purge_entities \
  '{"entity_id": "image.example_camera_snapshot", "keep_days": 0}'
```

Check what grows before excluding at random: the entities with the most
state changes in the History panel, or the database size on the host
(`./scripts/ha-ssh ls -l $HA_CONFIG_DIR/home-assistant_v2.db`, with
`$HA_CONFIG_DIR` from `.env`).

## Reading history: the API, not the file

The live database belongs to the recorder: SQLite in WAL mode, written
continuously, schema changed by migrations between releases. Read
history through the API:

```bash
# states of one entity since a given instant
./scripts/ha-api GET 'history/period/2026-01-01T00:00:00+00:00?filter_entity_id=sensor.example&minimal_response'

# who/what changed it (context, user)
./scripts/ha-api GET 'logbook/2026-01-01T00:00:00+00:00?entity=sensor.example'
```

Never open the live file for writing, never `VACUUM` or `DELETE` in it,
never copy it with `cp` while HA runs (a WAL database copied mid-write is
inconsistent). For offline analysis, work on a database restored from a
backup and open it read-only:

```bash
sqlite3 'file:home-assistant_v2.db?mode=ro'
```

With the schema of recent releases, entity ids are in `states_meta` and the
timestamps are epoch floats:

```sql
SELECT m.entity_id, s.state, datetime(s.last_updated_ts, 'unixepoch')
FROM states s JOIN states_meta m USING (metadata_id)
WHERE m.entity_id = 'sensor.example'
ORDER BY s.last_updated_ts;
```

This is internal schema, not an interface: check it against the database
you have before trusting a query.

## Older history: backups

Backups include the database unless you turned that off, so data past the
retention window can still be in last month's backups. Two things to know
beforehand:

- **Backups are encrypted** (SecureTar) with the backup encryption key.
  HA shows it as the emergency kit when you set backups up, and keeps it
  in `.storage/backup` in plain text: that file is one more reason
  `.storage/` beyond the redacted mirror is never committed. If the HA
  machine is lost, the emergency kit is the only copy. Store it in your
  password manager.
- **Decrypting outside HA** works with the `securetar` Python package HA
  itself uses (see `homeassistant/components/backup/util.py` in HA core for
  how it opens a backup). Each backup is a tar holding encrypted inner
  archives; the database is in the Home Assistant one.

Work on copies, in a scratch directory, and delete the decrypted databases
when done: they hold your whole history.
