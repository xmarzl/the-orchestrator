# P1 Protokoll-Forschung: claude -p stream-json (Claude Code 2.1.346, Modell haiku)

Skript: `skripte/drive.py` (python3 -I drive.py <szenario>; Szenarien: perm_yes, perm_no, perm_yes_stdio, perm_host_explicit, interrupt, multi, resume, image, slash, partial_hooks).
Mitschnitte `mitschnitte/*.ndjson`: je Zeile `{"dir":"in|out|err","t":sek,"msg":<json>}`; erste in-Zeile enthaelt argv und cwd; letzte `{"_exit":n}`.
Basis-Argumente: `-p --input-format stream-json --output-format stream-json --verbose --model haiku --setting-sources project`, Testordner je neu unter ~/.claude/jobs/6e3a0c57/tmp/. 14 Claude-Laeufe (Limit 15), kein Lauf ueber 30 s Nutzdauer.
Dateinamen: `perm_default_noprompttool.ndjson` = Lauf ohne Prompt-Tool (Skript-Szenario perm_yes); `perm_sensitivepath_touch.ndjson` = allererster Lauf (touch im Testordner, siehe Befund B, mit altem Prompt); `interrupt_idle_sleepblocked.ndjson` = erster Interrupt-Lauf (altes Prompt); `perm_yes_stdio.ndjson` entstand mit denselben Argumenten wie Szenario perm_yes_stdio.

## Frage 1: Berechtigungsfrage
Urteil: GEHT, aber NUR mit `--permission-prompt-tool stdio`.

Befund A, ohne Prompt-Tool (`perm_default_noprompttool.ndjson`) und mit explizit `--permission-prompts host` (`perm_host_explicit.ndjson`): KEIN control_request. Das Tool wird sofort abgelehnt, system/permission_denied + tool_result is_error "This command requires approval". Claude meldet es dem Nutzer. `--permission-prompts host` ist laut Help nur "SDK-Host oder --permission-prompt-tool", allein reicht es nicht. `--permission-prompt-tool` steht nicht in `claude --help`, wird aber akzeptiert (Wert `stdio`).
Befund B, Testordner unter ~/.claude (`perm_sensitivepath_touch.ndjson`): system/permission_denied, decision_reason_type "safetyCheck", "sensitive file", keine Frage. Chat-Ansicht: Dateien unter ~/.claude sind nie per Frage freigebbar.

Mit `--permission-prompt-tool stdio` (`perm_yes_stdio.ndjson`, `perm_no.ndjson`), Tool Bash, Mode default, keine Allow-Regeln (setting-sources project):

control_request (stdout):
```
{"type":"control_request","request_id":"6e06eaf5-844a-42d9-abd8-0e2f8cbba94c","request":{"subtype":"can_use_tool","tool_name":"Bash","display_name":"Bash","input":{"command":"python3 -c \"print(6*7)\"","description":"Run python3 one-liner printing 6*7"},"description":"Run python3 one-liner printing 6*7","permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"python3 -c \"print(6*7)\""}],"behavior":"allow","destination":"localSettings"}],"decision_reason":"This command requires approval","decision_reason_type":"other","tool_use_id":"toolu_013R8ryh5ZNRW4X2sBiYSVXV"}}
```
control_response Ja (stdin):
```
{"type":"control_response","response":{"subtype":"success","request_id":"<gleiche id>","response":{"behavior":"allow","updatedInput":{<input unveraendert oder geaendert>}}}}
```
Danach laeuft das Tool: tool_result "42", `tool_result_meta[0].permission_decision = {"decision":"accept","source":"user_temporary"}`; Claude: "The command ran and printed 42."
control_response Nein (stdin):
```
{"type":"control_response","response":{"subtype":"success","request_id":"<id>","response":{"behavior":"deny","message":"Nutzer lehnt ab"}}}
```
Ergebnis: tool_result `{"content":"Nutzer lehnt ab","is_error":true}`, meta `permission_decision {"decision":"reject","source":"user_reject"}`. Claude sagt es: "The command did not run. Your permission setting declined the Bash call ..." (Ablehnungstext geht als tool_result zu Claude, frei waehlbar).
Nicht getestet: `permission_suggestions` zurueckgeben (updatedPermissions "immer erlauben"), Write/Edit-Eingaben, `--permission-prompts none` als Lauf (Help: alles Fragliche wird abgelehnt).

