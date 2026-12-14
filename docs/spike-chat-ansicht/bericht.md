# Bericht P3: Chat-Ansicht (claude -p stream-json) gegenueber Terminal-TUI

Stand 2026-12-14, Claude Code 2.1.346, Modell haiku. Pfade relativ zum Run-Ordner (`mitschnitte/`, `reports/`).
Ziel von der Nutzer: die Layout-Fehler-Klasse loswerden (Eingabefeld ueber Claudes TUI-Eingabezeile, Terminal verrutscht), die durch Terminal-Emulation in der Swift-App entsteht.

## Kernaussage
Die Chat-Ansicht entfernt diese Fehler-Klasse an der Wurzel: Es gibt keine Terminal-Emulation, keine TUI-Eingabezeile, keine Zeichenraster-Berechnung. Die Ereignisse kommen als JSON, die UI ist reines SwiftUI. P2 hat das mit Prototyp und 3 Headless-Laeufen belegt (reports/P2-worker.md, mitschnitte/swift-ja.log, swift-nein.log, swift-resume.log). Preis: Alles, was das TUI als fertige Oberflaeche liefert (Menues, Dialoge, Statusline), muss neu gebaut oder ersetzt werden.

## Vergleichstabelle
Status "belegt" = eine Datei im Run-Ordner zeigt den Punkt. Neue Laeufe dieses Pakets heissen `p3-*.ndjson` (Testordner /tmp/claude-chatspike-p3-*).

