---
name: ha-setup
description: Set up this repo against a Home Assistant OS instance from zero - SSH key on the host's port 22222, long-lived token, .env, venv, redaction filter, first pull and first commit. Use when the user wants to start managing their HA config with this repo, or when .env, the venv or the git filter is missing.
---

# Set up claude-ha against a Home Assistant OS instance

Walk the user through it one step at a time. Check each step before the
next, and say what you checked. Some steps need the user's hands (a USB
stick, the HA web UI): tell them exactly what to do and wait.

Never run `./scripts/push.sh` during setup: you write nothing to HA here.

## 0. Where we are

```bash
git status --short --branch
git remote -v
ls .env .venv 2>&1
git config --get filter.redact-secrets.clean
```

If the repo still points at the public claude-ha remote, the user's real
configuration must never go there:

```bash
git remote rename origin upstream
# later, the user's own PRIVATE remote:
# git remote add origin <private repo url>
```

Say it plainly: `config/` will hold a map of their house. Private remote
only.

## 1. SSH key on the HA host (port 22222)

Home Assistant OS runs an SSH server for the host on port 22222, key only,
root, and only once root has an authorized key. The official page:
https://contributors.home-assistant.io/os/operating-system/debugging/

Tell the user what the page says: it is meant for developers, it gives full
root on the host, and HA cannot support a system changed through it. This
method only writes the HA config directory and runs the `ha` CLI, but it
does so as root. If they would rather not, the Terminal & SSH app should
work too (untested): in `.env` set `HA_SSH_PORT` to the app's port and
`HA_CONFIG_DIR=/config`.

To install the key (the user does this):

1. A key pair, if they have none: `ssh-keygen -t ed25519`.
2. A USB stick whose filesystem label is `CONFIG` (the page links the
   details). On a virtual machine, a small disk image with that label,
   attached as a USB disk, plays the stick.
3. In its root, a file named `authorized_keys` (no extension) with the
   content of the `.pub` file, LF line endings.
4. Plug it in and run `ha os import` (on the device's console, or in the
   Terminal & SSH app), or reboot with the stick plugged in.

Then the first connection, which the user runs, to check and accept the
host key interactively:

```bash
ssh -p 22222 root@<host> ha core info
```

The scripts use `BatchMode=yes`: they fail instead of prompting, so this
first interactive login is needed.

## 2. Long-lived access token

The user creates it: their profile in HA (bottom left), Security tab,
"Long-lived access tokens", Create. It is shown once.

## 3. .env

```bash
cp .env.example .env
```

The user fills `HA_HOST` and `HA_TOKEN` (do not ask them to paste the
token into the chat: they edit the file). Then check both paths:

```bash
./scripts/ha-api GET ''        # expect {"message":"API running."}
source .env; ./scripts/ha-ssh ls -l "${HA_CONFIG_DIR:-/mnt/data/supervisor/homeassistant}/configuration.yaml"
```

## 4. Python venv for the WebSocket client

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
./scripts/ha-ws config/area_registry/list | head
```

## 5. Credential redaction filter

`.gitattributes` routes `config/.storage/*` through
`scripts/redact-secrets.py`. The filter itself is repo-local git config,
lost on every fresh clone, so set it now:

```bash
git config filter.redact-secrets.clean "python3 scripts/redact-secrets.py"
git config filter.redact-secrets.smudge cat
git config filter.redact-secrets.required true
```

`required` matters: without it, a filter that fails lets the file through
unredacted. `pull.sh` refuses to fetch `.storage` while the filter is not
configured.

## 6. First pull

The files in `config/` are placeholders. Take everything from HA:

```bash
./scripts/pull.sh -f
git status --short
```

Then read `config/configuration.yaml`. Every `!include` and
`!include_dir_*` target not in `HA_PULL_PATHS` (a split `automations/`
directory, `template.yaml`, `packages/`, `themes/`, ...) is maintained by
hand: HA never writes it, so `pull.sh` does not fetch it. Copy each one
once, from the config directory on the host:

```bash
./scripts/ha-ssh "tar cf - -C <config dir> automations template.yaml" | tar xf - -C config
```

Add to `HA_PULL_PATHS` only what HA itself writes. Leave `secrets.yaml`
where it is.

## 7. Check before the first commit

```bash
git add config
git diff --cached --stat
# every key in the staged mirror whose value is still in clear:
git show :config/.storage/core.config_entries | jq -r '[.data.entries[] | (.data, .options)
  | paths(type != "object" and type != "array" and . != "__REDACTED__") | last | strings]
  | unique | join(" ")'
```

Read that list of key names with the user. Hosts, ports, usernames and
emails are expected (the repo is private); any name that could be a
credential is not. If one is there, add a substring to `SECRET_PARTS` in
`scripts/redact-secrets.py`, run `git add --renormalize config/.storage`,
and look again. Also check that `config/secrets.yaml` is not staged.

## 8. First commit

```bash
git commit -m "Import configuration from Home Assistant"
```

## 9. Hand over

- Suggest a `HOUSE.md` at the repo root (committed to their private repo):
  who lives there, rooms and areas, the entities that matter, naming
  conventions, what must never fire by mistake (alarms, locks, heating).
  `CLAUDE.md` tells the agent to read it first.
- The daily cycle is in `CLAUDE.md`: pull, edit, push, reload, verify,
  commit.
