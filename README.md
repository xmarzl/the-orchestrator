<p align="center"><img src="docs/bilder/logo.png" width="140" alt="Logo: Wolke mit vielen gekrümmten Pfeilen"></p>

# The Orchestrator

Eigenes macOS-Terminal für [Claude Code](https://claude.com/claude-code), gebaut für Menschen, die viele Sessions parallel führen.
Projekte als Karten, Sessions mit Status, echtes Claude Code im Terminal, daneben ein Panel mit allem, was Claude entschieden hat und was noch offen ist.

![Session-Fenster: Kopfleiste, Terminal, Eingabefeld, Panel mit 6 Blöcken](docs/bilder/fenster.png)

## Funktionen

**Projekte und Sessions**
- Start in der Projekt-Übersicht: ein Projekt je Ordner, als Karte.
- Der Pfad erscheint unter dem Mauszeiger.
- Karten per Drag and Drop anordnen.
- Orange Zahl = Sessions warten auf Antwort, grüne Zahl = Sessions arbeiten, grau = alle.
- Im Projekt stehen die Sessions untereinander: wartet auf dich, arbeitet, fertig.
- Sessions anpinnen, in eigene Gruppen sortieren, Gruppen einklappen.
- Rechtsklick: Session-ID kopieren, anpinnen, in Gruppe hinzufügen.

![Projekt-Übersicht](docs/bilder/karten.png)
![Projekt mit Gruppe und angepinnter Session](docs/bilder/projekt.png)

**Glühbirne**
- Aus: alles ruhig.
- Leuchtet: mindestens eine Session arbeitet.
- Blinkt orange: eine Session wartet auf Antwort.
- Klick: Liste der Projekte mit aktiven Sessions, Klick auf eine Session öffnet sie.

**Session-Fenster**
- Kopfleiste: Session-ID (Klick kopiert), Berechtigungsmodus, Balken für Kontext, 5 Stunden, 7 Tage und Modell-Limit mit Reset-Zeit, Modell, Effort.
- Modus, Modell und Effort sind Dropdowns, jeder Wert mit eigener Farbe.
- Echtes Claude Code im Terminal.
- Eigenes Eingabefeld statt Claudes Eingabezeile: Enter sendet, Shift+Enter neue Zeile, Pfeil hoch holt frühere Eingaben, `/` schlägt Befehle vor, Esc unterbricht Claude, eingefügte Bilder gehen mit.
- Bei Claudes Dialogen (Freigaben, Fragen, Auswahl) geht die Tastatur automatisch ins Terminal.

![Dropdowns für Modus, Modell und Effort](docs/bilder/dropdowns.png)
![Eigenes Rechtsklick-Menü](docs/bilder/menue.png)

**Panel rechts**
- 6 Blöcke: Selbst entschieden, Entscheidung zu treffen, Unklarheiten / Ungeprüft, Ausstehende Fragen, ToDo, ToDo AI.
- Klick auf einen Punkt hakt ihn ab und öffnet ein Antwortfeld.
- Haken und Antworten gehen beim nächsten Prompt als JSON an Claude, unsichtbar im Chat.
- Unten: Start, Ende, Aktivzeit (nur solange das Fenster vorne ist), Claude-Zeit.

## Voraussetzungen

- macOS 13 oder neuer
- Swift aus den Command Line Tools (`xcode-select --install`), Xcode ist nicht nötig
- Claude Code im `PATH`

## Bauen und starten

```
zsh werkzeuge/bauen.sh
open "dist/The Orchestrator.app"
```

Das Skript baut die App, zeichnet die Bilder in `docs/bilder` neu und erzeugt das App-Icon.

Tasten: Cmd+0 Projekte, Cmd+N Ordner hinzufügen, Cmd+T neuer Tab, Ctrl+Tab nächster Tab.

## Einrichten

The Orchestrator braucht zwei kleine Brücken in Claude Code. Beide liegen in `bruecke/`.

**1. Statusline** liefert Modell, Effort, Kontext, Limits und Sessionzeiten.

```json
"statusLine": { "type": "command", "command": "python3 -I /pfad/zu/the-orchestrator/bruecke/statusline.py" }
```

**2. Mod `session-pane`** meldet den Berechtigungsmodus, führt die Dropdowns aus und hängt die Panel-Antworten an den Prompt.

```
claude --plugin-dir /pfad/zu/the-orchestrator/bruecke/session-pane
```

Dauerhaft über `CLAUDE_CODE_PLUGIN_DIRS` in `~/.claude/settings.json` (Abschnitt `env`).
Ohne The Orchestrator zeigt der Mod dasselbe Panel als Pane im normalen Terminal.

**3. Notizdatei**: Claude schreibt die 6 Blöcke nach `~/.claude/notizen/<session-id>.md`.
Am einfachsten über eine Anweisung im Output-Style oder in `CLAUDE.md`, zum Beispiel:

```
&4Selbst entschieden:
&4- Login-Formular nutzt die vorhandene Validierung
&4  - Folge: kein neues Paket nötig

&1Entscheidung zu treffen:
&1- Passwort-Regeln verschärfen?

&6Ungeprüft:
&6- keine

&2Ausstehende Fragen:
&2- Welche Sprache zuerst übersetzen?

&5ToDo:
&5- Texte freigeben

&3ToDo AI:
&3- Screenshots erneuern
```

Die Farbcodes am Zeilenanfang sind optional. Unterpunkte mit zwei Leerzeichen erscheinen als Details.

## Wie die Teile zusammenspielen

Alles hängt an der Session-ID, in `~/.claude/leitstand/`:

| Datei | schreibt | Inhalt |
|---|---|---|
| `<id>.lage.json` | `bruecke/statusline.py` | Statusline-Payload und Sessionzeiten |
| `<id>.modus` | Mod | Berechtigungsmodus |
| `<id>.zeigt` | App | Marke: ein Fenster zeigt diese Session, Statusline und Pane halten sich zurück |
| `<id>.rueck.json` | App | Haken und Antworten aus dem Panel, der Mod hängt sie als JSON an den Prompt |
| `<id>.befehl.json` | App | Slash-Befehle aus den Dropdowns (`/model`, `/effort`), der Mod führt sie aus |

Die Session-Liste kommt aus `claude agents --json --all`. Hintergrund-Sessions öffnet die App mit `claude attach`, andere mit `claude --resume`.
Das Eingabefeld schickt Text per Bracketed Paste und Enter an Claude Code. Slash-Befehle und `@`-Dateien verarbeitet Claude wie getippt.
Intern heißen Paket, Umgebungsvariablen und der Datenordner noch `leitstand`, der frühere Arbeitsname.

## Prüfen ohne Fenster

```
swift build && .build/debug/bilder docs/bilder
LEITSTAND_PROBE=/tmp/probe.png LEITSTAND_START=session .build/debug/Leitstand "<ordner>"
```

`bilder` zeichnet alle Ansichten mit erfundenen Daten und prüft den Parser.
`LEITSTAND_PROBE` startet die App ohne sichtbares Fenster und speichert ein Bild. `LEITSTAND_START` = `projekt` oder `session`.
`LEITSTAND_SENDETEST="<text>"` schickt zusätzlich einen Text über das Eingabefeld.

## Nächste Schritte

- `@`-Dateien im Eingabefeld vorschlagen
- Mitteilung von macOS, sobald eine Session auf Antwort wartet
- Sessions umbenennen, stoppen und archivieren in der Projektansicht
- Diff-Ansicht je Session

## Lizenz

MIT, siehe [LICENSE](LICENSE). Das Terminal stammt aus [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).
