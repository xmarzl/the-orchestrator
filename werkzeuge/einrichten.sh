#!/bin/zsh
# Richtet The Orchestrator auf diesem Rechner ein: App nach ~/Applications, Mod session-pane, Statusline-Brücke.
# Nicht interaktiv und mehrfach ausführbar. Ändert ~/.claude/settings.json nur mit Sicherung in ~/.claude/backups.
#
#   zsh werkzeuge/einrichten.sh                  App bauen (Command Line Tools nötig) und alles einrichten
#   zsh werkzeuge/einrichten.sh --app <pfad>     fertige App nehmen statt bauen, z. B. aus den Releases
#   zsh werkzeuge/einrichten.sh --deinstallieren alles wieder entfernen, frühere Statusline zurück
#
# Der Mod liegt danach als Kopie in ~/.claude/the-orchestrator und ist über einen lokalen Marketplace installiert
# (session-pane@the-orchestrator). Eine vorhandene Statusline läuft weiter: statusline.py ruft sie auf.
set -euo pipefail
R="${0:A:h:h}"
C="$HOME/.claude"
ZIEL="$C/the-orchestrator"
EINST="$C/settings.json"
VORHER="$ZIEL/statusline-vorher.json"
APPS="$HOME/Applications"
APPNAME="The Orchestrator.app"
MARKT="the-orchestrator"
MOD="session-pane@$MARKT"
BEFEHL='python3 -I ~/.claude/the-orchestrator/statusline.py'

# settings.json lesen und schreiben, nur per json. Liest außerdem die --json-Listen von claude.
PY='
import json, os, shutil, sys
EIGEN = ".claude/the-orchestrator/statusline.py"

def laden(p):
    if not os.path.exists(p):
        return {}
    try:
        with open(p, encoding="utf-8") as f:
            s = json.load(f)
    except ValueError as e:
        sys.exit(f"{p} ist kein gültiges JSON ({e}), nichts geändert")
    if not isinstance(s, dict):
        sys.exit(f"{p} ist kein JSON-Objekt, nichts geändert")
    return s

def speichern(p, s):
    p = os.path.realpath(p)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    tmp = p + ".the-orchestrator.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(s, f, indent=2, ensure_ascii=False)
        f.write("\n")
    if os.path.exists(p):
        shutil.copymode(p, tmp)
    os.replace(tmp, p)

modus = sys.argv[1]
if modus == "enthaelt":
    feld, wert = sys.argv[2:4]
    liste = json.load(sys.stdin)
    sys.exit(0 if any(isinstance(x, dict) and x.get(feld) == wert for x in liste) else 1)

einst = sys.argv[2]
s = laden(einst)
sl = s.get("statusLine")
befehl = sl.get("command", "") if isinstance(sl, dict) else ""

if modus == "pruefen":
    pass
elif modus == "statusline":
    vorher, neu = sys.argv[3:5]
    if EIGEN in befehl or "bruecke/statusline.py" in befehl:
        print("Statusline: schon eingerichtet")
    elif sl is not None:
        with open(vorher, "w", encoding="utf-8") as f:
            json.dump(sl, f, indent=2, ensure_ascii=False)
        s["statusLine"] = {**(sl if isinstance(sl, dict) else {}), "type": "command", "command": neu}
        speichern(einst, s)
        print("Statusline: eingerichtet, die vorhandene läuft weiter über statusline.py")
    else:
        s["statusLine"] = {"type": "command", "command": neu}
        speichern(einst, s)
        print("Statusline: eingerichtet")
elif modus == "statusline-entfernen":
    vorher = sys.argv[3]
    if sl is None:
        print("Statusline: keine eingerichtet")
    elif EIGEN not in befehl:
        print("Statusline: nicht von hier eingerichtet, bleibt")
    elif os.path.exists(vorher):
        with open(vorher, encoding="utf-8") as f:
            s["statusLine"] = json.load(f)
        speichern(einst, s)
        print("Statusline: frühere wiederhergestellt")
    else:
        del s["statusLine"]
        speichern(einst, s)
        print("Statusline: entfernt")
elif modus == "hinweise":
    ziel = os.path.realpath(sys.argv[3])
    quellen = (("env in settings.json", (s.get("env") or {}).get("CLAUDE_CODE_PLUGIN_DIRS")),
               ("Umgebung", os.environ.get("CLAUDE_CODE_PLUGIN_DIRS")))
    for quelle, wert in quellen:
        for p in str(wert or "").split(":"):
            if p.rstrip("/").endswith("session-pane") and os.path.realpath(os.path.expanduser(p)) != ziel:
                print(f"Hinweis: CLAUDE_CODE_PLUGIN_DIRS ({quelle}) lädt eine andere session-pane, sie hat Vorrang: {p}")
'

melden() { print -r -- "  $*"; }
fehler() { print -r -- "Fehler: $*" >&2; exit 1; }
py() { python3 -I -c "$PY" "$@"; }

# claude-Befehl ohne Rückfrage, Ausgabe nur bei Fehler
cl() {
  local aus
  aus="$(claude "$@" </dev/null 2>&1)" || { print -r -- "$aus" >&2; fehler "claude $*"; }
}

