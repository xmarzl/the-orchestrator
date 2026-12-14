# Bauplan Chat-Ansicht, Meilenstein 1

Stand 2026-12-14, Runde 2 (nach Plan-Review F1 bis F7 und P0b). Branch `worktree-chat-ansicht`, Start 6b9fd78. Version im Repo 0.18.1, Ziel 0.18.4.
Auftrag: `RUN/spec.json`, Kriterien K1 bis K10.
Grundlage:
- Spike-Bericht und -Protokoll (`docs/spike-chat-ansicht/`)
- Protokoll-Klärung P0b (`docs/chat-ansicht/protokoll-klaerung.md`)
- Spike-Code: `Sources/Kern/ChatProtokoll.swift`, `Sources/Kern/ChatAnsicht.swift`, `Sources/chatspike/main.swift`
- Spike-Skript `SPIKE/skripte/headless-test.sh`
- der gelesene App-Code

## Platzhalter

Der Plan enthält keine Rechnerpfade, das Repo ist öffentlich. Vor jedem Check setzt der Orchestrator diese Shell-Variablen (Werte in `RUN/state.md`):

| Variable | Bedeutung |
|---|---|
| `WT` | Worktree-Ordner des Branches |
| `RUN` | Run-Ordner dieses Laufs (spec.json, reports, diffs, skripte, mitschnitte) |
| `SPIKE` | Run-Ordner des Spikes (`SPIKE/mitschnitte`, `SPIKE/skripte`) |
| `TESTS` | einziger Ordner für Testläufe von claude |
| `CL` | Claude-Ordner im Home-Verzeichnis, `CL="$HOME/.claude"` |
| `VT` | Verlaufsordner zu TESTS: `VT="$CL/projects/$(printf %s "$TESTS" \| sed 's/[^A-Za-z0-9]/-/g')"` (Regel wie `Verlauf.ordnerName`) |

Weitere Regeln:
- Mitschnitte (`*.ndjson`, Logs, Session-Listen) liegen nur in `RUN/mitschnitte`, nie im Repo.
- Testhilfen liegen im Repo: Skripte in `docs/chat-ansicht/skripte/`, Hilfsdateien wie `mcp_test_server.py` und `hook_kontext.py` in `docs/chat-ansicht/testdaten/`. Sie sind von privaten Daten bereinigt und bleiben dort (Entscheidung des Orchestrators). Neue Skripte lesen alle Pfade aus den Platzhalter-Variablen und enthalten selbst keine Rechnerpfade.
- Schreibweise: Pfade in CL stehen als `CL/...`. Ein Orchestrator-Hook sperrt die ausgeschriebene Form für Worker, auch in Dokumenten.

## 0. Entscheidungen

Der Orchestrator hat E1 bis E3 wie vorgeschlagen bestätigt. E4 ist zusätzlich festgelegt. Alle vier gehören in den Bericht (P8).

| Nr | Frage | Entscheidung | Betrifft |
|---|---|---|---|
| E1 | Wie wird eine laufende Session von Terminal auf Chat umgeschaltet? Neue Sessions laufen als `claude --bg` und werden per `attach` gezeigt. `--bg` und `-p` schließen sich aus (P0b, Frage 4: „--bg and --print conflict“). Zwei Prozesse auf einer Session-ID darf es nicht geben. | Umschalten nur, wenn Claude nicht arbeitet. Terminal → Chat: attach-Terminal schließen, `claude stop <kurz>` (ohne `rm`), warten, bis die Session nicht mehr läuft, dann Chat-Prozess mit `--resume <id>`. Chat → Terminal: Chat-Prozess schließen, auf Prozessende warten, dann den vorhandenen Weg `hintergrund(fortsetzen: id)` (bg + attach). Ablauf und Prüfung siehe P6 und P7 (F5). | P6, P7 |
| E2 | Wo steht die Einstellung „Chat-Ansicht“? Das Einstellungsmenü (Cmd+,) schreibt nur die `settings.json` von Claude Code. | Eigene Gruppe „The Orchestrator“ ganz oben in der Seitenleiste, eine Zeile „Chat-Ansicht“ an/aus. Der Wert liegt in `UserDefaults` (Schlüssel `chatAnsicht`, Standard aus). | P4 |
| E3 | Was passiert mit Senden, während Claude arbeitet? | Warteschlange im Modell. Die Nachricht steht sofort als Blase „wartet“ in der Liste und geht nach dem nächsten `result` raus. | P2 |
| E4 | Umschalter bei Einstellung AUS | Er bleibt sichtbar, solange die Session im Chat läuft, damit der Weg zurück offen ist. Das weicht vom Wortlaut von K2 ab („nur bei AN“) und wird im Bericht genannt. | P4, P8 |

## 1. Architektur und Datenfluss

```
Kopfleiste (KopfLeiste, Ansichten.swift)
  [Terminal | Chat]  sichtbar bei Einstellung AN oder wenn die Session im Chat läuft (E4)
        │ s.aktion("ansicht:chat" | "ansicht:terminal")
        ▼
Fenster (Leitstand/main.swift)  ──►  ChatWechsel.swift (extension Fenster: zuChat, zuTerminal, chatTest)
  terminals[key]  Terminal-Weg, unverändert
  chats[key]      ChatModell je Session im Chat, View im chatHalter
  sitzung         genau eine je Fenster. Kopfwerte kommen im Chat aus chats[aktuell] (F2)
        │
        ▼
ChatModell (Kern/ChatModell.swift, ObservableObject, Main-Thread)
  eintraege   Baum: nutzer | claude(Markdown) | tool(BefehlEintrag, kinder) | hinweis | hook
  dialog      DialogZustand für die offene Berechtigungsfrage (Optik aus Dialog.swift)
  eingabe     eigene EingabeZustand-Instanz (Entwurf, Verlauf, Vorschläge, Bild)
  kopf        eigene Kopfwerte: kontext, fuenfStunden, sieben, modell, modus, name
  warteschlange (E3), arbeitet, beendet, ende-Callback (auch bei Absturz)
        │ ereignis-Callback (Hintergrund-Thread → DispatchQueue.main)
        ▼
ChatProtokoll (Kern/ChatProtokoll.swift)
  Process: claude -p --input-format stream-json --output-format stream-json --verbose
           --permission-prompt-tool stdio --include-hook-events [--resume <id>]
  stdin  ← user (Text + image/base64), control_response (allow | allow+updatedPermissions | deny),
           control_request interrupt
  stdout → system/init, assistant, user(tool_result), control_request can_use_tool,
           control_cancel_request, control_response, system/hook_*, system/task_*,
           rate_limit_event, result
  optional: Mitschnitt jeder Zeile (in/out) als ndjson im Format von SPIKE/mitschnitte
```

### Regeln

Prozesse und Standard:
- Ein Prozess je Session. Terminal-Weg und Chat-Weg schließen sich je Session aus (E1).
- Standard ist Terminal. Eine Session öffnet immer im Terminal, außer sie hat in diesem App-Lauf schon ein `chats[key]`.
- Bei Einstellung AUS entsteht kein `chats[key]`, weil der Umschalter fehlt. Jede neue Zeile in main.swift hängt an `chats[key] != nil` bzw. `chat != nil`. So bleibt das Terminal-Verhalten unverändert (Nicht-Ziel der Spec).

