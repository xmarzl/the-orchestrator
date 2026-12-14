# Chat-Ansicht ohne Terminal: Bericht Meilenstein 1

Branch `worktree-chat-ansicht`, Version 0.18.6. Plan: `plan.md`. Protokoll-Belege: `protokoll-klaerung.md`.

## Ergebnis

| Kriterium | Status | Beleg |
|---|---|---|
| K2 Einstellung, Umschalter, Standard Terminal | gebaut, Fenster ungeprüft | Selbsttest Chat 14/14 (Standard AUS, `LEITSTAND_CHAT=1`), Bild `kopf-umschalter.png`, Probe-Bild mit Umschalter in der Kopfleiste |
| K3 Chat-Liste, Markdown, Tool-Aufrufe, Subagenten | belegt | Selbsttest (Subagent 1 Kind, MCP-Array, Hook-Filter), echter Lauf im Probe-Fenster mit Haiku |
| K4 Eingabefeld, Senden, Unterbrechen | Senden und Unterbrechen belegt, Bild im Chat ungeprüft | Probe: Nachricht gesendet, Antwort kam. Unterbrechen: `interrupt` im Mitschnitt, Anzeige „Unterbrochen“, Feld wieder frei |
| K5 Berechtigungskarte | belegt | Probe: Karte mit Ja, Ja immer, Nein. Ja legte die Datei an. Ja immer: 1 Frage statt 2, Regel in `.claude/settings.local.json` |
| K6 Kontext-Balken, Name, Resume | belegt | Selbsttest: 5 % aus (1000+8000+1000)/200000. Resume: alter Verlauf im Fenster, Claude kennt das Gespräch, gleiche Session-ID |
| K7 Notizdatei und Hooks | Hooks belegt, Panel-Brücke teilweise | Hook im Chat-Prozess liefert `additionalContext` mit dem Notizpfad der richtigen Session-ID. Ob Claude die Datei im Chat schreibt und das Panel sie zeigt: ungeprüft |
| K8 Fragen einzeln | siehe unten | – |

Nicht belegt: alles, was das echte Fenster mit Maus und Tastatur braucht (Testplan unten), Bild im Chat per Cmd+V, Umschalten einer Hintergrund-Session.

## Entscheidungen

- E1 Umschalten einer laufenden Session: nur wenn Claude nicht arbeitet. Terminal schließen, warten bis der Prozess weg ist, bei Hintergrund-Sessions `claude stop`, warten bis sie nicht mehr läuft, dann Chat mit `--resume`. Zurück: Chat schließen, Session im Hintergrund fortsetzen, anhängen.
  - Einschränkung: Das ist ein Bruch. Die Hintergrund-Session endet, der Chat ist ein neuer Prozess auf derselben Session-ID. Ungeprüft (Testordner nicht vertraut), Testpunkt unten.
- E2 Einstellung: eigene Gruppe „The Orchestrator“ ganz oben im Einstellungsmenü, Wert in `UserDefaults` (`chatAnsicht`, Standard aus).
- E3 Senden während Claude arbeitet: Warteschlange, die Nachricht steht sofort als Blase „wartet“ in der Liste.
- E4 Abweichung von K2: Der Umschalter bleibt auch bei Einstellung AUS sichtbar, solange die Session im Chat läuft. Sonst gäbe es keinen Weg zurück.
- Ja immer sendet jede Regel mit Ziel `localSettings` (bleibt erhalten) und zusätzlich mit Ziel `session` (gilt sicher sofort im Prozess, belegt in P0b).
  - Der Probelauf mit `localSettings` und `session` zusammen: 1 Frage statt 2, Datei geschrieben.
  - `localSettings` allein ist in der App ungeprüft.
- Hooks ohne Ausgabe erscheinen nicht in der Liste, Hooks mit Ausgabe als eine Zeile, aufklappbar.

## Fragen aus K8

### Testplan Fenster
Marcell testet selbst. Die Schritte stehen im Abschnitt „Testplan Fenster“ unten.

### --bg und attach
- `claude --bg` und `-p` schließen sich aus (`--bg and --print conflict`). `attach` gibt es nur interaktiv.
- Eine Hintergrund-Session lässt sich deshalb nicht direkt in der Chat-Ansicht zeigen.
- Weg: stop, dann `-p --resume`. Rückweg: `--bg --resume`, dann attach. Der Code steht in `ChatWechsel.swift` (`zuChat`, `zuTerminal`).
- Ungeprüft: der Weg in der laufenden App. Die Probe-Läufe starten den Chat direkt, ohne Terminal davor.

### Mod session-pane
- Der Mod lädt im `-p`-Modus und schreibt `<id>.modus` (P0b, Frage 5).
- Das Kopfleisten-Dropdown Modus ist im Chat nur Anzeige (aus `init.permissionMode`).
- Ob der Mod `befehl.json` im Chat ausführt: ungeprüft. `/model` und `/effort` gehen im Chat als Text an Claude.
- `/model` ist belegt (Spike). `/effort` ist ungeprüft.

