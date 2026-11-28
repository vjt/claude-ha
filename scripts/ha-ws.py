#!/usr/bin/env python3
"""Send one command to Home Assistant over the WebSocket API, print the result.

Usage:
  ha-ws <type> [key=value ...]

Examples:
  ha-ws get_states
  ha-ws config/entity_registry/list
  ha-ws config/entity_registry/update entity_id=light.example name="Desk lamp"
  ha-ws config/entity_registry/update entity_id=automation.example labels='["night"]'
  ha-ws config/entity_registry/remove entity_id=automation.removed_one
  ha-ws config/device_registry/list
  ha-ws config/area_registry/list
  ha-ws config/label_registry/list

Values are parsed as JSON when they look like JSON (lists, objects, numbers,
true/false/null), otherwise sent as strings; name='"2024"' forces a string.
HA_HOST / HA_URL and HA_TOKEN come from the environment or from .env in the
repo root.
"""

import asyncio
import json
import os
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent


def config():
    env = {}
    dotenv = REPO / ".env"
    if dotenv.exists():
        for line in dotenv.read_text().splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                env[k.strip()] = v.strip().strip("'\"")
    env.update(os.environ)
    if "HA_TOKEN" not in env or not (env.get("HA_URL") or env.get("HA_HOST")):
        sys.exit("Error: set HA_HOST (or HA_URL) and HA_TOKEN in .env")
    url = env.get("HA_URL") or f"http://{env['HA_HOST']}:8123"
    return "ws" + url.rstrip("/").removeprefix("http") + "/api/websocket", env["HA_TOKEN"]


def parse_args(args):
    params = {}
    for arg in args:
        if "=" not in arg:
            sys.exit(f"Error: expected key=value, got '{arg}'")
        k, v = arg.split("=", 1)
        try:
            params[k] = json.loads(v)
        except json.JSONDecodeError:
            params[k] = v
    return params


async def run(msg_type, params):
    import websockets

    uri, token = config()
    # Registries and states of a large install are well over the 1 MiB default.
    async with websockets.connect(uri, max_size=None) as ws:
        await ws.recv()  # auth_required
        await ws.send(json.dumps({"type": "auth", "access_token": token}))
        resp = json.loads(await ws.recv())
        if resp["type"] != "auth_ok":
            sys.exit(f"Auth failed: {resp}")

        await ws.send(json.dumps({"id": 1, "type": msg_type, **params}))
        resp = json.loads(await ws.recv())
        if not resp.get("success"):
            err = resp.get("error", {})
            sys.exit(f"Error: {err.get('code', '?')}: {err.get('message', '?')}")
        result = resp.get("result")
        print("OK" if result is None else json.dumps(result, indent=2, ensure_ascii=False))


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        sys.exit(0)
    asyncio.run(run(sys.argv[1], parse_args(sys.argv[2:])))


if __name__ == "__main__":
    main()