Eine Sitzung je Fenster (F2):
- Das Fenster hat genau eine `Sitzung` für die Kopfleiste. Mehrere Chats im selben Fenster dürfen sie nicht abwechselnd beschreiben.
- `ChatModell` hält seine Kopfwerte selbst (`kopf`) und kennt `Sitzung` nicht.
- Das Fenster überträgt sie in `tick()` nach `sitzung.laden()`, und nur für `chat = chats[aktuell]` (Methode `chat.kopf(in: sitzung)`, schreibt nur bei Änderung). Damit überschreibt es auch alte Werte aus `lage.json`, die `Sitzung.laden` beim Wechsel einliest.
- `sessionAbgleichen()` liest Terminal-Titel und `fenster-<f>.session`. Im Chat wird es übersprungen.

Verlauf, Subagenten, Tools, Markdown:
- Verlauf beim Resume: Claude gibt den alten Verlauf nicht erneut aus (Spike, Frage 3). Das Modell liest die Session-jsonl einmal über `MitschriftDatei`/`MitschriftLeser` (Pfad über `Verlauf.ordnerName(cwd)`). `log` und `befehle` haben eine gemeinsame, aufsteigende id. Nach id gemischt ergeben sie die Reihenfolge.
- Subagenten (K3): Zeilen mit `parent_tool_use_id = X` hängen als `kinder` am Tool-Eintrag mit `toolId == X` (Agent/Task). Die Karte ist zugeklappt. `system/task_*` liefert Typ und Zustand.
- Tool-Aufrufe (K3): zugeklappt in der Optik von `BefehlZeile` (Tabs.swift). Titel und Ergebnis kommen aus `Mitschrift.werkzeugTitel` und `Mitschrift.ergebnisText`.
  - `ergebnisText` verarbeitet String und Array schon. Das deckt das MCP-Ergebnis ab, das als Array kommt (P0b, Frage 2: `[{"type":"text","text":"Summe: 5"}]`). Der Selbsttest prüft das.
  - MCP-Tools heißen `mcp__<server>__<tool>`. Vorher kommt ein `ToolSearch`-Aufruf ohne Frage (P0b). Beide erscheinen als normale Tool-Zeilen.
- Markdown (K3): `MarkdownAnsicht` aus Tabs.swift.

Berechtigungskarte (K5):
- Aus `can_use_tool` entsteht ein `TerminalDialog`:
  - Titel „Claude möchte <display_name> ausführen“, bei MCP mit `mcp_server.name`
  - Zeilen: Beschreibung und Eingabe als Code
  - Optionen: 1 Ja, 2 Ja, immer, 3 Nein. „Ja, immer“ gibt es nur, wenn `permission_suggestions` da sind.
- Gezeigt wird er mit `DialogZustand` und `DialogKarte` aus Dialog.swift.
- Antworten: „1“ = allow mit `updatedInput`. „2“ = allow mit `updatedPermissions = permission_suggestions` unverändert (Ziel `localSettings`). „3“ und „Abbrechen“ = deny.
  - Das Format ist belegt (P0b, Frage 1).
  - `localSettings` wirkt nur, wenn die Quelle `local` geladen ist. Im App-Normalfall ohne `--setting-sources` ist sie das.
- Gleiche Fragen hintereinander (F7): `DialogZustand.waehlen` merkt sich die Signatur als `gesendet` und blendet einen Dialog mit gleicher Signatur danach aus. Eine zweite, gleiche Frage bliebe so unsichtbar. Deshalb ruft das Modell nach jeder Antwort und bei `control_cancel_request` `dialog.zeigen(nil)` auf. Das setzt `gesendet` zurück, Dialog.swift bleibt dafür unverändert. Der Selbsttest prüft zwei gleiche Fragen hintereinander.

Eingabe (K4):
- Unterbrechen: Esc oder Ctrl+C im Chat-Feld kommt über `EingabeZustand.taste` an (`"\u{1b}"`, `"\u{03}"`) und wird zu `control_request interrupt`. Dazu kommt ein Stopp-Knopf, solange Claude arbeitet. Shift+Tab und Ctrl+O/T/B/L tun im Chat in M1 nichts.
- Bild: `EingabeZustand.abschicken` ruft `senden` auf, bevor es die Bilder leert. Das Modell liest im Callback `eingabe.bildZustand.pfade` und macht aus jedem Pfad im Text einen image/base64-Block. Im Text steht dann wieder „[Bild n]“. Andere Formate als png/jpeg/gif/webp werden zu PNG. Über ca. 5 MB bleibt der Pfad im Text. Eingabe.swift bleibt dafür unverändert.

Kopfwerte (K6):
- Kontext: Summe aus input_tokens, cache_read_input_tokens und cache_creation_input_tokens der letzten **echten** assistant-usage (ohne `model: "<synthetic>"`), geteilt durch das Kontextfenster.
  - Das Fenster kommt aus `result.modelUsage[<modell>].contextWindow` (P0b, Frage 6, gegen `/context` geprüft). `result.usage` ist je Turn summiert und taugt nicht.
  - Bis zum ersten `result` zeigt der Balken „unbekannt“ (`prozent = -1`, wie heute ohne lage.json). Es gibt keine Schätzung.
- Limits: `rate_limit_event` (five_hour, seven_day utilization) füllt die Balken 5h und 7 Tage.
- Session-Name: der Titel der Session (AgentSession-Name bzw. `titel[key]`). Er steht oben in der Chat-Ansicht neben dem Modell aus `init`.

Kopfleisten-Dropdowns im Chat:
- Modell: `/model <wert>` als user-Text (belegt).
- Effort: `/effort <wert>` als user-Text, wird in P7 geprüft. Geht es nicht, bleibt das Dropdown ohne Wirkung.
- Modus: nur Anzeige aus `init.permissionMode`.
- Der Mod läuft im -p-Prozess und schreibt `<id>.modus` (P0b, 5b). Ob er `befehl.json` dort ausführt, ist ungeprüft (Test M1).

Nicht in M1: Rewind. Er ist belegt (`--resume-session-at`, steht nicht in `--help`, und `control_request rewind_conversation`), siehe P0b. Er kommt nur in den Bericht.

## 2. Neue Dateien

| Datei | Verantwortung | Besitz |
|---|---|---|
| `Sources/Kern/ChatModell.swift` | `ChatModell`: Eintragsbaum, Subagent-Zuordnung, Verlauf aus jsonl, Warteschlange (E3), `dialog` mit Reset nach jeder Antwort (F7), eigene `EingabeZustand`-Instanz mit Bildern, eigene Kopfwerte und `kopf(in:)` (F2), `ende`-Callback bei jedem Prozessende, Einspielen von Zeilen ohne Prozess (Tests) | P2 |
| `Sources/Kern/AppEinstellungen.swift` | `AppEinstellungen`: ObservableObject mit `shared`, UserDefaults `chatAnsicht`, Standard aus, Override per Umgebung `LEITSTAND_CHAT=1`. Dazu `AppEinstellungenListe` für das Menü und `AnsichtUmschalter` für die Kopfleiste (Sichtbarkeit nach E4) | P4 |
| `Sources/Leitstand/ChatWechsel.swift` | `extension Fenster`: `zuChat()`, `zuTerminal()`, `chatAnlegen(key:ordner:resume:)` (View in `chatHalter`, verdrahtet `eingabe.zurueck`, `panel`, `panelGesendet` und `ende`), `chatTest(...)` für Probeläufe | P6 |
| `Sources/bilder/ChatSelbsttest.swift` | `func chatSelbsttest(_ ziel: String)`: Selbsttest mit erfundenen Zeilen und die PNGs `chat-ansicht.png`, `chat-karte.png`, `kopf-umschalter.png` | P5 |
| `docs/chat-ansicht/bericht.md` | Abschlussbericht: K8 einzeln, Entscheidungen E1 bis E4, Testplan Fenster mit festen Schritten, Liste der Änderungen an bestehenden Dateien | P8 |
| `docs/chat-ansicht/skripte/chat-mitschnitt.sh`, `chat-replay.sh`, `aufraeumen.sh` | echte Läufe in TESTS, Offline-Wiedergabe, Prüfliste für das Aufräumen. Pfade nur über die Platzhalter-Variablen, Ausgaben nach `RUN/mitschnitte` | P7 |

