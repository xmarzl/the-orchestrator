#!/usr/bin/env python3 -I
"""UserPromptSubmit-Hook fuer P0b Frage 5: speist additionalContext ein.
Ist MITSCHNITT_DIR gesetzt, legt er das Hook-Payload dort als hook_payload.json ab (nie im Repo)."""
import json, os, sys

payload = sys.stdin.read()
ziel = os.environ.get("MITSCHNITT_DIR")
if ziel:
    with open(os.path.join(ziel, "hook_payload.json"), "w") as f:
        f.write(payload)
print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit",
                                         "additionalContext": "Das Kennwort lautet QUITTE."}}))
