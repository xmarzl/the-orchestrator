#!/usr/bin/env python3
"""Statusline-Brücke für The Orchestrator.

Claude Code ruft dieses Skript als `statusLine`-Befehl auf und gibt den Statusline-Payload als JSON auf stdin.
Das Skript schreibt ihn je Session nach ~/.claude/leitstand/<session-id>.lage.json, ergänzt um Sessionzeiten.
Daraus zeichnet The Orchestrator Kopfleiste (Modell, Effort, Kontext, Limits) und Zeitblöcke.

Zeigt ein Fenster von The Orchestrator die Session (Marke <session-id>.zeigt jünger als 120 s), gibt das Skript nichts aus:
die Werte stehen dann in der Kopfleiste. Sonst gibt es eine kurze Zeile für ein normales Terminal aus.

Frühere Statusline: steht in ~/.claude/the-orchestrator/statusline-vorher.json ein Objekt mit "command"
(legt werkzeuge/einrichten.sh an, wenn schon eine Statusline eingerichtet war), läuft dieser Befehl mit demselben
JSON auf stdin, und seine Ausgabe ersetzt die kurze Zeile.

Einrichtung in ~/.claude/settings.json:
  "statusLine": { "type": "command", "command": "python3 -I /pfad/zu/bruecke/statusline.py" }
"""
import json
import os
import subprocess
import sys
import time
from datetime import datetime

ORDNER = os.path.expanduser("~/.claude/leitstand")
VORHER = os.path.expanduser("~/.claude/the-orchestrator/statusline-vorher.json")
INNEN = "LEITSTAND_STATUSLINE_INNEN"  # Schutz gegen Selbstaufruf, falls die frühere Statusline wieder diese ist


def zeitstempel(text):
    try:
        return datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


def ist_prompt(e):
    if e.get("type") != "user" or e.get("isMeta"):
        return False
    c = (e.get("message") or {}).get("content")
    if isinstance(c, str):
        return True
    return isinstance(c, list) and not any(isinstance(x, dict) and x.get("type") == "tool_result" for x in c)


def sessionzeit(pfad):
    """Start, letzter Eintrag, läuft gerade ein Turn, Summe der Turn-Dauern aus dem Transkript."""
    st = {"start": None, "last": None, "in_turn": False, "claude_ms": 0}
    try:
        with open(pfad, encoding="utf-8", errors="replace") as f:
            for zeile in f:
                try:
                    e = json.loads(zeile)
                except Exception:
                    continue
                dauer = e.get("type") == "system" and e.get("subtype") == "turn_duration"
                if dauer:
                    st["claude_ms"] += int(e.get("durationMs") or 0)
                ts = zeitstempel(e.get("timestamp") or "")
                if ts is None:
                    continue
                if st["start"] is None:
                    st["start"] = ts
                st["last"] = max(st["last"] or ts, ts)
                if ist_prompt(e):
                    st["in_turn"] = True
                elif dauer:
                    st["in_turn"] = False
    except OSError:
        pass
    return st


def vorher_befehl():
    if os.environ.get(INNEN):
        return None
    try:
        with open(VORHER, encoding="utf-8") as f:
            b = json.load(f).get("command")
    except (OSError, ValueError, AttributeError):
        return None
    return b if isinstance(b, str) and b.strip() else None


def vorher_ausgeben(befehl, roh):
    """Frühere Statusline mit demselben Payload. False, wenn sie nichts liefert."""
    try:
        r = subprocess.run(befehl, shell=True, input=roh, capture_output=True, timeout=10,
                           env={**os.environ, INNEN: "1"})
    except (OSError, subprocess.SubprocessError):
        return False
    if not r.stdout.strip():
        return False
    sys.stdout.buffer.write(r.stdout)
    sys.stdout.flush()
    return True


def main():
    roh = sys.stdin.buffer.read()
    try:
        d = json.loads(roh)
    except ValueError:
        d = {}
    if not isinstance(d, dict):
        d = {}
    sid = "".join(c for c in str(d.get("session_id") or "") if c.isalnum() or c == "-")
    if sid:
        os.makedirs(ORDNER, exist_ok=True)
        tp = d.get("transcript_path")
        if tp and os.path.exists(tp):
            d["leitstand_zeit"] = sessionzeit(tp)
        ziel = f"{ORDNER}/{sid}.lage.json"
        with open(ziel + ".tmp", "w") as f:
            json.dump(d, f)
        os.replace(ziel + ".tmp", ziel)

        marke = f"{ORDNER}/{sid}.zeigt"
        if os.environ.get("LEITSTAND_FENSTER") or (os.path.exists(marke) and time.time() - os.path.getmtime(marke) < 120):
            return
    befehl = vorher_befehl()
    if befehl and vorher_ausgeben(befehl, roh):
        return
    if not sid:
        return
    modell = (d.get("model") or {}).get("display_name", "")
    kontext = (d.get("context_window") or {}).get("used_percentage")
    teile = [modell] + ([f"Kontext {round(kontext)} %"] if kontext is not None else [])
    print("  ·  ".join(t for t in teile if t))


if __name__ == "__main__":
    main()