Spike-Dateien, die weiterentwickelt werden:
- `Sources/Kern/ChatProtokoll.swift` (P1)
- `Sources/Kern/ChatAnsicht.swift` (P2 nur Umbau, P3 echte Ansicht `ChatSitzungAnsicht`). Der Typname `ChatAnsicht` ist in Tabs.swift vergeben.
- `Sources/chatspike/main.swift` (P1 bis P3). Bleibt ein Test-Werkzeug ohne Fenster.

`Package.swift` bleibt unverändert.

## 3. Kleine Änderungen an bestehenden Dateien

Eingabe.swift, Tabs.swift und Sources/Leitstand/main.swift ändern andere Sessions parallel. Daraus folgt:
- **Eingabe.swift und Tabs.swift bleiben ganz unverändert.**
- **Dialog.swift bleibt unverändert** bis auf eine Zeile (siehe Tabelle).
- Alle Stellen in main.swift gehören zu einem einzigen Paket (P6). Sie hängen an Funktionsnamen und sind höchstens 10 Zeilen lang.

| Datei | Stelle (Anker) | Zweck | Zeilen | Paket |
|---|---|---|---|---|
| Sources/Kern/Dialog.swift | `DialogKarte.body`, Text „Im Terminal“ | nur zeigen, wenn `z.imTerminal != nil`. Der Terminal-Weg setzt `imTerminal` immer, dort ändert sich nichts | 2 | P3 |
| Sources/Kern/Sitzung.swift | Properties | `@Published public var ansicht = "terminal"` | 1 | P4 |
| Sources/Kern/Ansichten.swift | `KopfLeiste.body`, nach dem Session-ID-Knopf | `AnsichtUmschalter(s)` | 1 | P4 |
| Sources/Kern/Einstellungen.swift | `EinstellungenAnsicht.seitenleiste` und `zeilen` | Gruppe „The Orchestrator“ vor „Gesetzt“, darin `AppEinstellungenListe()`. `Einstellungen.gruppen` bleibt unverändert (Selbsttest prüft 19) | ≤ 8 | P4 |
| Sources/bilder/main.swift | Ende des Skripts | `chatSelbsttest(ziel)` | 1 | P5 |
| Sources/Leitstand/main.swift | `class Fenster`, Properties | `chats`, `chatHalter`, `chatViews`, `var chat: ChatModell?`, `var aktiveEingabe: EingabeZustand { chat?.eingabe ?? eingabe }` | 5 | P6 |
| main.swift | `Fenster.init` | `chatHalter` einhängen (oben = Unterkante kopf, rechts = rechts.leading, unten = inhalt) und in `sessionViews` aufnehmen. Drag and Drop über `aktiveEingabe` | ≤ 8 | P6 |
| main.swift | `anordnen()` | bei `chat != nil`: Terminal, Reiter, eingabeView, fussDecke, dialogKarte aus, chatHalter an, return. Sonst chatHalter aus | ≤ 8 | P6 |
| main.swift | `fussPruefen()` | bei `chat != nil`: eingabeView und fussDecke aus, return | 3 | P6 |
| main.swift | `tick()` | `if chat == nil { sessionAbgleichen() }` (F2). Nach `sitzung.laden()`: `chat?.kopf(in: sitzung)` (F2). Befehlsliste und `panelAntworten` an `aktiveEingabe` | ≤ 5 | P6 |
| main.swift | `entwurfSichern()`, `zeigeSession(_:)` | Entwurf und Bilder über `aktiveEingabe`. Guard auch für `chats[k]`. `chatViews` nach `key` sichtbar schalten, `sitzung.ansicht` setzen | ≤ 6 | P6 |
| main.swift | `oeffnen(_:)` | `if chats[s.id] != nil { return zeigeSession(s.id) }`: Eine Chat-Session erscheint in der Übersicht als „beendet“, ein Klick darf keine zweite bg-Session starten | 1 | P6 |
| main.swift | `aktion(_:)` | `case "ansicht"`. Im Chat gehen `modell`/`effort` an `chat?.befehl(...)` | ≤ 5 | P6 |
| main.swift | `tastaturZurueck()` | `if let c = chat { c.eingabe.fokus(); return }` | 1 | P6 |
| main.swift | `windowWillClose(_:)` | alle Chats schließen | 1 | P6 |
| main.swift | `App.probe(_:)` | `LEITSTAND_START=chat` und `LEITSTAND_CHATTEST` an `chatTest` geben | ≤ 3 | P6 |
| README.md | Session-Fenster, Einstellungen, Prüfen ohne Fenster | Chat-Ansicht beschreiben | – | P8 |
| VERSION | Datei | 0.18.4 | 1 | P8 |

`processTerminated` bleibt unverändert: `zuChat()` nimmt das Terminal vor `terminate()` aus `terminals`.

## 4. Pakete und Zwischenberichte

Grundregeln:
- Alle Pakete laufen nacheinander im selben Worktree, weil `swift build` den Ordner `.build` teilt.
- Jede Datei gehört zu jedem Zeitpunkt genau einem Paket.
- Jedes Paket endet mit grünem `swift build`.
- Checks sind Bash-Befehle mit `echo $?`, 0 heißt bestanden. Vor jedem Check: Platzhalter setzen, `cd "$WT"`, `S="$SPIKE/mitschnitte"`, `M="$RUN/mitschnitte"`.

Ablauf mit festen Zwischenberichten (Z1 bis Z5). Den Zwischenbericht schreibt der Orchestrator als kurze Nachricht an den Nutzer. Er enthält Stand, Belege (Befehl → Exit-Code), Abweichungen und Fragen. Danach geht es ohne Wartepflicht weiter, außer der Bericht enthält eine Frage, die das nächste Paket blockiert.

```
Z1     Zwischenbericht nach dem Plan (dieser Stand, Entscheidungen E1–E4, offene Freigabe F5)
P1 → P2 → P3
Z2     Zwischenbericht nach P3: Protokoll, Modell, Ansicht offline belegt (Replay, Build)
P4 → P5 → P6
Z3     Zwischenbericht nach P6: Einstellung, Umschalter, Selbsttest, PNGs, Einbau ohne Claude-Lauf
P7
Z4     Zwischenbericht nach P7: echte Läufe, Ergebnisse Muss- und Klärungs-Tests, E1-Befund
P8 → P9 → Push (Orchestrator)
Z5     Meilenstein-Bericht: bericht.md, Version, Installation, Aufräumen, Push-Beleg
```