## Frage 2: Unterbrechen
Urteil: GEHT. Beleg `interrupt.ndjson` (Bash `python3 -c "import time; time.sleep(60)"`, bypassPermissions, Interrupt nach ca. 6 s).
stdin: `{"type":"control_request","request_id":"int-1","request":{"subtype":"interrupt"}}`
stdout sofort (6,51 s):
- `{"type":"control_response","response":{"subtype":"success","request_id":"int-1","response":{"still_queued":[]}}}`
- system/task_notification status "stopped"
- user tool_result "The user doesn't want to proceed with this tool use ... this call was stopped" (is_error), dann user text "[Request interrupted by user for tool use]"
- result subtype success, stop_reason "tool_use" (kein eigener Fehler-Subtype)
Der Prozess lebt weiter; naechste user-Nachricht ("Say the word pong") im selben Prozess: neues system/init (gleiche session_id), Antwort "pong", result. Session danach nutzbar.
Beleg `interrupt_idle_sleepblocked.ndjson`: Claude hat `sleep 60` hier blockiert und in den Hintergrund gelegt; Interrupt im Leerlauf liefert trotzdem control_response success mit `still_queued: []`. Nach stdin-Ende blieb der Prozess wegen des Hintergrund-Tasks ueber 20 s offen (kein sauberer Exit).

## Frage 3: Fortsetzen
Urteil: --resume und --continue GEHEN; Lesen der Session-jsonl UNGEPRUEFT.
- session_id kommt im ersten system/init (Feld `session_id`) und in fast jeder weiteren Zeile.
- `resume_1.ndjson` (neue Session, Geheimwort PUMPERNICKEL) -> `resume_2_resume.ndjson` (`--resume <id>`, neuer Prozess, gleicher Ordner) und `resume_3_continue.ndjson` (`--continue`): beide antworten "PUMPERNICKEL", Claude sieht also den Verlauf. session_id bleibt dieselbe (33befc9f-...); `--fork-session` wuerde eine neue erzeugen (nicht getestet).
- Alter Verlauf wird beim Resume NICHT erneut auf stdout ausgegeben; Anzeige alter Nachrichten muss aus der Datei kommen.
- Session-Datei (Unterordner "projects" in ~/.claude, je cwd ein Ordner, darin <session_id>.jsonl): Lesen wurde durch den Orchestrator-Hook (sperre.py) fuer diesen Worker gesperrt, daher nicht geprueft. Belegt ist nur init.memory_paths.auto: Ordnername = cwd mit `/`, `.` und `_` zu `-` ersetzt (Beispiel `-Users-user--claude-jobs-6e3a0c57-tmp-partial-hooks-aw33d026`). Der Resume-Reiter (0.18.0) im Projektcode liest die Verlaeufe schon, das ist der bessere Beleg.

## Frage 4: Mehrere Nachrichten, Bild
Urteil: GEHT (Text und Bild).
- `multi.ndjson`: drei user-Nachrichten nacheinander, stdin offen. Pro Nachricht ein result. Kontext bleibt erhalten. (Haiku antwortete beim Merken der 42 falsch mit "7", Modellfehler, kein Protokollthema.)
- Format user-Nachricht: `{"type":"user","message":{"role":"user","content":"Text"}}` (content auch Array).
- `--replay-user-messages`: user-Nachricht kommt auf stdout zurueck mit `session_id`, `parent_tool_use_id:null`, `uuid`, `timestamp`, `"isReplay":true`.
- Bild: `{"type":"user","message":{"role":"user","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"..."}},{"type":"text","text":"..."}]}}`. `image.ndjson` (64x64 rotes PNG): Antwort "Red." Ein 1x1-PNG (`multi.ndjson`) wurde von der API abgelehnt ("an image ... could not be processed and was removed"), kein Absturz.

## Frage 5: --bg
Urteil: UNGEPRUEFT (kein Lauf, nur Help).
Help: `--bg` startet Session im Hintergrund und gibt sofort die id aus; `claude attach <id|name>` (oeffnet interaktiv im Terminal), `claude logs <id|name>` (druckt "recent" Ausgabe), `claude stop|kill`, `claude respawn`, `claude agents` (`--json` listet aktive Sitzungen), `--bg --resume <id>` setzt unter gleicher ID fort. Kein stream-json-Abgriff in der Help.
Grund fuer Verzicht: Lauflimit knapp (14/15), --bg startet einen Hintergrunddienst, der nur mit `claude stop` aufzuraeumen ist; Kombination mit -p/stream-json nicht belegt. Einschaetzung (nicht geprueft): fuer die Chat-Ansicht ist ein eigener stream-json-Prozess der klare Weg.
Zusatz aus system/init: Feld `messaging_socket_path` (/tmp/cc-socks/<pid>.sock), Zweck ungeprueft.

## Frage 6: Slash-Befehle
Urteil: GEHT lokal. `slash.ndjson`:
- `/context` als user-Text: sofort (0,7 s) assistant mit `model:"<synthetic>"`, Text Markdown "## Context Usage ... Tokens: 15.5k / 1m (2%) ... Tabelle", result mit num_turns 0, total_cost_usd 0. Kein API-Aufruf.
- `/compact` als user-Text: system/status `"status":"compacting"`, dann system/status `{"status":null,"compact_result":"failed","compact_error":"Not enough messages to compact."}` (leere Session, daher Fehler; bei langer Session ungeprueft), danach synthetic assistant + result.
- init.slash_commands (58) und init.terminal_slash_commands (4) listen die Befehle; terminal_slash_commands sind vermutlich nur im Terminal nutzbar (ungeprueft).

