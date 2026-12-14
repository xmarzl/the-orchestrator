# P0b Protokoll-Klärung: claude -p stream-json

Stand 2026-12-14, Claude Code 2.1.346, Modell haiku (claude-haiku-5-5).

Platzhalter:
- `WT` = Worktree des Repos.
- `TESTS` = fester Testordner, das cwd aller Läufe. Das Skript liest ihn aus `CLAUDE_TESTDIR`, Standard ist `~/.claude/jobs/chat-ansicht-tests`.
- `CL` = Claude-Nutzerordner (`~/.claude`).
- `RUN` = Run-Ordner des Orchestrators.

Dateien:
- Skripte: `skripte/klaere.py` (Python, `python3 -I klaere.py <szenario>`) und `skripte/q4_bg.sh`.
- Mitschnitte schreiben die Skripte nach `MITSCHNITT_DIR`. Standard ist `$TMPDIR/chat-ansicht-mitschnitte`. Für diesen Bericht war es `RUN/mitschnitte`, nicht im Repo, weil sie private Pfade, Session-IDs und Hook-Kontext enthalten.
- Format der Mitschnitte: Je Zeile steht `{"dir":"in|out|err","t":sek,"msg":...}`. Die erste in-Zeile enthält argv und cwd, die letzte `{"_exit":n}`.
- Hilfsdateien im Repo: `testdaten/mcp_test_server.py` (MCP-Server per stdio), `testdaten/hook_kontext.py` (UserPromptSubmit-Hook).
- Session-IDs stehen in `RUN/mitschnitte/sessions.txt`, Spuren in CL in `RUN/mitschnitte/aufraeumen.txt`.

Basis-Aufruf (in `klaere.py` heißt er `BASIS`):
```
claude -p --input-format stream-json --output-format stream-json --verbose --model haiku --strict-mcp-config
```
`--strict-mcp-config` steht erst seit der Bereinigung in BASIS. Die Mitschnitte dieses Berichts entstanden ohne den Schalter, nur q2_mcp hatte ihn. Die Befunde hängen nicht daran. Nur die Token-Zahlen in Frage 6 enthalten die MCP-Werkzeuge des Nutzers.
`PROJ` = BASIS + `--setting-sources project`. Damit gelten keine Allow-Regeln des Nutzers, und die Frage kommt sicher.
`FRAGE` = `--permission-mode default --permission-prompt-tool stdio`.

## Übersicht

| # | Frage | Urteil | Beleg-Befehl -> exit |
|---|---|---|---|
| 1 | Ja immer per updatedPermissions | Ja (Ziel session und localSettings) | `python3 -I klaere.py q1_session` -> 0, `q1_kontrolle` -> 0, `q1_local` -> 0 |
| 2 | MCP-Tool als mcp__server__tool mit can_use_tool | Ja | `python3 -I klaere.py q2_mcp` -> 0 |
| 3 | Gespräch zurücksetzen | Ja, auf zwei Wegen: `--resume-session-at` und control_request `rewind_conversation` | `python3 -I klaere.py q3_rewind` -> 0, `q3_ctl` -> 0 |
| 4 | --bg / attach mit stream-json | Nein | `./q4_bg.sh` -> 0 (Skript), darin `claude --bg -p ...` -> exit 1 |
| 5a | Hooks im -p-Modus, additionalContext | Ja | `python3 -I klaere.py q5_hooks` -> 0 |
| 5b | Mods/Plugins im -p-Modus | Ja, der Mod lädt und `session.start` läuft. Pane und Widgets sind ungeprüft | `python3 -I klaere.py q5_mods_q6` -> 0 |
| 6 | Kontext-Prozent | Formel belegt, contextWindow kommt im result | `python3 -I klaere.py q5_mods_q6` -> 0 |

## Frage 1: Ja immer (updatedPermissions)

Urteil: **Ja.** Mit `updatedPermissions` fragt claude beim zweiten gleichen Aufruf nicht mehr. Ohne `updatedPermissions` fragt claude erneut.

Aufrufe:
- `q1_kontrolle`: PROJ + FRAGE + `--replay-user-messages`. Nur `allow`, kein updatedPermissions.
- `q1_session`: wie oben, dazu `updatedPermissions` mit Ziel `session`.
- `q1_local`: Ziel `localSettings`. Lauf a2 mit `--setting-sources project,local`, dann ein neuer Prozess b mit `--setting-sources project,local`.

Ablauf in jedem Lauf:
1. Nachricht 1: „Run exactly this Bash command … `python3 -c "print(6*7)"`“
2. Die Frage mit allow beantworten.
3. Nachricht 2: „Run exactly the same Bash command again …“