### P1 Protokoll erweitern (K3 bis K7)
- Besitz: `Sources/Kern/ChatProtokoll.swift`, `Sources/chatspike/main.swift`
- Wissen: Spike-Bericht, -Protokoll, protokoll-klaerung.md, ChatProtokoll.swift, chatspike/main.swift
- Inhalt:
  - Startargumente: `--permission-prompt-tool stdio --include-hook-events` dazu. In der App kein `--setting-sources`
  - `ChatEreignis` erweitern:
    - `parent: String?` an text, toolAufruf und toolErgebnis
    - `start` mit `befehle` (slash_commands), `modus`, `modell`
    - neu: `rateLimit(fuenfStunden:sieben:)`, `hook(name:event:ausgabe:exitCode:)`, `aufgabe(toolId:typ:status:)`
    - `kontext` nur aus Zeilen ohne `<synthetic>`
  - `ChatFrage`: `toolUseId`, `anzeigeName` (display_name), `server` (mcp_server.name), `vorschlaege` (permission_suggestions)
  - `antworten(_:entscheidung:)` mit `.ja`, `.jaImmer`, `.nein(text)`
  - `senden(_:bilder:)` mit content-Array
  - `deuten` wird public. Dazu `static func wiedergabe(_ pfad:)` für Mitschnitte
  - optional `mitschnitt: String?`
  - Prozess-Umgebung: `CLAUDECODE` und `LEITSTAND_PROBE` entfernen. `LEITSTAND_FENSTER` nach der Regel in Abschnitt 5
  - chatspike: `--replay`, `--answer allow|deny|always`, `--image`, `--interrupt-after`, `--mitschnitt`, `--session-id`, `--resume`, `--mcp-config`/`--strict-mcp-config` durchreichen
- Check:
  ```
  swift build > /tmp/chat-p1.log 2>&1 \
  && .build/debug/chatspike --replay "$S/p3-subagent.ndjson" | grep -q ' parent=toolu' \
  && .build/debug/chatspike --replay "$S/perm_yes_stdio.ndjson" | grep -q '^frage .*vorschlaege=1' \
  && .build/debug/chatspike --replay "$S/partial_hooks.ndjson" | grep -q '^hook SessionStart' \
  && .build/debug/chatspike --replay "$S/p3-rewind.ndjson" | grep -q '^ratelimit' \
  && .build/debug/chatspike --replay "$M/q2_mcp.ndjson" | grep -q '^tool_result .*Summe: 5'; echo $?
  ```

### P2 Modell (K3, K4, K5, K6)
- Besitz: `Sources/Kern/ChatModell.swift` (neu), `Sources/Kern/ChatAnsicht.swift` (Spike-Modell entfernen, `ChatSpikeAnsicht` umstellen), `Sources/chatspike/main.swift`
- Wissen: ChatProtokoll.swift, ChatAnsicht.swift, Mitschrift.swift (`MitschriftDatei`, `werkzeugTitel`, `ergebnisText`), Verlauf.swift. Nur lesen: Eingabe.swift, Sitzung.swift, Dialog.swift
- Inhalt:
  - alles aus Abschnitt 1
  - `init(ordner:resume:name:starten:)`. `starten: false` heißt ohne Prozess, mit `einspielen(_:)` für Tests
  - `kopf(in: Sitzung)` (F2), `befehl(_:)`, `schliessen(frist:)`
  - `ende: ((Int32, Bool) -> Void)?` mit Exit-Code und dem Merker „erwartet“ (true nach `schliessen`). Bei unerwartetem Ende: Hinweis „Claude beendet (<code>)“, Eingabe gesperrt, Knopf „Neu starten“ (Resume derselben ID) (F5)
  - nach jeder Antwort und bei `control_cancel_request`: `dialog.zeigen(nil)` (F7)
- Check:
  ```
  swift build > /tmp/chat-p2.log 2>&1 \
  && .build/debug/chatspike --replay-modell "$S/p3-subagent.ndjson" | grep -qE 'kinder=[1-9]' \
  && .build/debug/chatspike --replay-modell "$S/perm_yes_stdio.ndjson" | grep -q 'frage optionen=3' \
  && .build/debug/chatspike --replay-modell "$M/q1_session.ndjson" | grep -q 'frage optionen=3'; echo $?
  ```

### P3 Ansicht (K3, K4, K5)
- Besitz: `Sources/Kern/ChatAnsicht.swift`, `Sources/Kern/Dialog.swift` (eine Stelle), `Sources/chatspike/main.swift`
- Wissen: ChatModell.swift, Dialog.swift. Nur lesen: Tabs.swift (FolgeListe, MarkdownAnsicht, BefehlZeile, ArbeitetZeile, ChatZeile), Eingabe.swift (EingabeAnsicht), Ansichten.swift (Farbe)
- Inhalt: `public struct ChatSitzungAnsicht`:
  - Kopfzeile mit Name und Modell
  - `FolgeListe` mit Nutzer-Blase, Markdown, zugeklappten Tools, Subagent-Karte und leisen Hinweis- und Hook-Zeilen
  - `ArbeitetZeile`, solange Claude arbeitet
  - `DialogKarte(modell.dialog)`, darunter `EingabeAnsicht(modell.eingabe)` mit Stopp-Knopf, bei unerwartetem Ende „Neu starten“
  - `ChatSpikeAnsicht` entfällt. Kein GUI-Lauf
- Check: `swift build > /tmp/chat-p3.log 2>&1 && .build/debug/chatspike --replay-modell "$S/p3-subagent.ndjson" | grep -qE 'kinder=[1-9]'; echo $?`
- Danach Z2.

### P4 Einstellung und Umschalter (K2)
- Besitz: `Sources/Kern/AppEinstellungen.swift` (neu), `Sources/Kern/Einstellungen.swift`, `Sources/Kern/Sitzung.swift`, `Sources/Kern/Ansichten.swift` (je nur die Stellen aus Abschnitt 3)
- Wissen: Einstellungen.swift, Sitzung.swift, Ansichten.swift, E2, E4
- Inhalt: zwei Chips „Terminal“ und „Chat“ im Stil von `KopfLeiste.chip`, sichtbar bei `AppEinstellungen.shared.chatAnsicht || s.ansicht == "chat"`. Ein Klick ruft `s.aktion?("ansicht:chat")` bzw. `"ansicht:terminal"`
- Check: `swift build > /tmp/chat-p4.log 2>&1 && .build/debug/bilder /tmp/chat-p4-bilder > /tmp/chat-p4-bilder.log 2>&1; echo $?`

### P5 Selbsttest und Bilder (K3 bis K6)
- Besitz: `Sources/bilder/ChatSelbsttest.swift` (neu), `Sources/bilder/main.swift` (eine Zeile)
- Wissen: bilder/main.swift (Muster `pruefe`, `png`, Hilfen `nutzer`/`claude`/`werkzeug`/`ergebnis`), ChatModell.swift, ChatAnsicht.swift, AppEinstellungen.swift
- Inhalt: Abschnitt 6, Teil A
- Check:
  ```
  swift build > /tmp/chat-p5.log 2>&1 \
  && .build/debug/bilder /tmp/chat-p5-bilder > /tmp/chat-p5-bilder.log 2>&1 \
  && grep -q '^Selbsttest Chat .* grün' /tmp/chat-p5-bilder.log \
  && test -s /tmp/chat-p5-bilder/chat-ansicht.png && test -s /tmp/chat-p5-bilder/chat-karte.png \
  && test -s /tmp/chat-p5-bilder/kopf-umschalter.png; echo $?
  ```