### MCP-Tool-Lauf
- Belegt (P0b, Frage 2): Das Tool erscheint als `mcp__pruef__addiere`, löst `can_use_tool` aus, das Ergebnis kommt als Array. Davor läuft ein `ToolSearch`-Aufruf ohne Frage.
- Im Selbsttest: MCP-Array wird als Text gelesen („Summe: 5“).
- Ein echter MCP-Lauf in der App-Oberfläche: ungeprüft.

### Ja immer per updatedPermissions
- Belegt in der App-Oberfläche (Probe): `permission_suggestions` aus der Frage kommen unverändert zurück, dazu eine Kopie mit Ziel `session`.
- Ergebnis: zweiter gleicher Aufruf fragt nicht mehr. `.claude/settings.local.json` enthält `Bash(touch …)`.
- Pfade unter `~/.claude` (Sicherheitsprüfung `safetyCheck`) fragen immer neu. Dort bietet Claude nur `addDirectories` an.

### Gesprächs-Rewind
- Belegt (P0b, Frage 3): `--resume-session-at <assistant-uuid>`, außerdem `control_request rewind_conversation` auf die letzte user-Nachricht.
- Datei-Rewind braucht `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=1`.
- Nicht in Meilenstein 1 gebaut. Kein Knopf in der App.

## Testplan Fenster

Vorbereitung: App neu starten. `zsh werkzeuge/einrichten.sh` installiert sie nach `~/Applications`.

### Einstellung AN/AUS
1. Marcell öffnet eine Session im Terminal.
2. Marcell prüft die Kopfleiste: kein Umschalter „Terminal | Chat“.
3. Marcell drückt Cmd+,.
4. Marcell öffnet die Gruppe „The Orchestrator“ ganz oben.
5. Marcell schaltet „Chat-Ansicht“ an.
6. Marcell schließt das Menü.
Erwartet: Die Kopfleiste zeigt „Terminal | Chat“, „Terminal“ ist aktiv, das Terminal sieht aus wie vorher.
7. Marcell schaltet „Chat-Ansicht“ wieder aus.
Erwartet: Der Umschalter ist weg. Im Terminal ändert sich nichts.

### bg-Session umschalten
1. Marcell schaltet „Chat-Ansicht“ an.
2. Marcell öffnet eine Hintergrund-Session, in der Claude gerade nichts tut.
3. Marcell klickt in der Kopfleiste auf „Chat“.
4. Marcell wartet bis zu 12 Sekunden.
Erwartet: Das Terminal verschwindet, die Chat-Liste zeigt den bisherigen Verlauf, Namen und Modell in der Kopfleiste. Bei Fehler piept es und das Terminal ist wieder da.
5. Marcell schreibt „Antworte nur mit OK.“ und sendet.
Erwartet: Antwort „OK.“, die Session-ID in der Kopfleiste ist dieselbe wie vorher.
6. Marcell klickt auf „Terminal“.
Erwartet: Das Terminal hängt wieder an der Session, die Nachricht „OK.“ steht im Verlauf. Der Chat-Weg ist eine Einschränkung (Hintergrund-Session endet kurz).

### Karte Ja, Nein, Ja immer
1. Marcell wechselt in den Chat einer Session mit Modus „Nachfragen“.
2. Marcell schreibt „Lege mit Bash die Datei /tmp/chat-test.txt mit dem Inhalt hi an.“
Erwartet: Eine Karte „Claude möchte Bash ausführen“ mit Ja, Ja immer, Nein, Abbrechen.
3. Marcell klickt „Nein“.
Erwartet: Die Datei entsteht nicht, Claude meldet die Ablehnung.
4. Marcell schreibt dieselbe Aufgabe noch einmal und klickt „Ja immer“.
Erwartet: Die Datei entsteht. Im Ordner der Session liegt `.claude/settings.local.json` mit der Regel.
5. Marcell schreibt zweimal hintereinander „Führe in zwei Bash-Aufrufen touch /tmp/chat-test.txt aus.“
Erwartet: Keine Karte mehr, zwei Aufrufe laufen durch. Eine zweite gleiche Frage ohne „Ja immer“ erscheint wieder (nicht unsichtbar).

### Unterbrechen
1. Marcell schreibt „Schreibe eine sehr lange Geschichte über eine Katze, mindestens 1500 Wörter.“
2. Marcell klickt nach 3 Sekunden auf den roten Stopp-Knopf.
Erwartet: „Unterbrochen“ in der Liste, das Eingabefeld ist wieder frei.
3. Marcell wiederholt Schritt 1 und drückt Esc im Eingabefeld.
Erwartet: Gleiches Ergebnis.
4. Marcell wiederholt Schritt 1 und drückt Ctrl+C im Eingabefeld.
Erwartet: Gleiches Ergebnis, kein Text im Feld.

