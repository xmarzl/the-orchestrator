#!/usr/bin/env python3 -I
"""Minimaler MCP-Server (stdio, JSON-RPC je Zeile) fuer P0b Frage 2.
Ein Werkzeug: addiere(a, b) -> Summe als Text. Keine Abhaengigkeiten."""
import json, sys

WERKZEUG = {
    "name": "addiere",
    "description": "Addiert zwei Zahlen a und b und gibt die Summe zurueck.",
    "inputSchema": {"type": "object", "properties": {"a": {"type": "number"}, "b": {"type": "number"}},
                    "required": ["a", "b"]},
}


def antwort(mid, result=None, error=None):
    m = {"jsonrpc": "2.0", "id": mid}
    if error: m["error"] = error
    else: m["result"] = result
    sys.stdout.write(json.dumps(m) + "\n"); sys.stdout.flush()


for zeile in sys.stdin:
    try: req = json.loads(zeile)
    except ValueError: continue
    mid, methode, p = req.get("id"), req.get("method"), req.get("params") or {}
    if mid is None: continue  # Benachrichtigung, z. B. notifications/initialized
    if methode == "initialize":
        antwort(mid, {"protocolVersion": p.get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}},
                      "serverInfo": {"name": "pruef", "version": "0.1.0"}})
    elif methode == "tools/list":
        antwort(mid, {"tools": [WERKZEUG]})
    elif methode == "tools/call":
        a = p.get("arguments") or {}
        antwort(mid, {"content": [{"type": "text", "text": f"Summe: {a.get('a', 0) + a.get('b', 0)}"}]})
    elif methode == "ping":
        antwort(mid, {})
    else:
        antwort(mid, error={"code": -32601, "message": f"unbekannt: {methode}"})