### P6 Einbau ins Fenster (K2, K4, K6)
- Besitz: `Sources/Leitstand/main.swift` (nur die Stellen aus Abschnitt 3), `Sources/Leitstand/ChatWechsel.swift` (neu)
- Wissen: main.swift (Fenster und App.probe, projekte.beenden), Verlauf.swift (ClaudeAufruf, AgentSession.lesen), ChatModell.swift, ChatAnsicht.swift, E1, Abschnitt 5
- Vor dem Start den aktuellen Stand von main.swift auf `main` und den parallelen Branches ansehen. Die Anker müssen noch passen.
- `zuChat()` (F5), jeder Schritt erst nach dem vorigen:
  1. Guard: in Session, kein `chat`, `!sitzung.laeuft`. Sonst Beep
  2. `entwurfSichern()`. Terminal `t` aus `terminals` nehmen (so springt `processTerminated` nicht in die Übersicht), dann `t.terminate()`
  3. **Für jede Session, auch ohne bg**, auf das Ende des Terminal-Kindprozesses warten. Das Terminal startet `zsh -c "… exec claude …"`, der Kindprozess ist also `claude`:
     - bei `oeffnen` mit `--resume`, `fortsetzen` und `sichtbarStarten` die Session selbst
     - bei bg-Sessions der `attach`-Client
     - Prüfung im Main-Thread alle 0,2 s über `t.process.running` (SwiftTerm, öffentlich, PID in `t.process.shellPid`), höchstens 10 s
     - läuft er danach noch: abbrechen. `t` wieder in `terminals` eintragen und zeigen (der Prozess lebt noch), Beep, kein Chat-Start
  4. Nur bei bg-Session (`kind == "background"` in `projekte.sessions`), im Hintergrund-Thread:
     - `ClaudeAufruf.ausfuehren(["stop", kurz])`
     - danach `agents --json --all` abfragen, bis die ID nicht mehr als laufend gilt, höchstens 10 s
     - läuft sie noch: abbrechen, Terminal per `attach` neu anhängen (`starten(key:ordner:befehl: "attach …")`), Beep. Kein Chat-Start
  5. Erst danach, im Main-Thread: `chatAnlegen(..., resume: key)`, Entwurf in `chat.eingabe`, `sitzung.ansicht = "chat"`, `anordnen()`, `tastaturZurueck()`
  - So gibt es kein Zeitfenster, in dem zwei Prozesse auf derselben Session-ID laufen.
  - Probe-Hook `LEITSTAND_CHATTEST=wechsel` (in `chatTest`): öffnet eine Session wie `sichtbarStarten`, schaltet auf Chat und meldet „terminal-ende nach <ms> ms“ bzw. „abbruch“. Nur in einem vertrauten Ordner lauffähig, deshalb Teil des Klärungs-Tests „bg (E1)“.
- `zuTerminal()` (F5):
  1. Guard `!chat.arbeitet`, Entwurf sichern
  2. Läuft der Prozess noch, `chat.schliessen()`
  3. Im `ende`-Callback (bzw. sofort, wenn schon beendet): `chats[key] = nil`, View entfernen, `hintergrund(ordner:fortsetzen: key, titel:)`
- `ende` unerwartet (Absturz): Der Chat bleibt mit Hinweis stehen. `zuTerminal()` funktioniert auch dann, „Neu starten“ setzt im Chat fort.
- Check (kein Claude-Lauf, Terminal-Weg unverändert):
  ```
  swift build > /tmp/chat-p6.log 2>&1 \
  && .build/debug/bilder /tmp/chat-p6-bilder > /tmp/chat-p6-bilder.log 2>&1 \
  && LEITSTAND_PROBE=/tmp/chat-p6.png LEITSTAND_START=projekt LEITSTAND_PROBE_SEK=6 .build/debug/Leitstand "$TESTS" > /tmp/chat-p6-probe.log 2>&1 \
  && test -s /tmp/chat-p6.png; echo $?
  ```
- Danach Z3.

### P7 Mitschnitt-Tests mit echtem Claude (K2, K4 bis K7, Belege für K8)
- Besitz:
  - im Repo die neuen Dateien `docs/chat-ansicht/skripte/chat-mitschnitt.sh`, `chat-replay.sh`, `aufraeumen.sh`. Die vorhandenen P0b-Dateien in `docs/chat-ansicht/skripte/` und `docs/chat-ansicht/testdaten/` bleiben unverändert und werden nur benutzt
  - in RUN: `RUN/mitschnitte/` (neue Dateien `m1-*`, Zeilen in `sessions.txt` anhängen)
  - Inhalt von TESTS
- Wissen: `SPIKE/skripte/headless-test.sh`, `docs/chat-ansicht/skripte/klaere.py` und `q4_bg.sh`, `docs/chat-ansicht/testdaten/mcp_test_server.py` und `hook_kontext.py`, chatspike/main.swift, ChatWechsel.swift (Probe-Schalter), protokoll-klaerung.md
- Inhalt: Abschnitt 6, Teil B. Budget: höchstens 20 Claude-Läufe, Modell haiku, je Lauf höchstens 90 s, nur in TESTS
- Check: `bash docs/chat-ansicht/skripte/chat-mitschnitt.sh && [ -z "$(grep -rIlF "$HOME" docs/chat-ansicht)" ]; echo $?`. Exit 0 nur, wenn alle Muss-Tests bestehen und kein Rechnerpfad im Repo-Teil steht
- Danach Z4.

### P8 Bericht, README, Version (K8, K10 teilweise)
- Besitz: `docs/chat-ansicht/bericht.md` (neu), `README.md`, `VERSION`, `docs/bilder/chat-ansicht.png`, `docs/bilder/chat-karte.png`, `docs/bilder/kopf-umschalter.png` (aus /tmp von P5 kopiert)
- Wissen: Reports P1 bis P7, protokoll-klaerung.md, Logs in RUN/mitschnitte, README.md
- Inhalt bericht.md, feste Gliederung (F6):
  1. `## Ergebnis` mit Status K2 bis K7 und Beleg-Datei je Kriterium
  2. `## Entscheidungen` E1 bis E4, E4 als Abweichung vom Wortlaut von K2
  3. `## Fragen aus K8`, je eine Unterüberschrift: `### Testplan Fenster` (Verweis auf den Abschnitt unten), `### --bg und attach`, `### Mod session-pane`, `### MCP-Tool-Lauf`, `### Ja immer per updatedPermissions`, `### Gesprächs-Rewind`
  4. `## Testplan Fenster`. Feste Unterabschnitte, jeder mit nummerierten Schritten (`1. …`) und einer Zeile `Erwartet: …`:
     - `### Einstellung AN/AUS` (AUS: kein Umschalter, Terminal unverändert; AN: Umschalter; AUS bei laufendem Chat: Umschalter bleibt, E4)
     - `### bg-Session umschalten` (Terminal → Chat → Terminal, gleiche ID, Verlauf sichtbar)
     - `### Karte Ja, Nein, Ja immer` (zwei gleiche Fragen hintereinander, F7)
     - `### Unterbrechen` (Esc, Ctrl+C, Stopp-Knopf)
     - `### Bild` (Cmd+V, Ziehen)
     - `### Resume` (Session aus der Übersicht, Klick öffnet den laufenden Chat, keine zweite bg-Session)
     - `### Entwurf` (Wechsel in die Übersicht und zurück)
  5. `## Notizdatei und Hooks` (Ergebnis der Tests N1, M1, M2, H1)
  6. `## Änderungen an bestehenden Dateien` (Datei, Stelle, Zeilen)
  7. `## Offen für M2`
  - Texte nur aus Belegen. Keine Rechnerpfade und keine Session-IDs