| Punkt | Chat-Ansicht | Beleg (Datei) | Status |
|---|---|---|---|
| /context | Geht als user-Text, lokale Antwort (synthetic, 0 Kosten) mit Markdown-Tabelle "Tokens 15.5k / 1m". Nur Text, kein Menue. | slash.ndjson | belegt |
| /compact | Geht als user-Text, system/status "compacting" und compact_result. Bei langem Verlauf nicht getestet (leere Session: "Not enough messages"). | slash.ndjson | belegt (nur Fehlerfall) |
| /model | Geht als user-Text: Antwort "Set model to `Sonnet 5.5` for this session only", naechstes init zeigt claude-sonnet-5-5. Kein Auswahlmenue, UI muss selbst Modellliste anbieten und `/model <name>` senden. | p3-slashmix.ndjson | belegt |
| /resume (Slash) | Geht NICHT: Antwort "/resume isn't available in this environment." Resume laeuft stattdessen per Startargument. | p3-slashmix.ndjson | belegt |
| Resume (Argument) | `--resume <id>` und `--continue` gehen, gleiche session_id, Claude kennt den Verlauf. Alter Verlauf wird NICHT erneut ausgegeben, Anzeige muss aus Session-jsonl kommen (der Resume-Reiter 0.18.0 liest sie schon). | resume_1/2/3.ndjson, swift-resume.log | belegt (Verlauf anzeigen ungeprueft) |
| /mcp, /usage | Lokale Textantwort ("29 MCP servers: 4 connected ... Use /mcp in the terminal for details"; /usage mit Session- und Wochenanteil). Kein Dialog. | p3-slashmix.ndjson | belegt |
| Mods (session-pane) | init.plugins listet session-pane (inline, dev-mods) und capabilities `ui_pane_widget_v1`. Ob und welche Pane-/Widget-Ereignisse auf stdout kommen, nicht untersucht. Mods, die ins TUI zeichnen, entfallen vermutlich. | partial_hooks.ndjson (nur init) | ungeprueft: kein Mod-Lauf, Format unbekannt |
| Statusline | Gibt es im Stream nicht. Ersatz: Kontext-% aus assistant.usage / contextWindow (Naeherung), result.total_cost_usd, rate_limit_event mit five_hour/seven_day utilization, Modell aus init. Eigene statusLine-Skripte laufen nicht. | P1-worker.md Frage 7, swift-ja.log ("kontext 2%"), p3-rewind.ndjson (rate_limit_event) | belegt (Ersatz), Original-Statusline entfaellt |
| Skills und Slash-Liste | init liefert slash_commands (58), skills (21), agents (6), plugins, terminal_slash_commands (4: doctor, color, focus, reload-plugins, nur im Terminal). Projekt-Kommando `.claude/commands/hallo.md` steht in der Liste und laeuft per `/hallo` ("KOMMANDO-OK"). Slash-Menue (Tippen von /) muss die UI aus dieser Liste selbst bauen. | partial_hooks.ndjson, p3-cmd.ndjson | belegt |
| Bildeingabe | Geht: content-Array mit image/base64, Antwort "Red.". 1x1-PNG wird von der API abgelehnt, ohne Absturz. UI braucht Einfuegen/Drag-and-drop. | image.ndjson, multi.ndjson | belegt |
| Esc-Esc zurueckspulen | Geht, aber nur mit Umgebungsvariable `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=1`: control_request `rewind_files` mit `user_message_id` (uuid der user-Nachricht; eigene uuid in der Nachricht mitgebbar) liefert `canRewind:true`, die angelegte Datei war danach weg. Ohne Variable: Fehler "File rewinding is not enabled." Konversation wird dabei nicht zurueckgesetzt, nur Dateien (Gespraech zurueck = neuer Prozess mit Resume, ungeprueft). Auswahlliste der Punkte muss die UI aus den user-uuids bauen (`--replay-user-messages`). | p3-rewind.ndjson | belegt (Dateien), Gespraechs-Rewind ungeprueft |
| Hintergrund-Sessions, attach | `claude --bg` verlangt vertrauten Ordner, ohne Trust-Bestaetigung Exit 1. `attach` oeffnet interaktiv im Terminal, kein stream-json-Abgriff in der Help. Fuer die Chat-Ansicht: eigener stream-json-Prozess je Session; ein bg-Lauf mit attach waere nur als Terminal-Reiter moeglich. | swift-bg.log, P1-worker.md Frage 5 | ungeprueft (Trust-Abfrage nur interaktiv) |
| Berechtigungsfragen | Geht nur mit `--permission-prompt-tool stdio`: control_request can_use_tool, Antwort allow (updatedInput) oder deny (message). Ohne das Flag wird sofort abgelehnt. Dateien unter ~/.claude sind nie freigebbar (safetyCheck). permission_suggestions (addRules, destination localSettings) kommen mit; "Ja, immer" per updatedPermissions nicht getestet. | perm_yes_stdio.ndjson, perm_no.ndjson, perm_host_explicit.ndjson, perm_sensitivepath_touch.ndjson, swift-ja.log, swift-nein.log | belegt (Ja/Nein), "Ja immer" ungeprueft |
| Unterbrechen | control_request interrupt: sofortige control_response, Tool gestoppt, Prozess und Session bleiben nutzbar. | interrupt.ndjson | belegt (Protokoll; im UI nur verdrahtet, nicht gelaufen) |
| Streaming-Text | `--include-partial-messages`: stream_event mit text_delta, thinking_delta, input_json_delta (25 Events im Lauf, 61 im Subagent-Lauf). Thinking-Text ist leer (nur Signatur). | partial_hooks.ndjson, p3-subagent.ndjson | belegt |
| Subagent-Anzeige | Subagent-Zeilen tragen parent_tool_use_id (3 assistant, 1 user im Lauf), dazu system/task_started, task_progress (Tokens, Tool-Anzahl), task_updated, task_notification mit subagent_type. Genug fuer eine zugeklappte Subagent-Karte. | p3-subagent.ndjson | belegt |
| Hooks | system/hook_started und hook_response (SessionStart, stdout, exit_code) kommen im Stream. Anzeige moeglich, im Prototyp nicht verdrahtet. | partial_hooks.ndjson | belegt (SessionStart) |
| MCP | init.mcp_servers im Lauf mit `--setting-sources project` leer; `/mcp` meldet 29 Server (4 verbunden). MCP-Tools, Auth-Dialoge, Server-Verwaltung nicht getestet. capabilities nennen mcp_*-Funktionen. | partial_hooks.ndjson, p3-slashmix.ndjson | ungeprueft: kein Lauf mit echtem MCP-Tool |

## Was die Chat-Ansicht besser kann
- Keine Layout-Fehler-Klasse mehr: Eingabefeld ist ein SwiftUI-Feld, nichts wird ueber eine TUI-Zeile gelegt, kein Resize-Problem.
- Echtes Markieren, Scrollen, Schriftgroesse, Zugaenglichkeit statt Zeichenraster.
- Tool-Aufrufe zugeklappt, Berechtigungskarte inline (Prototyp vorhanden), Kontext-% immer sichtbar.
- Mehrere Nachrichten im selben Prozess, Prozess ueberlebt Interrupt.