# /usr/bin/swift und /usr/bin/python3 sind ohne Command Line Tools nur Platzhalter, die einen Dialog öffnen
werkzeug_da() {
  local p
  p="$(command -v "$1" 2>/dev/null)" || return 1
  [[ "$p" != /usr/bin/* ]] || xcode-select -p >/dev/null 2>&1
}

voraussetzungen() {
  werkzeug_da python3 || fehler "python3 fehlt: xcode-select --install"
  command -v claude >/dev/null 2>&1 || fehler "claude fehlt im PATH: https://claude.com/claude-code"
  local v
  v="$(claude --version 2>/dev/null | awk '{print $1}')"
  autoload -Uz is-at-least
  is-at-least 2.1.287 "$v" || fehler "Claude Code ${v:-?} ist zu alt, Mods brauchen 2.1.287 oder neuer: claude update"
  py pruefen "$EINST"
}

SICHERUNG=""
sichern() {
  [[ -f "$EINST" ]] || return 0
  mkdir -p "$C/backups"
  SICHERUNG="$C/backups/settings.json.the-orchestrator-$(date +%Y%m%d-%H%M%S)-$$"
  cp "$EINST" "$SICHERUNG"
}
sicherung_abschliessen() {
  [[ -n "$SICHERUNG" ]] || return 0
  if cmp -s "$EINST" "$SICHERUNG"; then
    rm -f "$SICHERUNG"
  else
    melden "Sicherung: $SICHERUNG"
  fi
  SICHERUNG=""
}
trap sicherung_abschliessen EXIT  # meldet die Sicherung auch, wenn ein Schritt scheitert

app_einrichten() {
  local quelle="$APP_QUELLE"
  if [[ -z "$quelle" ]]; then
    werkzeug_da swift || fehler "swift fehlt: xcode-select --install, oder eine fertige App mit --app <pfad>"
    melden "App bauen, das dauert einige Minuten …"
    BAUEN_OHNE_BILDER=1 zsh "$R/werkzeuge/bauen.sh" 2>&1 | sed 's/^/    /'
    quelle="$R/dist/$APPNAME"
  fi
  [[ -x "$quelle/Contents/MacOS/TheOrchestrator" ]] || fehler "keine App von The Orchestrator: $quelle"
  if [[ "${quelle:h}" == /Applications || "${quelle:h}" == "$APPS" ]]; then
    melden "App: bleibt in ${quelle:h}"
    return
  fi
  mkdir -p "$APPS"
  rm -rf "$APPS/$APPNAME"
  ditto "$quelle" "$APPS/$APPNAME"
  melden "App: $APPS/$APPNAME"
}

mod_einrichten() {
  mkdir -p "$ZIEL"
  rm -rf "$ZIEL/session-pane" "$ZIEL/.claude-plugin"
  cp -R "$R/bruecke/session-pane" "$R/bruecke/.claude-plugin" "$ZIEL/"
  cp "$R/bruecke/statusline.py" "$R/bruecke/notizdatei-anleitung.md" "$ZIEL/"
  # beide Befehle melden Erfolg, wenn schon eingerichtet
  cl plugin marketplace add "$ZIEL"
  cl plugin install "$MOD"
  melden "Mod: $MOD, lädt aus $ZIEL/session-pane"
}

einrichten() {
  print "The Orchestrator einrichten"
  voraussetzungen
  app_einrichten
  sichern
  mod_einrichten
  local aus
  aus="$(py statusline "$EINST" "$VORHER" "$BEFEHL")"
  melden "$aus"
  sicherung_abschliessen
  py hinweise "$EINST" "$ZIEL/session-pane" | sed 's/^/  /'
  print "fertig"
  melden "Neue Claude-Sessions laden Mod und Statusline beim Start, laufende Sessions den Mod mit /reload-plugins."
  melden "Notizdatei: Claude braucht dafür eine Anweisung, Text in $ZIEL/notizdatei-anleitung.md"
}

deinstallieren() {
  print "The Orchestrator entfernen"
  werkzeug_da python3 || fehler "python3 fehlt: xcode-select --install"
  command -v claude >/dev/null 2>&1 || fehler "claude fehlt im PATH"
  py pruefen "$EINST"
  sichern
  local aus
  aus="$(py statusline-entfernen "$EINST" "$VORHER")"
  melden "$aus"
  if claude plugin list --json </dev/null 2>/dev/null | py enthaelt id "$MOD"; then
    cl plugin uninstall "$MOD"
    melden "Mod: $MOD deinstalliert"
  fi
  if claude plugin marketplace list --json </dev/null 2>/dev/null | py enthaelt name "$MARKT"; then
    cl plugin marketplace remove "$MARKT"
    melden "Marketplace: $MARKT entfernt"
  fi
  rm -rf "$ZIEL"
  if [[ -d "$APPS/$APPNAME" ]]; then
    rm -rf "$APPS/$APPNAME"
    melden "App: aus $APPS entfernt"
  fi
  sicherung_abschliessen
  print "fertig"
  melden "Bleiben stehen: $C/leitstand und $C/notizen (Daten der Sessions)."
}

APP_QUELLE=""
MODUS=einrichten
while (( $# )); do
  case "$1" in
    --app) (( $# >= 2 )) || fehler "--app braucht einen Pfad"; APP_QUELLE="${2:A}"; shift 2 ;;
    --deinstallieren) MODUS=deinstallieren; shift ;;
    -h|--hilfe|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fehler "unbekannte Option: $1 (siehe --hilfe)" ;;
  esac
done

$MODUS