- Check:
  ```
  B=docs/chat-ansicht/bericht.md; T=$(awk '/^## Testplan Fenster/{a=1;next} /^## /{a=0} a' "$B"); \
  test -f "$B" && [ "$(tr -d '[:space:]' < VERSION)" = "0.18.4" ] && grep -q 'Chat-Ansicht' README.md \
  && for h in 'Einstellung AN/AUS' 'bg-Session umschalten' 'Karte Ja, Nein, Ja immer' 'Unterbrechen' 'Bild' 'Resume' 'Entwurf'; do printf '%s\n' "$T" | grep -q "^### $h" || exit 1; done \
  && [ "$(printf '%s\n' "$T" | grep -cE '^[0-9]+\. ')" -ge 21 ] \
  && [ "$(printf '%s\n' "$T" | grep -c '^Erwartet:')" -ge 7 ] \
  && ! grep -q '/Users/' "$B" && swift build > /tmp/chat-p8.log 2>&1; echo $?
  ```
  (als Subshell `( … )` ausführen, damit `exit 1` nur den Check beendet)

### P9 Abschluss (K10), führt der Orchestrator selbst aus
Der Hook sperrt Worker für VERLAEUFE und `CL/notizen`. Deshalb läuft P9 nicht als Worker-Paket.

Schritte:
1. Prüfen, ob 0.18.4 auf anderen Branches oder als Tag belegt ist.
2. `zsh werkzeuge/einrichten.sh` ausführen.
3. Aufräumliste bauen (F4), eine ID je Zeile, ohne Doppelte:
   ```
   { cut -d' ' -f1 "$RUN/mitschnitte/sessions.txt"; cut -d' ' -f1 "$RUN/mitschnitte/aufraeumen.txt"; } \
     | grep -E '^[0-9a-f-]{36}$' | sort -u > /tmp/chat-aufraeumen-ids.txt
   ```
   - `sessions.txt` (Spalte 1): die P0b-Sessions und alle P7-Sessions
   - `aufraeumen.txt`: weitere Reste, darunter die Session der Anmeldeprüfung samt ihrer `.modus`-Datei in `CL/leitstand`. Zeilen, die keine ID sind, beschreiben Einzeldateien. Sie werden in Schritt 4 einzeln gelöscht
4. Aufräumen:
   - je ID: `CL/leitstand/<id>.*` (auch `.modus`, `.zeigt`, `.befehl.json`, `.frage.json`), `CL/notizen/<id>.*`, `<id>.jsonl` und `<id>/` in VT
   - die Einzeldateien aus `aufraeumen.txt`
   - danach den ganzen Ordner VT. Er gehört nur zu TESTS
   - Inhalt von TESTS
5. Keine Rechnerpfade im Repo. Mitschnitte bleiben in RUN.
6. Push über die GitHub-API, nur dieser Branch.

Check, je ID einzeln:
```
zsh werkzeuge/einrichten.sh > /tmp/chat-p9.log 2>&1 \
&& rest=0; while read -r id; do \
     for f in "$CL"/leitstand/"$id".* "$CL"/notizen/"$id".* "$VT/$id.jsonl" "$VT/$id"; do \
       [ -e "$f" ] && { echo "rest: $f"; rest=1; }; done; \
   done < /tmp/chat-aufraeumen-ids.txt; [ "$rest" -eq 0 ] \
&& bash docs/chat-ansicht/skripte/aufraeumen.sh --pruefen \
&& [ ! -e "$VT" ] && [ -z "$(ls -A "$TESTS")" ] \
&& [ -z "$(grep -rIlF "$HOME" docs Sources README.md)" ]; echo $?
```
- Die Schleife meldet jeden Rest mit Pfad. `aufraeumen.sh --pruefen` prüft dazu die Einzeldateien aus `aufraeumen.txt`.
- Der Pfad-grep sucht den Home-Pfad über `$HOME` und findet so jeden Rechnerpfad in docs, Sources und README.

### Reihenfolge und Abdeckung

Z1 → P1 → P2 → P3 → Z2 → P4 → P5 → P6 → Z3 → P7 → Z4 → P8 → P9 → Z5.
- P4 hängt nicht an P1 bis P3 und darf vorgezogen werden, aber nie gleichzeitig mit einem anderen bauenden Paket.
- chatspike/main.swift wandert von P1 über P2 zu P3.

| Kriterium | Pakete | Beleg |
|---|---|---|
| K1 build | alle | jeder Check |
| K2 Einstellung, Umschalter | P4, P5, P6, P7 | Code, kopf-umschalter.png, Probe-Log, E4 im Bericht |
| K3 Liste, Markdown, Tools, Subagent | P1, P2, P3, P5 | Replay p3-subagent und q2_mcp, Selbsttest, chat-ansicht.png |
| K4 Eingabe, Senden, Unterbrechen | P2, P3, P5, P6, P7 | Selbsttest, Mitschnitte stopp, bild, Probe (Entwurf) |
| K5 Karte Ja/Nein/Ja immer | P1, P2, P3, P5, P7 | chat-karte.png, Selbsttest (zwei gleiche Fragen), Mitschnitte ja, nein, immer, P0b q1_* |
| K6 Kontext, Name, Resume | P1, P2, P5, P7 | Selbsttest, Mitschnitt resume |
| K7 Notiz, Hooks | P7 | Abschnitt 5, Mitschnitte N1, M1, M2, H1, P0b q5_* |
| K8 Bericht | P8 | bericht.md |
| K9 Plan | P0 | diese Datei |
| K10 Version, README, Installation, Push, Aufräumen | P8, P9 | Checks P8, P9 |

## 5. Notizdatei-Brücke und Hooks in der Chat-Ansicht

Im Code geprüft, ergänzt um die Befunde aus P0b:

| Teil | Wer, wo | Verhalten im Chat | Status |
|---|---|---|---|
| Notiz lesen | App: `Sitzung.laden()` liest `CL/notizen/<sessionID>.md` in `tick` | hängt nur an `sitzung.sessionID`, läuft unverändert | im Code belegt |
| Panel-Antworten senden | App: `EingabeZustand.panel` → `sitzung.panelJSON()`, sichtbar in der Nachricht | Die Chat-Eingabe bekommt `panel` und `panelGesendet` in `chatAnlegen`, `tick` setzt `panelAntworten` an `aktiveEingabe` | im Code belegt, Verdrahtung in P6 |
| Notiz schreiben | Claude selbst, Anweisung in `CL/CLAUDE.md`, Pfad über `CLAUDE_CODE_SESSION_ID` | Braucht geladene Nutzer-Einstellungen (in der App kein `--setting-sources`), die Variable und Schreibrecht für `CL/notizen/`. Der Spike sah safetyCheck-Ablehnungen unter `~/.claude` | **ungeprüft**, Test N1 |
| Mod session-pane, Laden | Mod `register.tsx` | lädt im -p-Prozess, `session.start` läuft, `<id>.modus` wird geschrieben, `/pane` steht in `slash_commands` (P0b, 5b) | belegt |
| Mod: Takt (`befehl.json`, `befehle.json`) | Mod `tick` | `befehle.json` schreibt er nur mit Marke `.zeigt`. Ob `$.clock.every` in -p `befehl.json` ausführt, ist offen. Rückfall: Befehle aus `init.slash_commands`, Modell per `/model` | **ungeprüft**, Test M1 |
| Mod: `tool.check` | fängt bei `imLeitstand` (Umgebung `LEITSTAND_FENSTER` oder Marke `<id>.zeigt`) ein „ask“ ab und schreibt `<id>.frage.json`. Ausnahme `e.approver === 'host'` | Greift er in -p, kommt kein `can_use_tool`, sondern die Rückfrage-Karte der App | **ungeprüft**, Test M2 |
| Mod: `prompt.submit` | hängt Panel-Kontext unsichtbar an, außer `imLeitstand` gilt | Die App schreibt die Marke auch im Chat (`sitzung.markieren`). Deshalb darf die Marke im Chat **nicht** entfallen, sonst ginge Kontext doppelt | im Code belegt |
| Statusline | `bruecke/statusline.py` → `<id>.lage.json` | läuft in -p nicht. Kopfwerte kommen aus dem Modell (F2). Die Zeiten in der Fußleiste bleiben im Chat stehen | belegt (Ausfall) |
| Hooks | Nutzer- und Projekt-Hooks | Mit `--include-hook-events` kommen `hook_started` und `hook_response`, auch vor `init`. SessionStart und UserPromptSubmit sind belegt, ebenso dass `additionalContext` bei Claude ankommt (P0b, 5a). Die Liste zeigt sie als leise Zeile. PreToolUse und Stop sind offen, ebenso die Reihenfolge von PreToolUse und `can_use_tool` | teilweise belegt, Test H1 |