### Bild
1. Marcell kopiert ein Bild in die Zwischenablage (Screenshot).
2. Marcell drückt Cmd+V im Chat-Eingabefeld.
Erwartet: Im Feld steht „[Bild 1]“.
3. Marcell schreibt „Beschreibe das Bild in einem Satz.“ und sendet.
Erwartet: Claude beschreibt das Bild.
4. Marcell zieht eine Bilddatei aus dem Finder ins Fenster.
Erwartet: Im Feld steht „[Bild 1]“ oder die nächste Nummer.

### Resume
1. Marcell öffnet die Übersicht und wählt eine beendete Session.
2. Marcell klickt auf „Chat“ in der Kopfleiste, sobald sie offen ist.
Erwartet: Der alte Verlauf steht in der Liste.
3. Marcell schreibt „Was war meine erste Nachricht?“
Erwartet: Claude kennt das Gespräch.
4. Marcell geht per Pfeil links zur Übersicht und klickt dieselbe Session erneut.
Erwartet: Der laufende Chat öffnet sich, es startet keine zweite Hintergrund-Session.

### Entwurf
1. Marcell tippt im Chat-Eingabefeld „Entwurf Test“ und sendet nicht.
2. Marcell geht per Pfeil links zur Übersicht.
3. Marcell öffnet dieselbe Session wieder.
Erwartet: „Entwurf Test“ steht im Chat-Eingabefeld.
4. Marcell drückt Pfeil hoch bei leerem Feld.
Erwartet: Die letzte gesendete Nachricht erscheint.

## Notizdatei und Hooks

- N1: Der Hook `UserPromptSubmit` läuft im Chat-Prozess und liefert `additionalContext`. Er nennt die Notizdatei der richtigen Session-ID (belegt per Mitschnitt, Resume-Lauf).
- H1: `SessionStart` und `UserPromptSubmit` erscheinen als Zeilen. Der Text ist die Ausgabe des Hooks.
- Panel rechts: Die Chat-Ansicht übergibt `panelJSON()` und `alleGesendet()` wie das Terminal. Der Lauf mit einer echten Notizdatei im Chat: ungeprüft.
- M1: Der Mod session-pane lädt im `-p`-Prozess. Ausführung von `befehl.json` (Modell, Effort per Mod): ungeprüft.

## Änderungen an bestehenden Dateien

| Datei | Stelle | Zeilen |
|---|---|---|
| `Sources/Leitstand/main.swift` | `Fenster` Properties `chats`, `chatViews`, `chatHalter` | 4 |
| | `Fenster.init`: `inhalt.annehmen`/`ablegen` über `chat`/`aktiveEingabe`, `chatEinhaengen(...)` | 3 |
| | `anordnen()`: `if chatAnordnen() { return }` | 1 |
| | `tick()`: `sessionAbgleichen` nur ohne Chat, `chat?.kopf(in:)`, Befehle und Panel-Antworten über `aktiveEingabe` | 4 |
| | `entwurfSichern()`: auch für Chats, über `aktiveEingabe` | 3 |
| | `zeigeSession(_:)`: `chatZeigen(key)` | 1 |
| | `oeffnen(_:)`: Chat-Session nur zeigen | 1 |
| | `aktion(_:)`: `chatAktion` | 1 |
| | `tastaturZurueck()`: Chat-Fokus | 1 |
| | `windowWillClose(_:)`: `chatsSchliessen()` | 1 |
| | `App.probe(_:)`: `LEITSTAND_START=chat` | 1 |
| `Sources/Kern/Dialog.swift` | `DialogKarte.body`: Knopf „Im Terminal“ nur bei `imTerminal != nil` | 12 (neu eingerückt) |
| `Sources/Kern/Sitzung.swift` | `@Published var ansicht` | 1 |
| `Sources/Kern/Ansichten.swift` | `KopfLeiste`: `AnsichtUmschalter(s)` | 1 |
| `Sources/Kern/Einstellungen.swift` | Seitenleiste und Zeilen: Gruppe „The Orchestrator“ | 10 |
| `Sources/bilder/main.swift` | `dz.imTerminal = {}` und `chatSelbsttest(ziel)` | 2 |
| `README.md`, `VERSION` | Chat-Ansicht, 0.18.6 | – |

`Eingabe.swift` und `Tabs.swift` sind unverändert. Neue Dateien: `ChatModell.swift`, `AppEinstellungen.swift`, `Sources/Leitstand/ChatWechsel.swift`, `Sources/bilder/ChatSelbsttest.swift`. Aus dem Spike weiterentwickelt: `ChatProtokoll.swift`, `ChatAnsicht.swift`, `chatspike/main.swift`.

## Offen für M2

- Hintergrund-Umschalten im echten Fenster prüfen und bei Bedarf robuster machen.
- Neue Session direkt im Chat starten (ohne Terminal).
- Slash-Befehle von Claude mit Menü (`/resume`, `/config`) nativ nachbauen.
- Rewind als Knopf.
- Mod-Dropdowns (Effort) im Chat belegen.
- Bild im Chat per Cmd+V im Fenster prüfen.
- Eine Chat-Session in der Übersicht als aktiv führen.