## Was fehlt oder ist schwaecher als das TUI
- Alle Menues (/model, /resume, /config, /mcp, /agents ...) sind nur Text. Jedes davon, das der Nutzer nutzt, braucht eine eigene UI.
- Statusline und Mods, die ins TUI zeichnen, entfallen; Mod-Verhalten ungeprueft.
- Rewind: nur Dateien belegt, Umgebungsvariable Pflicht, Auswahl-UI fehlt.
- bg/attach nicht ueber stream-json. Terminal-Ansicht muss dafuer bleiben.
- Markdown-Rendering, Diff-Ansicht fuer Edit/Write, Bild einfuegen, Datei-@-Vorschlaege, Plan-Modus-Umschalter: alles neu zu bauen.
- Prototyp-Luecken (P2): Verlauf beim Resume laden, "Ja immer", Subagent-Karten, UI nie gestartet (Layout/Fokus nur per Build geprueft).

## Aufwand und Risiko
Grobe Schaetzung, Stunden bei AI-Arbeit (Claude schreibt, der Nutzer testet), bis die Chat-Ansicht neben dem Terminal im Alltag taugt:

| Baustein | Stunden |
|---|---|
| UI-Feinschliff: Markdown, Scrollen, Fokus, Eingabe (Enter/Shift-Enter), Streaming-Anzeige | 6-10 |
| Resume mit Verlauf aus Session-jsonl, Integration in Reiter/Resume-Liste | 3-5 |
| Slash-Menue aus init-Liste, /model-Auswahl, Modell-/Effort-Wechsel | 3-5 |
| Berechtigungen komplett: "Ja immer", Edit/Write-Diff, Modi | 3-4 |
| Bild einfuegen, Subagent-Karten, Hooks-Zeilen, Statuszeile (Kontext, Limit, Kosten) | 4-6 |
| Rewind (Checkpoints, Auswahl), Interrupt im UI testen | 3-4 |
| Prozess-Lebenszyklus: Absturz, Neustart, Hintergrund-Tasks beim Beenden, Trust-Ordner | 3-5 |
| Tests (Headless-Szenarien, Mitschnitt-Wiedergabe) und Integration in Tabs | 4-6 |
| Summe | ca. 30-45 h |

Risiken:
- Protokoll ist nicht in `claude --help` dokumentiert (`--permission-prompt-tool`, Env-Variable fuer Checkpoints); kann sich mit Claude-Code-Versionen aendern. Gegenmittel: Mitschnitt-Tests je Version.
- Funktionsverlust gegenueber TUI (Menues, Mods, Statusline) kann nerven; deshalb als zweite Ansicht neben dem Terminal, nicht als Ersatz.
- Zwei Ansichten pflegen heisst doppelte Arbeit bei neuen Claude-Funktionen.
- Kontext-% ist Naeherung (Fenstergroesse erst nach erstem result bekannt).
- Der Test lief ohne GUI; echtes Fenster, Fokus und Tastatur sind das groesste unbekannte UI-Risiko.

## Empfehlung: weiterverfolgen, ja (als zweite, optionale Ansicht pro Session, Terminal bleibt)
1. Das Kernproblem ist geloest: Die Layout-Fehler-Klasse entsteht durch Terminal-Emulation und existiert in der Chat-Ansicht nicht; Protokoll und Prototyp laufen Ende-zu-Ende (Frage, Antwort, Resume, Interrupt belegt).
2. Die kritischen Punkte sind belegt machbar: Berechtigungen, Bild, Streaming, Subagent, Hooks, Slash-Befehle aus init, Rewind der Dateien; offene Punkte (bg, Mods, MCP, Ja immer) sind klein oder koennen im Terminal-Reiter bleiben.
3. Das Risiko ist begrenzt und stufenweise: ca. 30-45 h, jede Stufe einzeln nutzbar, das Terminal bleibt als Rueckfall fuer bg/attach, Mods und Menues.
Naechster Schritt (Vorschlag): UI einmal wirklich starten und mit der Nutzer 1 Tag Alltagstest, danach entscheiden, ob Stufe 2 (Resume mit Verlauf, Slash-Menue) gebaut wird.