Entscheidungsregel nach M2. Für P6 gilt bis dahin: Chat-Prozess mit `LEITSTAND_FENSTER`, die Rückfrage-Karte bleibt im Chat sichtbar.
- **`can_use_tool` kommt trotz Marke:** So lassen.
- **`frage.json` kommt statt `can_use_tool`:** Die `RueckfrageKarte` der App beantwortet die Frage. K5 gilt dann über diese Karte, die stdio-Karte bleibt der Weg ohne Mod. Der Bericht nennt das als Abweichung.
- **N1 zeigt eine safetyCheck-Ablehnung:** Die Notizbrücke gilt im Chat als „nicht verfügbar“, die Liste zeigt den Hinweis. Kein Umbau in M1.

## 6. Selbsttest-Plan und Mitschnitt-Skripte

### A. Selbsttest in `bilder` (P5, ohne Claude, ohne Fenster)

Rahmen:
- Datei `Sources/bilder/ChatSelbsttest.swift`, Aufruf am Ende von `bilder/main.swift`.
- Alle Zeilen sind erfunden, ohne Pfade oder echte IDs.
- `setenv("LEITSTAND_PROBE", "1", 1)` am Anfang, damit der Prompt-Verlauf in eine temporäre Datei geht.
- Ausgabe: `Selbsttest Chat <n>/<n> grün`.

Prüfungen mit `ChatModell(starten: false)` und `einspielen`:
1. init: session_id, Modell, Modus, Slash-Liste → `eingabe.befehle`. `eingabe.setzen("/hel")` schlägt `/help` vor.
2. Markdown-Text → Eintrag `claude`. Zwei Textblöcke derselben message.id ergeben einen Eintrag.
3. tool_use + tool_result → Ergebnis. `is_error` → `fehler`. MCP-Ergebnis als Array `[{"type":"text","text":"Summe: 5"}]` → Text „Summe: 5“.
4. Subagent: tool_use `Agent` (id A), danach zwei Zeilen mit `parent_tool_use_id = A` → `kinder.count == 2`.
5. can_use_tool mit Vorschlägen → 3 Optionen, ohne Vorschläge → 2. Antwort „2“ schreibt `updatedPermissions` in den Mitschnitt-Puffer, „3“ schreibt deny. control_cancel_request → kein Dialog.
6. **Zwei gleiche can_use_tool-Fragen hintereinander** (gleiches Tool und gleiche Eingabe, andere request_id): Nach der Antwort auf die erste ist `dialog.dialog != nil` für die zweite (F7).
7. Kontext: usage 2 + 20865 + 3392 vor dem ersten result → Balken unbekannt (-1). result mit `contextWindow` 200 000 → 12 %. Eine `<synthetic>`-Zeile ändert nichts. `kopf(in:)` schreibt `balken[0]`.
8. rate_limit_event → `balken[1]`, `balken[2]`.
9. Zwei Modelle, eine `Sitzung`: `kopf(in:)` nur vom aktuellen Modell. Die Werte des anderen bleiben in dessen `kopf` (F2).
10. Warteschlange (E3): Senden während `arbeitet` → Blase „wartet“, geht nach result raus.
11. Interrupt → Hinweis „Unterbrochen“. `arbeitet == false` nach result.
12. Unerwartetes `ende` → Hinweis, `beendet`, `ende`-Callback mit „erwartet = false“.
13. Bild: `eingabe.bildEinsetzen(<temp-png>)` + Text → content-Array mit image/base64 und „[Bild 1]“.
13a. Prompt-Verlauf (K4):
   - Vorher die temporäre Verlaufsdatei löschen, erst dann `ChatModell` und damit `EingabeZustand` anlegen (er lädt den Verlauf in `init`).
   - `EingabeAnsicht(modell.eingabe)` offscreen in eine `NSHostingView` legen und `layoutSubtreeIfNeeded()`. Damit entsteht das `EingabeText`-Feld, und `eingabe.feld` ist gesetzt.
   - Zwei Texte senden („erster“, „zweiter“) per `eingabe.setzen(…)` und `eingabe.abschicken()`. Beide kommen im Modell als user-Nachricht an (über die Warteschlange, E3).
   - Das `EingabeText`-Feld in der View-Hierarchie suchen und Pfeil hoch auslösen: `feld.doCommand(by: #selector(NSResponder.moveUp(_:)))`. Danach `eingabe.text == "zweiter"`. Ein zweites Mal ergibt `"erster"`, zweimal `moveDown` führt zurück zum leeren Entwurf.
   - Hinweis: `eingabe.taste` ist dafür der falsche Weg. Es reicht nur rohe Tastenfolgen weiter (im Chat: Unterbrechen), Pfeil hoch läuft über `EingabeText.doCommand` → `verlaufZurueck` (intern). Der Test nutzt nur öffentliche API, Eingabe.swift bleibt unverändert.
14. Verlauf: erfundene jsonl in einer temporären Datei, Resume liest sie in der richtigen Reihenfolge.
15. `AppEinstellungen` mit eigener UserDefaults-Suite, Standard `false`.

Bilder (offscreen, 1100 × 800):
- `chat-ansicht.png`
- `chat-karte.png`
- `kopf-umschalter.png`

### B. Mitschnitt-Skripte (P7, echte Läufe, nur in TESTS)

Rahmen:
- `docs/chat-ansicht/skripte/chat-mitschnitt.sh` ruft `.build/debug/chatspike --headless … --mitschnitt "$RUN/mitschnitte/m1-<name>.ndjson"` auf und prüft per grep (Muster wie `headless-test.sh`).
- Jeder Lauf bekommt einen eigenen Unterordner in TESTS.
- Standard: `--model haiku --setting-sources project`. Prompts ohne Dateizugriff, weil TESTS unter `~/.claude` liegt (safetyCheck).
- Jede neue Session-ID hängt das Skript an `RUN/mitschnitte/sessions.txt` an.

Muss-Tests (bestimmen den Exit-Code):