JSON-Form der Antwort auf `can_use_tool`. Das Skript nimmt die `permission_suggestions` aus der Frage unverändert und ersetzt nur `destination` (q1_session.ndjson, t=1.33):
```
{"type":"control_response","response":{"subtype":"success","request_id":"0e787a4e-…",
 "response":{"behavior":"allow","updatedInput":{"command":"python3 -c \"print(6*7)\"","description":"…"},
  "updatedPermissions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"python3 -c \"print(6*7)\""}],
                         "behavior":"allow","destination":"session"}]}}}
```

Ergebnis:

| Lauf | 2. Aufruf | tool_result_meta beim 2. Aufruf | Datei |
|---|---|---|---|
| q1_kontrolle (nur allow) | neue `can_use_tool`-Frage | `{"decision":"reject","source":"user_reject"}` (das Skript lehnt die 2. Frage ab) | q1_kontrolle.ndjson |
| q1_session | keine Frage, Tool läuft, "42" | `{"decision":"accept","source":"config","reason_type":"subcommandResults"}` | q1_session.ndjson |
| q1_local_a2 (localSettings, Quellen project,local) | keine Frage | wie oben | q1_local_a2.ndjson |
| q1_local_b (neuer Prozess, Quellen project,local) | keine Frage, auch nicht beim 1. Aufruf | `{"decision":"accept","source":"config",…}` | q1_local_b.ndjson |
| q1_local_a (1. Lauf, nur Quelle project) | **Frage kam erneut**, obwohl die Regel in der Datei steht | – | q1_local_a.ndjson |

Beim 1. Aufruf ist das Ergebnis immer `{"decision":"accept","source":"user_temporary"}`.

Was claude bei `localSettings` in `<cwd>/.claude/settings.local.json` schreibt (RUN/mitschnitte/q1_local_settings.json):
```
{ "permissions": { "allow": [ "Bash(python3 -c \"print\\(6*7\\)\")" ] } }
```
- Regel-Syntax in der Datei: `Tool(Inhalt)`. Klammern im Inhalt werden mit `\(` `\)` maskiert.
- Im Protokoll geht die Regel getrennt: `{"toolName":"Bash","ruleContent":"…"}`.
- Bei MCP-Tools fehlt `ruleContent`: `{"toolName":"mcp__pruef__addiere"}` (q2_mcp.ndjson).
- Die Testdatei hat das Skript danach wieder gelöscht.

Hinweise für die App:
- `destination: "session"` gilt nur für den laufenden Prozess. Beim Resume in einem neuen Prozess gilt die Regel vermutlich nicht mehr (ungeprüft).
- `localSettings` greift nur, wenn die Quelle `local` geladen ist. Ohne `--setting-sources` sind alle Quellen geladen, das ist der App-Normalfall.
- Die Vorschläge kommen fertig in `permission_suggestions` (immer `destination:"localSettings"`). „Ja immer“ = Vorschläge zurücksenden und `destination` wählen.
- Andere Ziele (`userSettings`, `projectSettings`) sind nicht getestet. Sie würden echte Einstellungsdateien ändern.
- Nebenbefund: Mit `--replay-user-messages` kommt die eigene control_response noch einmal auf stdout. Ohne das Flag kommt sie nicht (q2_mcp, q1_local_b).

## Frage 2: MCP-Tool-Lauf

Urteil: **Ja.** Das Tool erscheint als `tool_use` mit dem Namen `mcp__pruef__addiere` und löst `can_use_tool` aus.

Aufruf (`q2_mcp`):
```
PROJ + FRAGE + --mcp-config '{"mcpServers":{"pruef":{"type":"stdio","command":"python3","args":["-I","WT/docs/chat-ansicht/testdaten/mcp_test_server.py"]}}}' --strict-mcp-config
```
Prompt: „Call the MCP tool mcp__pruef__addiere with a=2 and b=3 …“

