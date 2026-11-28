#!/usr/bin/env python3
"""Git clean filter: redact credentials from a .storage JSON file.

Reads JSON on stdin, writes it to stdout with the value of every key that
looks like a credential replaced by "__REDACTED__". The working copy keeps
the real values; only the blob git stores is redacted.

Matching is by substring of the key name, case-insensitive, because a list
of exact names leaks: integrations invent their own (noise_psk,
trust_cookie, start_live_activity_token, iOSDeviceLTSK, user_code...).
Over-redacting a read-only mirror costs nothing, under-redacting leaks a
credential into git history for good.

Invalid JSON is an error, never passed through: with
filter.redact-secrets.required=true git then refuses the add.
"""

import json
import sys

SECRET_PARTS = (
    "pass",        # password, passphrase, passwd
    "secret",      # secret, client_secret
    "token",       # token, access_token, refresh_token, push_token, token_info
    "cookie",
    "credential",  # credentials, credentials_hash
    "key",         # api_key, private_key, *_access_key, discovery keys (MACs)
    "psk",         # noise_psk
    "ltsk",        # HomeKit long-term secret keys
    "code",        # user_code, alarm and PIN codes
    "webhook_id",  # a webhook id is the whole credential of a webhook
)
REDACTED = "__REDACTED__"


def secret(key):
    k = key.lower()
    return any(part in k for part in SECRET_PARTS)


def redact(obj):
    if isinstance(obj, dict):
        return {k: REDACTED if secret(k) else redact(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [redact(item) for item in obj]
    return obj


def main():
    doc = json.loads(sys.stdin.read())
    # The .storage wrapper ({"version", "minor_version", "key", "data"}) is
    # HA's bookkeeping: redact only what is inside "data".
    if isinstance(doc, dict) and "data" in doc:
        doc["data"] = redact(doc["data"])
    else:
        doc = redact(doc)
    json.dump(doc, sys.stdout, indent=2, ensure_ascii=False)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
