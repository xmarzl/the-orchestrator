#!/bin/bash
# P0b Frage 4: Hintergrund-Session (--bg) und attach gegenueber stream-json. Kleiner Test, kein Bau.
# Umgebung: CLAUDE_TESTDIR = cwd (Standard ~/.claude/jobs/chat-ansicht-tests),
# MITSCHNITT_DIR = Ablage (Standard $TMPDIR/chat-ansicht-mitschnitte, nie im Repo).
# Mitschnitt: $MITSCHNITT_DIR/q4_bg.log. Exit 0 = Skript lief durch (Befund im Log).
set -u
MITSCHNITT_DIR="${MITSCHNITT_DIR:-${TMPDIR:-/tmp}/chat-ansicht-mitschnitte}"
mkdir -p "$MITSCHNITT_DIR"
LOG="$MITSCHNITT_DIR/q4_bg.log"
cd "${CLAUDE_TESTDIR:-$HOME/.claude/jobs/chat-ansicht-tests}" || exit 2
: > "$LOG"
schritt() { echo "### $*" >> "$LOG"; }

schritt "A: claude --bg --model haiku 'Reply with the single word OK'"
timeout 60 claude --bg --strict-mcp-config --model haiku "Reply with the single word OK" >> "$LOG" 2>&1
echo "exit=$?" >> "$LOG"
ID="$(grep -oE '\b[0-9a-f]{8}\b' "$LOG" | head -1)"
schritt "erkannte id: ${ID:-keine}"

if [ -n "$ID" ]; then
    sleep 8
    schritt "B: claude agents --json (nur Eintrag mit $ID)"
    timeout 30 claude agents --json 2>&1 | python3 -I -c "
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except ValueError: print(raw[:500]); sys.exit()
print(json.dumps([x for x in d if '$ID' in json.dumps(x)], indent=1, ensure_ascii=False))" >> "$LOG"
    schritt "C: claude logs $ID"
    timeout 30 claude logs "$ID" >> "$LOG" 2>&1; echo "exit=$?" >> "$LOG"
    schritt "D: claude attach $ID ohne TTY (stdin Pipe mit stream-json user-Nachricht)"
    echo '{"type":"user","message":{"role":"user","content":"Say PONG"}}' | timeout 15 claude attach "$ID" >> "$LOG" 2>&1
    echo "exit=$?" >> "$LOG"
    schritt "E: claude stop $ID"
    timeout 30 claude stop "$ID" >> "$LOG" 2>&1; echo "exit=$?" >> "$LOG"
fi

schritt "F: claude --bg -p stream-json (Kombination)"
echo '{"type":"user","message":{"role":"user","content":"Reply with the single word OK"}}' | \
    timeout 60 claude --bg -p --strict-mcp-config --input-format stream-json --output-format stream-json --verbose --model haiku >> "$LOG" 2>&1
echo "exit=$?" >> "$LOG"

schritt "G: claude attach ohne TTY mit nicht vorhandener id (Verhalten ohne Terminal)"
echo '{"type":"user","message":{"role":"user","content":"Say PONG"}}' | timeout 15 claude attach 00000000 >> "$LOG" 2>&1
echo "exit=$?" >> "$LOG"
exit 0