Mitschnitt q2_mcp.ndjson:
- `system/init`: `"mcp_servers":[{"name":"pruef","status":"connected","source":"dynamic"}]`. Das Tool `mcp__pruef__addiere` steht in `tools`.
- Erst `tool_use` **ToolSearch** mit `{"query":"select:mcp__pruef__addiere"}`. MCP-Tools sind „deferred“ und müssen erst geladen werden. Das tool_result enthält `tool_reference`. ToolSearch ist ohne Frage erlaubt (`source:"config"`).
- Dann `tool_use` `{"name":"mcp__pruef__addiere","input":{"a":2,"b":3}}`.
- Die Frage:
```
{"type":"control_request","request_id":"5b1d44d2-…","request":{"subtype":"can_use_tool","tool_name":"mcp__pruef__addiere",
 "mcp_server":{"name":"pruef","source":"dynamic"},"display_name":"Addiere","input":{"a":2,"b":3},
 "permission_suggestions":[{"type":"addRules","rules":[{"toolName":"mcp__pruef__addiere"}],"behavior":"allow","destination":"localSettings"}],
 "server_policy_ask_only":false,"tool_use_id":"toolu_01PdFn…"}}
```
- Nach allow kommt das tool_result. Bei MCP ist `content` **ein Array**, kein String: `[{"type":"text","text":"Summe: 5"}]`. Die Antwort ist „Summe: 5“.

Für die App:
- `display_name` und `mcp_server.name` eignen sich für die Karte.
- `tool_result.content` kann String oder Array sein.

## Frage 3: Gespräch zurücksetzen (Rewind)

Urteil: **Ja, zwei Wege sind belegt.** Für Dateien gilt weiter `rewind_files` aus dem Spike (siehe unten).

### Weg A: neuer Prozess mit `--resume <id> --resume-session-at <assistant-uuid>`
`--resume-session-at` steht nicht in `claude --help`, claude nimmt es aber ohne Fehler an.

Aufrufe (`q3_rewind`):
1. q3_rewind_a: PROJ + `--replay-user-messages`. „Remember APFEL“, dann „Also remember BIRNE“.
2. Drei neue Prozesse fragen jeweils: „List every word I asked you to remember …“

| Lauf | Argumente | session_id | Antwort |
|---|---|---|---|
| q3_rewind_b_at | `--resume <sid> --resume-session-at <uuid der assistant-Antwort auf APFEL>` | gleich (`<sid>`) | `APFEL` |
| q3_rewind_c_plain | `--resume <sid>` danach, ohne -at | gleich | `APFEL` |
| q3_rewind_d_fork_at | `--resume <sid> --resume-session-at <dieselbe uuid> --fork-session` | neu | `APFEL` |

Bedeutung:
- `--resume-session-at` setzt das Gespräch auf den Stand nach dieser assistant-Nachricht zurück.
- Ohne `--fork-session` gilt der neue Zweig auch für spätere Resumes: Lauf c sieht BIRNE nicht mehr. Das Zurücksetzen bleibt also bestehen.
- Mit `--fork-session` bleibt die alte Session unberührt, und es entsteht eine neue ID.
- Ob die Session-jsonl abgeschnitten wird oder nur verzweigt: ungeprüft. Ein Hook sperrt Workern das Lesen der Session-Dateien.

### Weg B: control_request `rewind_conversation` im laufenden Prozess
Gefunden durch einen Probe-Request in q3_rewind_a: `{"subtype":"rewind_conversation"}` ergibt den Fehler `"rewind_conversation: target_message_uuid must be a string"`. Ein unbekannter Subtype ergibt dagegen `"Unsupported control request subtype: …","error_code":"unsupported_request"` (q3_ctl_lauf1).

Aufruf (`q3_ctl`): PROJ + `--replay-user-messages`. Drei user-Nachrichten APFEL, BIRNE, KIRSCHE, jede mit eigener `uuid` im user-Objekt. Die replay-uuid ist gleich der mitgegebenen uuid.
```
{"type":"control_request","request_id":"rw-1","request":{"subtype":"rewind_conversation","target_message_uuid":"<uuid der user-Nachricht>"}}
```

| Lauf | Ziel | Antwort |
|---|---|---|
| lauf1 | BIRNE (vorletzte user-Nachricht) | `{"rewound":false,"error":"stale target","reason":"stale_target"}` |
| lauf2 | BIRNE, direkt nach `result` | `"reason":"turn_running"` |
| lauf2 | uuid einer assistant-Nachricht | `"reason":"target_not_found"` |
| lauf3 | BIRNE nach 3 s Pause | `stale_target` |
| lauf3 | KIRSCHE (letzte user-Nachricht) | `rewound:true`. Folgefrage ergibt `APFEL, BIRNE` |
| q3_ctl (lauf4) | BIRNE, dann KIRSCHE, dann BIRNE | false, true, true. Folgefrage ergibt `APFEL` |

Erfolgsantwort (q3_ctl.ndjson):
```
{"type":"control_response","response":{"subtype":"success","request_id":"rw-1","response":{"rewound":true,
 "targetMessageUuid":"4c26e71a-…","prefillText":"Remember the word KIRSCHE. Reply only: ok",
 "precedingAssistantUuid":"8e76bde4-…","removedUserMessageUuids":["4c26e71a-…"],
 "firstRemovedUuids":["4c26e71a-…","a41ae34f-…"],"lastKeptUuids":["ed3416c6-…","95c3c510-…","637c067d-…","8e76bde4-…"]}}}
```