| Name | Ablauf | Prüft |
|---|---|---|
| ja | Bash-Frage, `--answer allow` | Frage, tool_result 42, result ohne Fehler |
| nein | `--answer deny` | tool_result Fehler mit Ablehnungstext |
| immer | zwei gleiche Bash-Aufrufe im selben Prozess, `--answer always` | Mitschnitt enthält `updatedPermissions`, nur eine `frage` (Weg der App, Protokoll in P0b q1 belegt) |
| zweimal | zwei gleiche Bash-Aufrufe, `--answer allow` je Frage | zwei `frage`-Zeilen, beide beantwortet (Gegenstück zu F7 im echten Lauf) |
| stopp | `sleep 30` mit `--interrupt-after 5`, danach im selben Prozess „Say pong“ | `unterbrochen`, `pong` |
| bild | `--image` 64×64-PNG (per `python3 -I` erzeugt) | Antwort nennt die Farbe |
| mcp | `--mcp-config` mit `docs/chat-ansicht/testdaten/mcp_test_server.py`, dazu `--strict-mcp-config`. Kein MCP des Nutzers | `tool mcp__pruef__addiere`, Frage mit Server-Name, tool_result „Summe: 5“ |
| resume | `--resume <sid aus ja>` | gleiche session_id, Geheimwort bekannt, `chatspike --verlauf` zählt mehr als 0 Einträge |
| nacheinander | Prozess A (-p) beenden, sofort Prozess B mit `--resume` derselben ID | B startet ohne Fehler, gleiche ID. Das ist der -p-Teil von E1 |
| probe | `LEITSTAND_PROBE=… LEITSTAND_CHAT=1 LEITSTAND_START=chat LEITSTAND_TESTMODELL=1 LEITSTAND_CHATTEST="tippe:/hel\|\|\|vorschlag\|\|\|sende:Say pong\|\|\|warte:pong\|\|\|uebersicht\|\|\|wieder" .build/debug/Leitstand "$TESTS/probe"` | Chat startet ohne sichtbares Fenster, Vorschlag, Antwort, Entwurf bleibt, PNG geschrieben |

Klärungs-Tests (nur Log, ändern den Exit-Code nicht):

| Name | Ablauf | Klärt |
|---|---|---|
| hooks (H1) | `--include-hook-events` und `--settings` mit PreToolUse- und Stop-Hook (je `echo`) | Kommen PreToolUse und Stop im Stream? Reihenfolge von PreToolUse und `can_use_tool` |
| notiz (N1) | ohne `--setting-sources`, `--session-id <uuid>`, Prompt „Run: echo $CLAUDE_CODE_SESSION_ID“, dann ein normaler Turn | Ist die Variable gesetzt? Entsteht `CL/notizen/<uuid>.md`, oder kommt `permission_denied` bzw. eine Frage? |
| mod (M1, M2) | wie notiz, vorher Marke `CL/leitstand/<uuid>.zeigt` und `<uuid>.befehl.json` mit `/model haiku`, Umgebung `LEITSTAND_FENSTER` gesetzt | Führt der Mod befehl.json aus? Kommt bei einer Bash-Frage `can_use_tool` oder `<uuid>.frage.json`? |
| effort | user-Text `/effort low` | Geht /effort in -p? |
| gleichzeitig | Prozess A (-p) läuft noch, Prozess B mit `--resume` derselben ID | Was passiert bei zwei Prozessen auf einer ID? Begründet die Wartepflicht in E1 |
| bg (E1) | nur wenn der Nutzer einen vertrauten Testordner freigibt: `claude --bg` in TESTS/bg, `claude stop`, dann -p `--resume` und zurück `--bg --resume` | Gesamtweg von E1. Ohne Freigabe bleibt E1 für bg „ungeprüft“ (P0b: TESTS ist nicht vertraut, die Trust-Einstellung wird nicht geändert) |

Weitere Skripte:
- `docs/chat-ansicht/skripte/chat-replay.sh` spielt alle Mitschnitte aus `SPIKE/mitschnitte` und `RUN/mitschnitte` mit `--replay` bzw. `--replay-modell` ab, ohne Claude. Pflicht nach jedem Claude-Code-Update (R1).
- `docs/chat-ansicht/skripte/aufraeumen.sh` hat zwei Modi: `--pruefen` (nur Liste und Exit-Code) und `--loeschen` (nur der Orchestrator in P9). Grundlage sind `RUN/mitschnitte/sessions.txt` (Spalte 1, ohne Doppelte) und `RUN/mitschnitte/aufraeumen.txt`.

## 7. Risiken

| Nr | Risiko | Gegenmittel |
|---|---|---|
| R1 | Das Protokoll ist undokumentiert (`--permission-prompt-tool stdio`, `--resume-session-at`, Felder) und kann sich mit Versionen ändern | chat-replay.sh und Muss-Tests je Version, Terminal bleibt Standard |
| R2 | Parallele Änderungen an main.swift, Eingabe.swift, Tabs.swift | Eingabe.swift und Tabs.swift bleiben unverändert. main.swift nur in P6, mit kurzen Stellen an Funktionsankern, Logik in ChatWechsel.swift |
| R3 | E1 für bg-Sessions ungeprüft (TESTS nicht vertraut), zwei Prozesse auf einer ID möglich | Umschalten nur ohne Turn, auf stop warten (höchstens 10 s, sonst Abbruch), Test „gleichzeitig“, Freigabe des Nutzers für den bg-Test erfragen (Z1) |
| R4 | Chat-Sessions stehen nicht in `claude agents`: In der Übersicht erscheinen sie als „beendet“, ohne Zustand, und überleben keinen Neustart der App | `oeffnen`-Guard, README, Zustand in der Übersicht kommt in M2 |
| R5 | Der Mod greift per `tool.check` ein (M2) | Entscheidungsregel in Abschnitt 5 |
| R6 | Im ersten Turn ist das Kontextfenster unbekannt | Balken „unbekannt“ statt Schätzung |
| R7 | Die Notizdatei ist im Chat evtl. nicht schreibbar | Test N1, ehrlich als „nicht verfügbar“ markieren |
| R8 | Zwei `EingabeZustand`-Instanzen teilen `verlauf.json`, Einträge können verloren gehen | hingenommen und im Bericht genannt. Behebung nur nach Abstimmung (eine Zeile in Eingabe.swift) |
| R9 | TESTS liegt unter `~/.claude` (safetyCheck), der Hook sperrt Worker für VERLAEUFE und `CL/notizen` | Prompts ohne Dateizugriff, chatspike liest die jsonl selbst, P9 macht der Orchestrator |
| R10 | Kein GUI-Lauf erlaubt | Probe ohne Fenster, offscreen-PNGs, Testplan Fenster mit festen Schritten (P8) |
| R11 | AskUserQuestion und ExitPlanMode kommen als einfache Frage, „Ja“ liefert keine Auswahl | bekannte Lücke, M2 (Karte aus Rueckfrage.swift) |
| R12 | Große Bilder lehnt die API ab | Grenze ca. 5 MB, darüber nur der Pfad |
| R13 | Version 0.18.4 könnte belegt sein | P9 prüft vorher |
| R14 | Doppelter Begriff „Chat“ (Reiter und Chat-Ansicht) | „Terminal \| Chat“ in der Kopfleiste, README trennt beides |
| R15 | Private Daten im Repo (Pfade, Session-IDs, Hook-Kontext aus Mitschnitten) | Mitschnitte nur in RUN, Platzhalter im Plan, grep-Check in P9 und P8 |
| R16 | `destination: localSettings` schreibt `<cwd>/.claude/settings.local.json` im Projekt des Nutzers | gleiche Wirkung wie „Ja, immer“ im TUI. Im README nennen |