## Frage 7: Ereignistypen (je 1 Beispiel gekuerzt, voller Text in den Mitschnitten)
Fast alle Zeilen tragen `session_id`; die meisten `uuid`; assistant/user/stream_event tragen `parent_tool_use_id` (null oder tool_use_id des Subagents).

- system/init (partial_hooks.ndjson): `{"type":"system","subtype":"init","cwd":"...","session_id":"9be6...","tools":[27],"model":"claude-haiku-5-5","permissionMode":"bypassPermissions","slash_commands":[58],"skills":[21],"agents":[6],"plugins":[6],"claude_code_version":"2.1.346","output_style":"default","memory_paths":{...},"uuid":"..."}`
- system/status: `{"type":"system","subtype":"status","status":"requesting"|"compacting"|null,"session_id":"...","uuid":"..."}`
- system/thinking_tokens: `{"subtype":"thinking_tokens","estimated_tokens":50,"estimated_tokens_delta":50}` (Thinking-Text selbst leer, nur Signatur)
- system/hook_started + hook_response: `{"subtype":"hook_response","hook_name":"SessionStart:startup","hook_event":"SessionStart","output":"hi\n","stdout":"hi\n","stderr":"","exit_code":0,"outcome":"success"}`
- system/permission_denied: `{"subtype":"permission_denied","tool_name":"Bash","tool_use_id":"toolu_...","decision_reason_type":"safetyCheck"|"other","decision_reason":"...","message":"..."}`
- system/task_started, task_notification (status stopped), background_tasks_changed: bei Hintergrund-/Langlaeufern (interrupt*.ndjson), Felder task_id, tool_use_id, description, task_type "local_bash".
- assistant text: `{"type":"assistant","message":{"model":"claude-haiku-5-5","id":"msg_...","role":"assistant","content":[{"type":"text","text":"`echo hello` printed `hello`. Done."}],"usage":{"input_tokens":2,"cache_creation_input_tokens":3392,"cache_read_input_tokens":20865,"output_tokens":2}},"parent_tool_use_id":null,"session_id":"...","uuid":"..."}` (je Content-Block eine eigene assistant-Zeile mit gleicher message.id)
- assistant tool_use: `content:[{"type":"tool_use","id":"toolu_01Ji...","name":"Bash","input":{"command":"...","description":"..."},"caller":{"type":"direct"}}]`
- assistant thinking: `content:[{"type":"thinking","thinking":"","signature":"..."}]` (Text leer)
- user tool_result: `{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_...","type":"tool_result","content":"42","is_error":false}]},"parent_tool_use_id":null,"uuid":"...","tool_use_result":{"stdout":"42","stderr":"","interrupted":false},"tool_result_meta":[{"id":"toolu_...","permission_decision":{"decision":"accept","source":"user_temporary"}}]}`
- stream_event (nur mit --include-partial-messages): `event.type` in message_start, content_block_start (text/thinking/tool_use), content_block_delta (text_delta, input_json_delta, thinking_delta, signature_delta), content_block_stop, message_delta (stop_reason + usage), message_stop. Beispiel: `{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"ello`. Done."}},"session_id":"...","parent_tool_use_id":null,"uuid":"...","api_message_id":"msg_..."}`
- control_request/control_response: siehe Frage 1 und 2.
- rate_limit_event: `{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":0.09,...},"seven_day":{...}}}}` (fuer Statusanzeige nutzbar, Fehlerfall nicht getestet)
- result: `subtype:"success"`, `is_error`, `result` (Endtext), `stop_reason`, `num_turns`, `duration_ms`, `duration_api_ms`, `total_cost_usd`, `usage{input_tokens,cache_creation_input_tokens,cache_read_input_tokens,output_tokens,...}`, `modelUsage`, `permission_denials`, `session_id`, `uuid`, `terminal_reason`. Kein Fehler-Subtype beim Interrupt beobachtet.

Chat-UI-Felder: session_id (fast jede Zeile), uuid (eindeutig je Zeile, fuer Dedup), parent_tool_use_id (Subagent-Zuordnung; im Test immer null, Subagent nicht getestet). Kontextgroesse: kein eigenes Feld im Stream; Naeherung = usage der letzten assistant-Nachricht (input_tokens + cache_read_input_tokens + cache_creation_input_tokens), z. B. 2+20865+3392 = 24259; `result.usage` ist je Turn summiert. Exakt: `/context` als user-Text (Frage 6, Markdown "Tokens: 15.5k / 1m").

## Offen / ungeprueft
- Lesen der Session-jsonl (durch Hook gesperrt), --bg Lauf, --permission-prompts none als Lauf, "immer erlauben" via updatedPermissions, Write/Edit-Fragen, Subagent parent_tool_use_id, /compact bei langem Verlauf, Prozessende mit offenem Hintergrund-Task.
