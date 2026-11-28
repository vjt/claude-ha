# claude-ha

![A robot at a workbench sends config cards along git lines into a small house](assets/cover.jpg)

A way to run a [Home Assistant](https://www.home-assistant.io/) installation
with [Claude Code](https://claude.com/claude-code): the whole YAML
configuration in a git repository on your machine, edited by the agent,
pushed to Home Assistant OS with `tar` over SSH, pulled back to catch what
you changed in the UI. Registries go through the WebSocket API, credentials
are kept out of git by a clean filter, and `CLAUDE.md` holds the rules
learned the hard way.

Nothing is installed in Home Assistant: no app (add-on), no integration. You
need an SSH key on the host, a long-lived access token, git and Python on
your machine.

It is for power users: a system administrator who knows what they are doing.
The agent gets root on the host, and that is both where its reach comes from
(the `ha` CLI, the logs, the backups, the core itself) and its risk.

This repository is the method. Your configuration goes in `config/` of your
own **private** clone: it is a map of your house.

## Quick start

```bash
git clone <this repository> my-ha && cd my-ha
git remote rename origin upstream    # your config must never go to a public remote
claude                               # then type: /ha-setup
```

The `ha-setup` skill (`.claude/skills/ha-setup/SKILL.md`) walks you through
the rest: the SSH key on port 22222, the token, `.env`, the venv, the
redaction filter, the first pull and the first commit. By hand, the short
version:

```bash
cp .env.example .env                   # HA_HOST, HA_TOKEN
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
git config filter.redact-secrets.clean "python3 scripts/redact-secrets.py"
git config filter.redact-secrets.smudge cat
git config filter.redact-secrets.required true
./scripts/pull.sh -f                   # replace the placeholders with your config
# copy once what configuration.yaml includes and HA never writes (skill, step 6)
git add config && git commit -m "Import configuration from Home Assistant"
```

From then on, ask Claude for the change you want. The cycle it follows
(`CLAUDE.md`): pull, edit locally, `./scripts/push.sh` (which pulls, pushes
and runs `ha core check`), a targeted reload, check the result, commit.

## What is here

```
CLAUDE.md                    the agent's operating manual
.claude/skills/ha-setup/     setup from zero, as a Claude Code skill
config/                      your HA config directory (placeholders until the first pull)
scripts/
  pull.sh                    HA -> config/, three-way per file
  push.sh                    pull, then config/ -> HA, then ha core check
  ha-ssh                     a command on the HA host
  ha-api                     a REST API call
  ha-ws, ha-ws.py            a WebSocket API command (registries)
  redact-secrets.py          git clean filter for the .storage mirror
  env.sh                     shared settings, read from .env
docs/
  recorder.md                retention, size, reading history, backups
  storage-surgery.md         the one safe way to hand-edit .storage
  registry-cleanup.md        orphans, tombstones, labels
```

## How it works

**Push.** `push.sh` sends every file git sees under `config/` (tracked, or
new and not ignored) to the config directory on the host, with `tar` over
SSH. `secrets.yaml` is ignored, so it never leaves Home Assistant, and
`.storage/` is never written back. Then it runs `ha core check`.

**Pull.** The UI writes `automations.yaml`, `scripts.yaml`, `scenes.yaml`
and `blueprints/`. `pull.sh` fetches those (and anything else listed in
`HA_PULL_PATHS`) and compares each file three ways: HA's copy now, yours,
and HA's copy at the last sync, kept in `.git/ha-base`. A file changed only
on HA is taken, one changed only here is kept, one changed on both sides
stops everything and prints the diff. `push.sh` always pulls first, so an
edit made in the UI is not overwritten by a push.

**Registries** (entities, devices, areas, labels) are not files you edit:
`scripts/ha-ws` sends WebSocket commands such as
`config/entity_registry/update`.

**Credential redaction.** `config/.storage/core.config_entries` is mirrored
read-only, as a reference of which integrations exist and how they are set
up. It contains passwords and tokens. A
[git clean filter](https://git-scm.com/docs/gitattributes#_filter) replaces
every value whose key looks like a credential with `"__REDACTED__"` on its
way into git, while your working copy keeps the real values. The filter is
repo-local git config: set it again after every fresh clone. With
`required=true`, a filter that fails stops the commit instead of letting the
file through, and `pull.sh` refuses to fetch `.storage` while the filter is
not configured.

## About port 22222

The method reaches the host through the SSH server Home Assistant OS runs on
port 22222. The official page is
[Debug the host](https://contributors.home-assistant.io/os/operating-system/debugging/)
in the contributor documentation. What it says:

> Home Assistant OS has an SSH server for developers, Dropbear, on port
> 22222. It is separate from any SSH app, and only runs when root has at
> least one authorized key. There is no password login.

and, in an "Important" box at the top:

> This is for developers. Users who want a terminal should use the Terminal
> & SSH app instead. That app runs in a container with limited rights. What
> is on this page gives you full root access to the host, and nobody can
> support a system that was changed this way.

So: it is documented by the project, off until you install a key, key-only,
and root on the host. It is presented as developer access, and end users are
pointed at the Terminal & SSH app. Keys go in through a USB stick labelled
`CONFIG` and `ha os import`, or, since Supervisor 2026.09.0, through the
Supervisor API.

This method uses that shell to write files in the config directory and to
run the `ha` CLI, the same things the Terminal & SSH app lets you do. It does
not modify the operating system. But it does all of it as root on the host,
and an agent with a root shell can do more than the scripts do: restrict
what it may run with Claude Code's permission settings.

If you prefer the recommended path, the Terminal & SSH app should work too:
set `HA_SSH_PORT` to the app's port and `HA_CONFIG_DIR=/config` in `.env`.
That variant is untested here.

## Strengths and weak points

What it does well:

- **Every change is a commit.** Diff before it reaches the house, message
  that says why, `git revert` when it was wrong.
- **The agent works locally**, with its normal tools, on plain files. Home
  Assistant gets finished files and a config check, not live edits.
- **Nothing runs inside Home Assistant.** No app to keep updated, no
  integration with its own permissions.
- **UI changes are not lost.** The three-way pull takes them, and a
  conflict stops the push.
- **The hard lessons come with it.** `docs/` has what months of running a
  real installation this way taught: how the recorder grows and how to read
  or recover history, the one safe procedure to hand-edit `.storage` (core
  stopped, backup, edit, start), and how registry orphans and tombstones
  break things later. A tool that lives inside the core, like an MCP
  integration, cannot stop the core it runs in, so that edit is out of its
  reach.
- **Small.** A few hundred lines of bash and Python you can read in ten
  minutes.

Where it is weak:

- **Root on the host.** See above. A wrong command over that shell can do
  damage no YAML edit can.
- **YAML only.** Much of a modern installation lives in `.storage/`:
  integrations added in the UI, dashboards, helpers, the registries. This
  method mirrors the integration list read-only and changes registries
  through the API, but none of that is versioned or revertable with git.
- **Not atomic.** Files are overwritten one by one, and the config check
  runs after they are already on disk. A failed check leaves the broken
  file there until you fix it or push the previous version.
- **tar never deletes.** `push.sh` prints the `rm` for files deleted since
  the last commit. After the commit it can no longer tell.
- **Redaction is pattern matching.** It matches key names by substring
  (`pass`, `token`, `secret`, `key`, `cookie`, ...). An integration that
  stores a credential under a name nothing matches leaks it into history,
  where it stays. Read every diff of the mirror.
- **One clone per installation.** The sync base lives in the local
  `.git/ha-base`. Two clones pushing to the same Home Assistant do not see
  each other's syncs.
- **Home Assistant OS first.** The defaults assume HAOS. Other installation
  types need a different SSH target and config path, and `ha core check`
  exists only where the `ha` CLI does.
- **The token is as powerful as its user.** Registry commands need an
  administrator, so the agent has administrator access to the API.

## Alternatives

Other ways to bring git or an AI agent to Home Assistant, as their own
pages describe them:

- [**Git pull**](https://github.com/home-assistant/addons/blob/master/git_pull/DOCS.md)
  (official app): Home Assistant pulls your repository into its config
  directory, on demand or periodically, and can restart when the config
  changes and is valid. One way, repository to HA; its `reset` mode
  overwrites local changes, and the docs warn: "The risk of complete loss
  is possible", without a copy of the config in the repository.
- [**Studio Code Server**](https://github.com/hassio-addons/addon-vscode)
  (community app): VS Code in the browser, with the Home Assistant extension
  preinstalled, editing the configuration in place.
- [**Model Context Protocol Server**](https://www.home-assistant.io/integrations/mcp_server/)
  (core integration since 2025.2): exposes Home Assistant to MCP clients.
  One tool set controls the entities exposed to Assist; an administrator-only
  set can "read all entities, logs, and history, list and reload
  integrations, and perform any action". The page describes no
  configuration editing.
- [**ha-mcp**](https://github.com/homeassistant-ai/ha-mcp) (community MCP
  server): tools for automations, scripts, dashboards, registries, backups,
  history, traces and more, through Home Assistant's own interfaces, plus
  beta tools that edit YAML files. Runs as an integration, an app, or
  outside HA with a token.
- [**Claude Terminal Pro**](https://github.com/ESJavadex/claude-code-ha)
  (community app): Claude Code in the Home Assistant sidebar, working
  directly in `/config`, with local git checkpoints that are "never
  pushed".
- [**HA Git Sync**](https://community.home-assistant.io/t/ha-git-sync-safe-bidirectional-git-sync-for-config-with-per-file-folder-policy/1027825)
  (community app): bidirectional sync between `/config` and a remote, with
  a per-file policy and conflicts surfaced rather than resolved. Commenters
  in that thread could not find its source code.
- [**A six-month write-up**](https://community.home-assistant.io/t/my-claude-code-home-assistant-setup-after-six-months-claude-terminal-pro-ha-mcp-git-spook/1032130)
  of Claude Code inside HA (Claude Terminal Pro) with ha-mcp for live state
  and a nightly git push to GitHub.

The difference here is where the agent runs and in which direction changes
flow: on your machine, in a repository, pushed to Home Assistant when you
say so. The in-HA options avoid a root shell on the host, and an MCP server
gives live state and control that this method gets from `ha-api` and
`ha-ws`. They can be combined: nothing stops you from adding an MCP server
to the same Claude Code session.

## License

MIT, see `LICENSE`.