Regeln, soweit belegt:
- Das Ziel ist die uuid einer **user**-Nachricht.
- Es geht nur die **jeweils letzte** user-Nachricht. Ältere ergeben `stale_target`. Weiter zurück geht es schrittweise, mit einem Request je Nachricht.
- Während eines Turns gibt es `turn_running`. Das kommt auch direkt nach `result`, nach 3 s Pause ging es.
- Die Ziel-Nachricht und alles danach wird entfernt. `prefillText` ist der Text für das Eingabefeld, wie bei Esc-Esc im TUI.
- `init.capabilities` enthält `rewind_replaces_restart_v1`.

Nicht geprüft:
- Ob `rewind_conversation` beim späteren `--resume` bestehen bleibt.
- Wie die Dateien dabei mitlaufen.
- Die genaue Wartezeit nach `result`.

### Dateien (aus dem Spike, hier nicht wiederholt)
- `rewind_files` mit `user_message_id` geht nur mit `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=1`. Beleg: `p3-rewind.ndjson` im Run-Ordner `2026-12-14-chat-ansicht-spike`.
- Hier nicht wiederholt, weil Schreiben im Testordner (unter dem Claude-Nutzerordner) am safetyCheck scheitert.
- Dateien und Gespräch zusammen zurücksetzen: ungeprüft.

## Frage 4: Hintergrund-Sessions (--bg, attach)

Urteil: **Nein**, eine Verbindung mit stream-json geht nicht.

`./q4_bg.sh` lief mit exit 0. Mitschnitt RUN/mitschnitte/q4_bg.log:
- `claude --bg -p --input-format stream-json --output-format stream-json --verbose --model haiku` gibt exit 1:
  `--bg and --print conflict: --print never starts the interactive session that claude agents attaches to, so the job would be unattachable.`
- `claude --bg --model haiku "…"` im Testordner gibt exit 1: `Workspace not trusted. Run claude in … once and accept the trust prompt`. Der Ordner ist nicht vertraut. Die Trust-Einstellung wurde absichtlich nicht geändert. Darum wurde keine bg-Session erzeugt.
- `claude attach --help`: „Open the background session in this terminal (← to return to agent view · ctrl+z …)“. Das ist rein interaktiv, es gibt keine Option für ein Ausgabeformat.
- `claude attach 00000000` ohne TTY gibt exit 1: „No session matching …“.
- `claude logs <id>` druckt laut Help nur die „recent terminal output“.

Folgerung:
- Eine bg-Session kann nur als Terminal-Reiter angehängt werden. Das ist der heutige Weg der App.
- Die Chat-Ansicht braucht einen eigenen `-p`-Prozess, der die Session per `--resume <id>` fortsetzt. Er darf nicht gleichzeitig mit der laufenden bg-Session auf derselben ID arbeiten (Konflikt ungeprüft).

## Frage 5: Hooks und Mods im -p-Modus

### 5a Hooks
Urteil: **Ja.** settings-Hooks feuern im -p-stream-json-Modus. Der `additionalContext` eines UserPromptSubmit-Hooks kommt bei Claude an.

Aufruf (`q5_hooks`):
```
PROJ + --include-hook-events --settings '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"python3 -I 'WT/docs/chat-ansicht/testdaten/hook_kontext.py'"}]}]}}'
```
Der Hook gibt `{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"Das Kennwort lautet QUITTE."}}` aus.

Mitschnitt q5_hooks.ndjson:
- `system/hook_started` und `system/hook_response` mit `"hook_event":"UserPromptSubmit","exit_code":0,"outcome":"success"` und stdout. Sie kommen vor `system/init`.
- Frage: „What is the Kennwort …?“ Antwort: `QUITTE`.
- Payload des Hooks (RUN/mitschnitte/hook_payload.json, das Skript setzt `MITSCHNITT_DIR` für den Hook): `session_id, transcript_path, cwd, prompt_id, permission_mode:"default", hook_event_name, prompt`.

Hooks aus den Nutzer-Einstellungen (Lauf q5_mods_q6, ohne `--setting-sources`): Es kamen `SessionStart:startup` mit additionalContext und mehrere `UserPromptSubmit`-Hooks. Sie feuern also auch im -p-Modus. Der Inhalt ist privat und steht nur im Mitschnitt in RUN.

