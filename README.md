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
- Neue Sessions starten als Hintergrund-Session: Sie überleben einen Neustart der App.
- Beendete Sessions der letzten 7 Tage stehen zugeklappt darunter, ein Klick setzt sie fort.
- Sessions anpinnen, in eigene Gruppen sortieren, Gruppen einklappen, neue Session direkt in einer Gruppe starten.
- Rechtsklick: umbenennen, Session-ID kopieren, anpinnen, in Gruppe hinzufügen, beenden, aus der Liste entfernen.
- Umbenennen wirkt in Claude Code selbst: laufende Sessions über `/rename`, beendete über einen Namenseintrag im Verlauf.

![Projekt-Übersicht](docs/bilder/karten.png)
![Projekt mit Gruppe und angepinnter Session](docs/bilder/projekt.png)

**Glühbirne**
- Aus: alles ruhig.
- Leuchtet: mindestens eine Session arbeitet.
- Blinkt orange: eine Session wartet auf Antwort.
- Klick: Liste der Projekte mit aktiven Sessions, Klick auf eine Session öffnet sie.

**Session-Fenster**
- Titelleiste: der volle Pfad des Session-Ordners.
- Kopfleiste: Session-ID (Klick kopiert), Berechtigungsmodus, Balken für Kontext, 5 Stunden, 7 Tage und Modell-Limit mit Reset-Zeit, Modell, Effort.
- Modus, Modell und Effort sind Dropdowns, jeder Wert mit eigener Farbe.
- Echtes Claude Code im Terminal.
- Eigenes Eingabefeld statt Claudes Eingabezeile. Claudes eigene Zeile nimmt keinen Text mehr an, auch kein Diktat.
  - Enter sendet, Shift+Enter macht eine neue Zeile.
  - `/` schlägt alle Befehle der Session vor, auch Skills, Plugins und MCP, mit Beschreibung.
  - `@` schlägt Dateien des Projektordners vor.
  - Cmd+V fügt Bilder an der Schreibstelle als „[Bild 1]“ ein, danach geht das Schreiben weiter.
  - Bilder und Dateien lassen sich irgendwo auf das Session-Fenster ziehen und landen im Eingabefeld.
  - Pfeil hoch holt frühere Eingaben, Pfeil links im leeren Feld führt zurück zum Projekt.
  - `!befehl` läuft als Shell-Befehl wie in Claude Code.
  - Esc unterbricht Claude, Shift+Tab schaltet den Modus, Ctrl+O, Ctrl+T und Ctrl+B gehen an Claude.
- Bei Claudes Dialogen (Freigaben, Fragen, Auswahl) geht die Tastatur nach einer Sekunde ins Terminal.

![Dropdowns für Modus, Modell und Effort](docs/bilder/dropdowns.png)
![Eigenes Rechtsklick-Menü](docs/bilder/menue.png)

**Panel rechts**
- 6 Blöcke: Selbst entschieden, Entscheidung zu treffen, Unklarheiten / Ungeprüft, Ausstehende Fragen, ToDo, ToDo AI.
- Klick auf einen Punkt hakt ihn ab und öffnet ein Antwortfeld.
- Haken und Antworten hängt das Eingabefeld beim Senden sichtbar als JSON an die Nachricht.
- Vor dem Senden zeigt das Eingabefeld, wie viele Antworten mitgehen.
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

**2. Mod `session-pane`** meldet den Berechtigungsmodus und die Befehlsliste, führt die Dropdowns aus und hängt die Panel-Antworten an den Prompt.

```
claude --plugin-dir /pfad/zu/the-orchestrator/bruecke/session-pane
```

Dauerhaft über `CLAUDE_CODE_PLUGIN_DIRS` in `~/.claude/settings.json` (Abschnitt `env`).
Ohne The Orchestrator zeigt der Mod dasselbe Panel als Pane im normalen Terminal.

**3. Notizdatei**: Claude schreibt die 6 Blöcke nach `~/.claude/notizen/<session-id>.md`.
Am einfachsten über eine Anweisung im Output-Style oder in `CLAUDE.md`. Die Blocknamen bestimmen die Kachelfarbe, zum Beispiel:

```
Selbst entschieden:
- Login-Formular nutzt die vorhandene Validierung
  - Folge: kein neues Paket nötig

Entscheidung zu treffen:
- Passwort-Regeln verschärfen?

Ungeprüft:
- keine

Ausstehende Fragen:
- Welche Sprache zuerst übersetzen?

ToDo:
- Texte freigeben

ToDo AI:
- Screenshots erneuern
```

Unterpunkte mit zwei Leerzeichen erscheinen als Details. Farbcodes wie `&4` am Zeilenanfang werden ignoriert.

## Wie die Teile zusammenspielen

Alles hängt an der Session-ID, in `~/.claude/leitstand/`:

| Datei | schreibt | Inhalt |
|---|---|---|
| `<id>.lage.json` | `bruecke/statusline.py` | Statusline-Payload und Sessionzeiten |
| `<id>.modus` | Mod | Berechtigungsmodus |
| `<id>.zeigt` | App | Marke: ein Fenster zeigt diese Session, Statusline und Pane halten sich zurück |
| `<id>.rueck.json` | App | Haken und Antworten aus dem Panel. Die App hängt sie als JSON an die Nachricht. Im normalen Terminal hängt sie der Mod unsichtbar an |
| `<id>.befehl.json` | App | Slash-Befehle aus Dropdowns und Umbenennen (`/model`, `/effort`, `/rename`), der Mod führt sie aus, auch ohne offenes Fenster |
| `<id>.befehle.json` | Mod | Alle Slash-Befehle der Session mit Beschreibung, für die Vorschläge im Eingabefeld |

Die Session-Liste kommt aus `claude agents --json --all`. Neue Sessions startet die App mit `claude --bg`, beendete setzt sie mit `claude --bg --resume` fort, beide hängt sie mit `claude attach` an. Beendete Sessions liest sie aus `~/.claude/projects`.
Das Eingabefeld schickt Text per Bracketed Paste und Enter an Claude Code. Slash-Befehle, `@`-Dateien und `!`-Befehle verarbeitet Claude wie getippt. Eingefügte Bilder legt die App als PNG in `~/.claude/leitstand/bilder` ab. Beim Senden wird aus „[Bild 1]“ der Dateipfad, Claude liest das Bild daraus.
Intern heißen Paket, Umgebungsvariablen und der Datenordner noch `leitstand`, der frühere Arbeitsname.

## Prüfen ohne Fenster

```
swift build && .build/debug/bilder docs/bilder
LEITSTAND_PROBE=/tmp/probe.png LEITSTAND_START=session .build/debug/Leitstand "<ordner>"
```

`bilder` zeichnet alle Ansichten mit erfundenen Daten und prüft den Parser.
`LEITSTAND_PROBE` startet die App ohne sichtbares Fenster und speichert ein Bild. `LEITSTAND_START` = `projekt` oder `session`.
`LEITSTAND_START=attach:<kurz-id>` hängt eine Hintergrund-Session an.
`LEITSTAND_SENDETEST="<text>"` schickt Texte über das Eingabefeld, mehrere mit `|||` getrennt, `vorher [BILD:<pfad>] nachher` setzt ein Bild mitten in den Text, `PANEL:<antwort>|<text>` beantwortet vorher eine Frage im Panel, `ABLAGE:<pfad>|<text>` legt eine Datei wie beim Ziehen ab, `TIPPEN:<text>` schreibt nur ins Feld.
`LEITSTAND_PROTOKOLL=1` meldet jede Sekunde, ob das Eingabefeld Claudes Zeile abdeckt.

## Nächste Schritte

- Verlaufssuche (Ctrl+R) und externer Editor (Ctrl+G) im Eingabefeld
- Mitteilung von macOS, sobald eine Session auf Antwort wartet
- Sessions umbenennen, stoppen und archivieren in der Projektansicht
- Diff-Ansicht je Session

## Lizenz

MIT, siehe [LICENSE](LICENSE). Das Terminal stammt aus [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).