### 5b Mods / Plugins (session-pane)
Urteil: **Ja, der Mod lädt und läuft.** Ob Pane und Widgets im Stream sichtbar werden: **ungeprüft**.

Aufruf (`q5_mods_q6`): BASIS + `--include-hook-events --permission-mode default` mit allen Nutzer-Einstellungen.
- `init.plugins` enthält `session-pane` (source `session-pane@inline`, Pfad `CL/dev-mods/…/session-pane`). Die Marketplace-Kopie `session-pane@the-orchestrator` steht laut `claude plugin list` auch als installiert drin. Im Lauf geladen war die inline-Kopie.
- `init.slash_commands` enthält `pane`. Diesen Befehl meldet der Mod in `session.start` per `$.command.register` an (bruecke/session-pane/hooks/register.tsx).
- Der Mod hat `CL/leitstand/<sid>.modus` mit dem Inhalt `default` geschrieben (modusMelden in `session.start`). Damit läuft der Mod-Code im -p-Modus.
- Nachgeprüft in CL/leitstand: Die `.modus`-Datei gibt es für **alle 15 Läufe**, auch für die mit `--setting-sources project`. Die inline geladene Kopie des Mods lädt also auch dann.
- Für die App heißt das: Jede Chat-Session erzeugt eine `.modus`-Datei, so wie im Terminal.
- `befehle.json` fehlt. Das ist erwartet: Der Mod schreibt sie nur, wenn die App die Session zeigt (Marke `.zeigt`).
- `init.capabilities` nennt `ui_pane_widget_v1` und `ui_surface_v1`. Pane- oder Widget-Ereignisse kamen im Lauf nicht auf stdout.
- Ob der `prompt.submit`-Anhang des Mods im -p-Modus wirkt: ungeprüft. Er braucht Haken und Antworten aus dem Pane.

## Frage 6: Kontext-Prozent

Urteil: **Kontextfüllung = `input_tokens + cache_read_input_tokens + cache_creation_input_tokens` aus `message.usage` der letzten echten assistant-Zeile** (nicht `<synthetic>`). Das Fenster kommt als `result.modelUsage[<modell>].contextWindow`.

Beleg q5_mods_q6.ndjson (Nachricht „Reply OK“, danach `/context` im selben Prozess):
- letzte assistant.usage: `input_tokens 2, cache_creation_input_tokens 31364, cache_read_input_tokens 12550, output_tokens 1`. Summe der drei Eingabe-Felder: **43916**.
- `/context` (synthetic) meldet `**Tokens:** 43.9k / 1m (4%)`. Das passt genau.
- `result.modelUsage`: `{"claude-haiku-5-5":{…,"contextWindow":1000000,"maxOutputTokens":128000,…}}`.
- Das `result` nach `/context` hat `usage` mit lauter Nullen, `modelUsage` aber kumuliert. `result.usage` taugt also nicht.

Gegenbeleg q2_mcp.ndjson (ein Turn mit 3 API-Aufrufen: ToolSearch, MCP-Tool, Antwort):
- letzte assistant.usage ergibt `2 + 22691 + 111 = 22804`.
- `result.usage` ergibt `6 + 61984 + 5932 = 67922`. Das ist über die Aufrufe des Turns summiert und viel zu hoch.
- `modelUsage` ist ebenfalls kumuliert.

Für die App:
- Prozent = Summe / contextWindow.
- Das Fenster ist erst nach dem ersten `result` bekannt. Vorher hilft ein Standardwert je Modell (Annahme, nicht belegt).
- `output_tokens` der letzten Antwort zählen erst im nächsten Turn als Eingabe mit. Im Beleg war das zu klein zum Unterscheiden.
- Die assistant-Zeile mit `output_tokens` ist eine Momentaufnahme (1 statt 4 im result).
- `/context` zeigt zusätzlich „Autocompact buffer 33k“. Ob die TUI-Statusline das abzieht: ungeprüft.

## Erzeugte Sessions und Spuren (Aufräumen durch den Orchestrator)

- 15 Sessions im cwd TESTS. Dazu kommt 1 Session aus der Anmeldeprüfung (`claude -p`, Text-Ausgabe), deren ID nicht erfasst wurde.
- Jede dieser Sessions hat eine Datei `CL/leitstand/<sid>.modus` vom Mod.
- IDs und Dateiliste stehen nur in `RUN/mitschnitte/sessions.txt` und `RUN/mitschnitte/aufraeumen.txt`, nicht im Repo.
- Es wurde keine bg-Session erzeugt, beide `--bg`-Aufrufe endeten mit exit 1.
- Der Testordner ist wieder leer. Die angelegte `.claude/settings.local.json` hat das Skript gelöscht.
