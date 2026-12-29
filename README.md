<p align="center"><img src="docs/bilder/logo.png" width="140" alt="Logo: schwarze Wolke mit Pfeilen in alle Richtungen"></p>

# The Orchestrator

Eigenes macOS-Terminal für [Claude Code](https://claude.com/claude-code), gebaut für Menschen, die viele Sessions parallel führen.
Projekte als Karten, Sessions mit Status, echtes Claude Code im Terminal, daneben ein Panel mit allem, was Claude entschieden hat und was noch offen ist.

![Session-Fenster: Kopfleiste, Reiter, Chat, Eingabefeld, Panel mit 6 Blöcken](docs/bilder/fenster-tabs.png)

## Installation

Repo klonen, dann im Repo-Ordner eine der beiden Varianten:

- **Selbst bauen** (braucht die Command Line Tools): `zsh werkzeuge/einrichten.sh`
- **Fertige App** aus den [Releases](../../releases), ohne Bauen: Zip entpacken, dann `zsh werkzeuge/einrichten.sh --app ~/Downloads/"The Orchestrator.app"`

Das Skript fragt nichts und lässt sich beliebig oft ausführen:

- App nach `~/Applications`
- Mod `session-pane` als Kopie nach `~/.claude/the-orchestrator`, installiert über einen lokalen Marketplace (`session-pane@the-orchestrator`)
- Statusline-Brücke in `~/.claude/settings.json`. Eine vorhandene Statusline läuft weiter: `statusline.py` ruft sie auf und zeigt ihre Ausgabe.
- Sicherung von `settings.json` in `~/.claude/backups`, sobald sich etwas ändert
- `zsh werkzeuge/einrichten.sh --deinstallieren` nimmt alles zurück und stellt die frühere Statusline wieder her

Danach fehlt nur die Anweisung für die Notizdatei: [bruecke/notizdatei-anleitung.md](bruecke/notizdatei-anleitung.md).

**Erster Start der fertigen App:** Sie ist nur ad hoc signiert, nicht von Apple notarisiert. macOS blockiert deshalb den ersten Start.

- macOS 13 und 14: Rechtsklick auf die App, „Öffnen“, bestätigen.
- Ab macOS 15: App einmal starten, dann Systemeinstellungen > Datenschutz & Sicherheit > „Dennoch öffnen“.
- Die fertige App läuft nur auf Apple Silicon. Auf Intel-Macs selbst bauen.

## Funktionen

**Aussehen**
- Die App folgt dem hellen oder dunklen Modus von macOS und wechselt sofort mit, auch bei „Automatisch“ am Abend.
  - Hell: warmes Weiß, weiße Karten, Akzent Petrol.
  - Dunkel: Schiefer-Navy, Karten eine Stufe heller, Akzent Türkis.
  - Terminal, Panel, Menüs und Eingabefeld wechseln mit.
- Einstellung „Aussehen“ (Standard automatisch): hell oder dunkel fest wählen, egal was in macOS eingestellt ist. Der Wechsel wirkt sofort.
- Claude Code im Terminal: Theme „auto“ wählen (`/theme`). Es erkennt den hellen oder dunklen Grund des Terminals.

![Session-Fenster im dunklen Modus](docs/bilder/fenster-dunkel.png)
![Projekt-Übersicht im dunklen Modus](docs/bilder/karten-dunkel.png)

**Projekte und Sessions**
- Start in der Projekt-Übersicht: ein Projekt je Ordner, als Karte.
- Die Kopfleiste ist überall gleich: links Logo oder Pfeil zurück, dann Plus und die Reiter, rechts die Suchleiste und die Glühbirne.
- Oben heißen die Reiter „Projekte“ und „Aktiv“. Gleich daneben steht die Suche. Rechts oben stehen Zahnrad (Einstellungen), Glühbirne und der Bereich offener Sessions. Unten mittig im Fenster stehen Version, GitHub-Link und „Open Source by Marcell Dirbach“. Gibt es eine neuere `VERSION` auf GitHub, erscheint dort ein rosa Knopf „Neue Version“. Ein Klick fragt, ob sie installiert werden soll. Die App fragt dafür beim Start und alle 6 Stunden `raw.githubusercontent.com` ab und sendet sonst nichts.
- Plus oben fügt einen Ordner hinzu. Plus im Projekt startet eine neue Session oder legt eine Gruppe an.
- Neuer Ordner: Die App fragt „Diesem Ordner vertrauen?“, gleich nach dem Hinzufügen und vor jedem Start einer Session ohne Vertrauen.
  - „Ja, vertrauen“: Claude Code trägt den Ordner selbst als vertraut ein, danach startet die Session.
  - „Nein“ oder Esc: nichts startet. Eine offene Chat-Session bleibt im Chat.
  - Unterordner eines vertrauten Ordners erben das Vertrauen. Ein eigenes Git-Repo erbt es nicht, wie in Claude Code.
- Der Pfad erscheint unter dem Mauszeiger.
- Karten per Drag and Drop anordnen.
- Reiter „Aktiv“ oben: nur die Sessions, die warten oder arbeiten, aus allen Projekten. Als Baum wie die Liste unter der Glühbirne: Projekt in der Reihenfolge der Karten, darunter lose Sessions und Ordner eingerückt, im Ordner die Sessions weiter eingerückt. Die Session zeigt nur ihren Namen.
- Im Baum unter „Aktiv“ klappen Projekt und Ordner per Klick auf und zu. Die Zahlen wartend und arbeitend stehen am Reiter, auch zugeklappt. Wartende stehen zuerst. Der Klappzustand bleibt, solange die App läuft, getrennt von den Popups oben rechts. Pfeiltasten und Shift+Klick überspringen zugeklappte Sessions.
- Farben der Zahlen und Punkte, jede Session zählt einmal:
  - Grün: Claude arbeitet.
  - Orange: Claude ist fertig und wartet auf deine nächste Nachricht.
  - Rot: Claude fragt dich, zum Beispiel um Erlaubnis für einen Befehl, eine Auswahl oder einen Plan. Die Session steht als „fragt dich“ in der Liste.
  - Grau: alle Sessions.
- Im Projekt stehen die Sessions untereinander: wartet auf dich, arbeitet, fertig.
- Neue Sessions starten als Hintergrund-Session: Sie überleben einen Neustart der App.
- „Neue Session“ legt erst eine Zeile zum Benennen an. Enter oder „Starten“ startet die Session mit diesem Namen und öffnet sie.
- In einer Gruppe steht der Gruppenname mit Bindestrich schon im Feld, zum Beispiel `Sprint 12 - `.
- Beendete Sessions der letzten 7 Tage stehen zugeklappt darunter, ein Klick setzt sie fort.
- Sessions anpinnen, in eigene Gruppen sortieren, Gruppen einklappen, neue Session direkt in einer Gruppe starten.
- Gruppen per Drag and Drop anordnen. Ein Zug ohne Ablegen ändert nichts.
- Reiter „Aktiv“ im Projekt zeigt nur die wartenden und arbeitenden Sessions des Projekts: oben die ohne Ordner, darunter je Ordner ein aufklappbarer Reiter mit seinen Sessions. Die Session zeigt nur ihren Namen.
- Aktivzeit: Die App zählt selbst, wie lange du in einer Session aktiv warst. Sie zählt nur bei vorderem Fenster und Eingaben (Tippen, Klicken, Scrollen) in den letzten 60 Sekunden. Die Zeit steht unten rechts („Aktiv“), in jeder Sessionzeile und als Summe rechts am Ordner.
- Ordner lassen sich anpinnen (Rechtsklick auf den Ordner). Angepinnte Ordner stehen oben. Leere Ordner rutschen ans Ende der Liste, alphabetisch, außer sie sind angepinnt (Einstellung „Leere Ordner nach unten“, Standard an).
- Einstellung „Wartende nach oben“ (Standard aus): Ordner und lose Sessions, in denen etwas auf deine Eingabe wartet, rutschen nach oben, sofern nicht angepinnt.
- Einstellung „Sekunden anzeigen“ (Standard an): „Aktiv“ und „Claude“ unten rechts stehen als dd:hh:mm:ss und zählen sichtbar jede Sekunde weiter. Claude zählt, solange eine Runde läuft. Aus: dd:hh:mm.
- Einstellung „Benachrichtigungen“ (Standard an): macOS meldet sich, wenn eine Session auf dich wartet oder fertig ist. Ein Klick auf die Meldung öffnet die Session.
- Neue Session: Das Plus fragt zuerst nach dem Namen. Esc, Klick auf das X oder ein Klick woanders brechen ab, dann entsteht keine Session. Der Name wird beim Start mitgegeben, es gibt kein Umbenennen danach.
- Einstellungen der App: Neben jedem Titel steht ein Fragezeichen. Beim Daraufzeigen erklärt ein Popup im Aussehen der App die Wirkung.
- Schutz vor Datenverlust: „Entfernen“ und „Beenden“ in Sammelauswahl lassen arbeitende und wartende Sessions aus, dafür gibt es „Auch arbeitende beenden“. Die Auswahl gilt nur im offenen Projekt. Ungesendete Entwürfe samt Bildern überstehen Cmd+Q. Das Einstellungsmenü schreibt `settings.json` nur, wenn sie lesbar ist, mit Sicherung in `~/.claude/backups`. Im Projekt zeigt Resume den vollen Namen „Projekt - Ordner - Name“.
- Eine Session ist für dich abgeschlossen, wenn du sie aus der Liste wirfst. Claudes Zustand „fertig“ heißt deshalb „offen“. Rechts neben der Glühbirne steht ein eigener Bereich mit Pause-Symbol und der Zahl aller Sessions, die noch offen sind (nicht ausgeblendet, nicht arbeitend, nicht wartend). Ein Klick zeigt die Liste „Projekt - Name“.
- Wischen nach rechts im Projekt öffnet nur eine markierte Session. Ist keine markiert, passiert nichts. Eine Markierung aus einem anderen Projekt gilt nicht.
- Mehrere Befehle in einer Zeile („/ksms:finish /ksms:kimai 5 min“) gehen als getrennte Nachrichten hintereinander, wenn jeder Befehl bekannt ist.
- Sessionzeilen haben feste Spalten mit Trennstrichen: Name, Start, Kontext, Aktiv, Status.
- Am Ordner stehen links nur drei Zähler: grün für arbeitende, orange für wartende, rot für fragende Sessions (je nur bei Zahl über 0). Ganz rechts steht die Anzahl der Sessions im Ordner als einfache graue Zahl.
- Große Verläufe: Der Chat lädt zuerst die letzten 8 MB der Verlaufsdatei. Ganz oben steht „Ältere Nachrichten laden“ (lädt auch selbst nach, sobald die Zeile ins Bild kommt). So lässt sich immer bis zur ersten Nachricht zurückscrollen.
- Der Chat liest immer die neueste Kopie der Verlaufsdatei, auch wenn Claude nach einem Ordnerwechsel in einem anderen Projektordner weiterschreibt.
- Session-Namen folgen dem Schema `<Projekt> - <Ordner> - <Name>`. Ohne Ordner steht der Platzhalter `_` an seiner Stelle.
  - Neue Session im Ordner: Das Feld nimmt nur den Namen, Projekt und Ordner setzt die App davor. Der Ordnername ist dort nicht änderbar.
  - Neue Session oben ohne Ordner: Ein Anfang `<Ordnername> - ` wählt diesen Ordner.
  - Session in einen Ordner ziehen, zwischen Ordnern ziehen oder herausziehen: der Name zieht mit (Ordner eingesetzt, ersetzt oder durch `_` ersetzt).
  - Der Ordner steht im Namen: eine fortgesetzte Session liegt sofort wieder in ihrem Ordner.
  - Alte Namen ohne Schema: Resume und Aktiv zeigen sie umgerechnet. Laufende Sessions ohne eigenen Titel bekommen das Schema einmal (Ordner aus dem alten Namensanfang oder der bisherigen Gruppe, sonst `_`).
  - Der eigene Titel (`--name`, `/rename`, Umbenennen in der App) geht vor dem Namen aus `claude agents`. Eine Session mit eigenem Titel benennt die App nie automatisch um.
  - Im Projekt und unter „Aktiv“ zeigt die Liste nur den Namen, Projekt und Ordner stehen als Reiter darüber. Resume zeigt den ganzen Namen.
- Reiter „Resume“ im Projekt zeigt die Verläufe des Projektordners wie `claude --resume`, die der Projektreiter nicht führt (ausgeblendete und aus Claudes Liste entfernte). Was im Projektreiter oder unter „Aktiv“ steht, fehlt in Resume.
  - Neueste zuerst, auch ausgeblendete und aus der Liste entfernte.
  - Ein Klick setzt die Session fort und blendet sie wieder ein.
- Ein ungesendeter Prompt bleibt in der Session, auch nach dem Wechsel in die Übersicht. Dort steht dann blau „Entwurf“.
- Jede Session zeigt ihren Kontext als Balken mit Prozent.
- Ein blauer Punkt markiert eine neue Antwort seit dem letzten Öffnen.
- Cmd+Klick wählt mehrere Sessions, Shift+Klick einen Bereich ab der zuletzt geklickten Session, Esc hebt die Auswahl auf.
- Rechtsklick auf eine gewählte Session gilt für alle gewählten: Skill starten, in Gruppe legen, beenden, entfernen.
- Umbenennen setzt den Cursor sofort ins Feld, der alte Name ist markiert.
- Wischen mit zwei Fingern in einer Session führt zurück in die Übersicht. Die Session ist dort blau markiert.
- Wischen nach rechts in der Übersicht führt zurück in die markierte Session.
- Pfeiltasten in der Projektliste (alle Projekte als Karten): in jede Richtung von Karte zu Karte.
  - Pfeil links und rechts: Karte daneben, am Zeilenende weiter in die nächste Zeile. Am Anfang und Ende der Liste passiert nichts.
  - Pfeil hoch und runter: Karte darüber und darunter. Steht unter einer Karte keine, geht es zur letzten Karte.
  - Enter öffnet die markierte Karte. Die Markierung scrollt bei Bedarf ins Bild.
- Pfeiltasten im Projekt (auch Reiter „Aktiv“ und „Resume“) und im Reiter „Aktiv“ oben wie Wischen und Scrollen:
  - Pfeil links: eine Ebene zurück, vom Projekt in die Projektliste.
  - Pfeil rechts: eine Ebene hinein, in die markierte Session.
  - Pfeil hoch und runter: von Session zu Session.
  - Enter öffnet die markierte Session.
- In der ganzen Übersicht gilt für die Pfeiltasten:
  - Nicht beim Schreiben: Hat ein Textfeld den Fokus (Suche, Umbenennen, neue Session benennen, Einstellungen), gehören die Pfeiltasten dem Feld.
  - Ist ein Menü oder Popup offen, schließt die Pfeiltaste es nur. Mit Cmd, Option, Ctrl oder Shift bleibt die Taste, wie sie war.
- In der Session gehören die Pfeiltasten dem Eingabefeld und Claude. Nur Pfeil links im leeren Feld führt zurück.
  - Pfeil links öffnet nie Claudes Agents-Ansicht, auch nicht im Reiter Terminal.
  - Claude bekommt Pfeil links nur in einem erkannten Auswahldialog (etwa Modellwahl mit Effort-Regler) und in der schon offenen Agents-Ansicht. Im Reiter Terminal auch, wenn in Claudes Zeile Text links vom Cursor steht. Sonst führt Pfeil links zurück.
- Wischen geht auch mit dem Zeiger über Chat, Log, Befehlen und dem Eingabefeld.
- Sessions in einem Worktree (`<projekt>/.claude/worktrees/<name>`) stehen beim Projekt davor, nicht in einem eigenen Projekt.
- Pfeil zurück aus einer Worktree-Session führt ins Projekt. Gespeicherte Reihenfolge, Gruppen und Pins werden beim Laden auf den Projektordner zusammengeführt. Verläufe aus Worktree-Ordnern erscheinen unter Beendet und Resume, gelöschte Worktrees nicht.
- Projekte entstehen nur von Hand (Plus oben oder Startordner). Sessions in Ordnern ohne Projekt erscheinen nur unter „Aktiv“ mit dem Ordnernamen, ohne Karte. Pfeil zurück führt dann nach „Aktiv“.
- Rechtsklick: Skills, umbenennen, Session-ID kopieren, anpinnen, in Gruppe hinzufügen, beenden, aus der Liste entfernen.
- Rechtsklick „Skills“: alle Skills der Session, auch aus Plugins. Ein Klick startet den Skill in der Session, die Übersicht bleibt offen.
- Der Stern neben einem Skill macht ihn zum Favoriten. Favoriten stehen oben in der Liste.
- Umbenennen wirkt in Claude Code selbst: laufende Sessions über `/rename`, beendete über einen Namenseintrag im Verlauf. Holt die Session das `/rename` nicht binnen 30 s ab, verfällt es.

![Projekt-Übersicht](docs/bilder/karten.png)
![Reiter Aktiv: Projekte und Ordner als Baum, eine Session markiert](docs/bilder/aktiv.png)
![Projekt mit Gruppe und angepinnter Session](docs/bilder/projekt.png)
![Reiter Aktiv im Projekt: lose Session, zwei Ordner, einer zugeklappt](docs/bilder/projekt-aktiv.png)
![Neue Session in einer Gruppe benennen](docs/bilder/neue-session.png)
![Reiter Resume](docs/bilder/resume.png)
![Zwei Sessions gewählt](docs/bilder/auswahl.png)
![Menü für mehrere gewählte Sessions](docs/bilder/menue-auswahl.png)

**Schnellsuche**
- Die Suchleiste oben oder Cmd+K öffnet die Suche für Projekte, laufende und beendete Sessions und Gruppen.
- Tippfehler finden trotzdem: ab 4 Zeichen 1 Fehler, ab 7 Zeichen 2 Fehler (Levenshtein-Abstand).
- Ohne Suchtext: zuerst wartende, dann zuletzt geöffnete, dann arbeitende Sessions.
- Pfeiltasten wählen, Enter öffnet, Esc schließt, Cmd+1 … 9 springt direkt.
- Der Schalter „Ausgeblendete“ sucht auch aus der Liste entfernte Sessions. Sie lassen sich dort wieder einblenden.

![Schnellsuche](docs/bilder/suche-text.png)
![Suche mit ausgeblendeten Sessions](docs/bilder/suche-ausgeblendet.png)

**Glühbirne**
- Aus: alles ruhig.
- Leuchtet: mindestens eine Session arbeitet.
- Blinkt im Messington: eine Session wartet auf Antwort.
- Blinkt rot: eine Session fragt dich, zum Beispiel um Erlaubnis.
- Rosa: eine neue Version ist da. Wartet dabei eine Session, blinkt sie im Wechsel Messington und rosa.
- Klick: Liste der Projekte mit aktiven Sessions, Klick auf eine Session öffnet sie. Die Liste reicht bis zur Unterkante des Fensters, der Scrollbalken ist immer zu sehen.

**Update aus der App**
- Unter der Liste der Glühbirne hängt ein rosa Streifen „Neues Update verfügbar“. Er verdeckt nichts, und nichts öffnet sich von selbst.
- Klick: „Neues Update installieren?“ mit Ja und Nein. Nein gilt für diese Version, die nächste meldet sich wieder.
- Ja: Die App lädt den Quelltext von `main`, baut sich neu und richtet App, Mod und Statusline ein (`werkzeuge/einrichten.sh`). Das läuft im Hintergrund, du arbeitest weiter. Braucht die Command Line Tools.
- Danach „Neu starten“: Die App sichert Entwürfe, beendet sich wie mit Cmd+Q und öffnet sich neu. Hintergrund-Sessions laufen weiter.
- Scheitert das Update, bleibt die alte Version. „Protokoll“ öffnet `~/Library/Logs/The Orchestrator/update.log`.

![Update aus der App: verfügbar, Frage, läuft, installiert](docs/bilder/update.png)

**Session-Fenster**
- Titelleiste: der volle Pfad des Session-Ordners.
- Kopfleiste: Session-Name (zu lang: hinten mit „…“ gekürzt, Hover zeigt die Session-ID, Klick kopiert sie, ohne Namen steht die ID da), Berechtigungsmodus, Modell, Effort. Kontext und die Limits 5 Stunden, 7 Tage und Fable stehen als Balken unten rechts im Panel, direkt über den Zeitblöcken: je Zeile Prozent, bei den Limits dazu Reset (5 Stunden als Restminuten, Wochenlimits als Wochentag + Uhrzeit) und dahinter in Klammern die Prognose. Sie rechnet ab dem letzten Reset hoch, wenn es so weitergeht wie bisher: „(reicht bis 13:10)“ beim 5-Stunden-Limit, „(reicht bis Mi. 14:00)“ bei den Wochenlimits, „(reicht bis Reset)“ wenn das Kontingent bis zum Reset reicht, „(leer)“ ab 100 %. Bei 0 % und in den ersten 10 Minuten eines Fensters steht keine Prognose. Der Text läuft im Sekundentakt der Sitzung mit.
- Modus, Modell und Effort sind Dropdowns, jeder Wert mit eigenem Farbpunkt.
  - Der Haken zeigt den Wert der offenen Session. Klick auf eine Zeile ändert nur diese Session.
    - Claude Code speichert `/model` und `/effort` sonst zusätzlich als Standard in `~/.claude/settings.json`. Die App setzt genau diesen Schlüssel danach zurück (`model`, `modelSettings.<modell>.effortLevel`).
  - Der Stern rechts in der Zeile ist der Standard für neue Sessions. Klick setzt ihn. Klick auf den gefüllten Stern nimmt ihn weg.
    - Je Liste höchstens ein Stern. Ohne Stern startet eine neue Session mit Claudes eigenem Standard.
    - Der Effort-Stern gilt je Modell. Das Dropdown zeigt den Stern des Modells, das in der offenen Session läuft.
    - Neue Sessions starten mit `--model`, `--effort` und `--permission-mode` aus den Sternen. Fortsetzen bekommt keine Sterne.
    - Effort-Stern ohne Modell-Stern: Er gilt für das Modell, das Claude ohne `--model` nimmt, wenn es feststeht (`ANTHROPIC_MODEL` oder `model` in den Einstellungen). Sonst kein `--effort`.
- Reiter: Chat, Befehle, Agents, Log. Ganz rechts am Rand steht Terminal. Chat ist der Standard.
  - Chat: deine Nachrichten und Claudes Antwort je Runde, mit Kopierknopf.
    - Panel-Rückmeldungen als JSON stehen unter deiner Nachricht eingeklappt ("Rückmeldungen aus dem Panel (2)"). Klick klappt das JSON auf.
      - Eigene Nachrichten stehen sofort im Chat („wartet auf Claude“), auch wenn Claude gerade arbeitet und sie in der Schlange liegen.
    - Bilder in Nachrichten erscheinen als Vorschau. Klick zeigt das Bild groß über dem Chat, Klick schließt.
    - Arbeitet Claude, steht dieselbe Zeile wie im Terminal („Pollinating… (1m 54s)“) im Chat.
  - Zwischennachrichten mitten in der Runde stehen als eigene Einträge, eine Zeile, eingeklappt. Klick klappt sie auf.
    - Während Claude schreibt, steht der Text bei „arbeitet“ ganz da. Danach klappt er zu.
  - Befehle: Shell-Befehle mit Ergebnis, Fehler rot.
  - Agents: Subagenten der Session mit Zustand. Klick zeigt den Auftrag und die Reiter Log und Befehle des Agenten.
  - Log: alles, was Claude zwischendurch schreibt.
  - Terminal: reines Claude Code ohne eigenes Eingabefeld, als Rückfall.
    - Ziehen mit der Maus markiert Text, Cmd+C kopiert ihn.
    - Option+Klick geht an Claude, das Mausrad auch.
- Quelle der Reiter ist Claudes Verlauf unter `~/.claude/projects`. Das Eingabefeld bleibt in allen Reitern außer Terminal unten.
- Zeigt Claude eine Rückfrage oder Auswahl, die die App nicht lesen kann, springt die Ansicht aufs Terminal und danach zurück.
- Eigenes Eingabefeld statt Claudes Eingabezeile. Claudes eigene Zeile nimmt keinen Text mehr an, auch kein Diktat.
  - Enter sendet, Shift+Enter macht eine neue Zeile.
  - Wächst das Feld, wird das Terminal um ganze Zeilen kürzer. Die Zeile darüber bleibt ganz sichtbar.
  - Pfeil links im leeren Feld führt zurück. Unsichtbare Zeichen zählen nicht als Text, ihre Codes landen in `~/.claude/leitstand/eingabe-unsichtbar.log`.
  - `/` schlägt alle Befehle der Session vor, auch Skills, Plugins und MCP, mit Beschreibung.
  - `@` schlägt Dateien des Projektordners vor.
  - Cmd+V fügt Bilder an der Schreibstelle als „[Bild 1]“ ein, danach geht das Schreiben weiter.
  - Bilder und Dateien lassen sich irgendwo auf das Session-Fenster ziehen und landen im Eingabefeld.
  - Pfeil hoch holt frühere Eingaben, Pfeil links im leeren Feld führt zurück zum Projekt. Steht Text im Feld, bewegen die Pfeiltasten den Cursor.
  - `!befehl` läuft als Shell-Befehl wie in Claude Code.
  - Esc unterbricht Claude, Shift+Tab schaltet den Modus. Ctrl+A, E, K, P, N, F, B, H und D bearbeiten im Feld das Feld. Alle anderen Ctrl-Tasten gehen unverändert an Claude, auch Chords wie Ctrl+X Ctrl+S. Hat das Terminal den Fokus, gehen alle Ctrl-Tasten an Claude.
- Rückfragen per Klick: Freigaben, Auswahlfragen und Plan-Freigaben erscheinen als Karte über dem Eingabefeld.
  - Freigabe: Erlauben oder Ablehnen, mit optionaler Rückmeldung.
  - Auswahlfrage: Optionen mit Haken oder eigene Antwort.
  - Plan: Edits automatisch, Edits einzeln oder weiter planen.
  - „Im Terminal“ gibt die Frage an Claudes eigenen Dialog zurück.
  - Ohne App, nach 15 Minuten oder bei Abbruch zeigt Claude Code seinen eigenen Dialog. Nie ein stilles Erlauben.
- Auswahldialoge von Claude (etwa „Do you want to proceed? 1. Yes 2. No“) erscheinen als eigene Karte. Ein Klick drückt die passende Taste im Terminal.
  - „Im Terminal“ zeigt den Dialog im Original.
  - Dialoge ohne erkennbare Auswahl öffnen den Reiter Terminal.

![Auswahldialog als Karte](docs/bilder/dialog-karte.png)

![Rückfrage als Karte](docs/bilder/rueckfrage-fenster.png)

![Dropdowns für Modus, Modell und Effort](docs/bilder/dropdowns.png)
![Eigenes Rechtsklick-Menü](docs/bilder/menue.png)
![Rechtsklick-Menü mit Skills, über dem Mauszeiger](docs/bilder/menue-skills.png)

**Einstellungen (Cmd+,)**
- Alle 270 Einstellungen von Claude Code in 19 Gruppen, mit Suche.
- Gruppe „Gesetzt“ zeigt, was in `~/.claude/settings.json` steht.
- Nicht gesetzte Werte zeigen den Standard grau.
- Jede Änderung speichert sofort. Die Reihenfolge der Datei bleibt.
- Ein Wert gleich dem Standard entfernt den Schlüssel: in der Datei steht nur, was abweicht.
- Listen und Objekte als JSON. Sensible Einstellungen nur mit Zustand, ohne Wert.
- Quelle: `werkzeuge/einstellungen/einstellungen-katalog.json`, eingebettet per `katalog_swift.py`.

![Einstellungsmenü](docs/bilder/einstellungen.png)

**Chat-Ansicht (optional)**
- Zweite Ansicht je Session, ohne Terminal: `claude -p` mit stream-json, ein eigenes Eingabefeld, keine TUI-Eingabezeile darunter.
- Aus per Standard. Einstellungsmenü (Cmd+,), Gruppe „The Orchestrator“, Zeile „Chat-Ansicht“. `LEITSTAND_CHAT=1` schaltet sie nur für einen Lauf an.
- Die Einstellung gilt für neue Sessions. Bei „an“ starten sie im Chat, bei „aus“ im Terminal.
- Chat-Liste: Text mit Markdown, Tool-Aufrufe zugeklappt, Subagenten als Karte mit ihren Zeilen darin, Hooks als eine Zeile.
- Befehle im Eingabefeld: Tippst du `/` und einen Anfang, zeigt die App die Vorschläge. Die Leertaste übernimmt den markierten Vorschlag (Autofill wie Tab). Ein Befehl, der genau getippt ist, geht vor.
- Eingabefeld wie im Terminal: Entwurf, Verlauf mit Pfeil hoch, Vorschläge mit `/`, Bild einfügen oder ziehen. Senden während Claude arbeitet reiht die Nachricht ein.
- Unterbrechen mit Stopp-Knopf, Esc oder Ctrl+C.
- Neue Session bei „an“: Plus-Knopf startet sie direkt als Chat (`--session-id`, ohne Terminal). Offene Chats stehen unter „Aktiv“ und im Projekt.
- Zurückspulen: unter jeder eigenen Nachricht steht „Zurückspulen“, solange Claude frei ist. Das Gespräch geht auf den Stand vor dieser Nachricht, der Text steht wieder im Eingabefeld. Claude nimmt nur die jeweils letzte Nachricht zurück, die App spult deshalb Schritt für Schritt von hinten. Dateien bleiben, wie sie sind.
- Zwischennachrichten (Text vor einem Werkzeugaufruf) stehen als eine Zeile, Klick klappt auf.
- Berechtigungsfrage als Karte: Ja, Ja immer, Nein. „Ja immer“ gilt für diesen Prozess und wird in `.claude/settings.local.json` des Ordners gespeichert.
- Kontext-Balken aus der `usage` der letzten Antwort, 5h und 7 Tage aus `rate_limit_event`.
- Nie zwei Prozesse auf einer Session: Läuft sie schon im Fenster, zeigt die App sie nur. Ein Chat aus einem früheren App-Lauf (Waise) rechnet seine Antwort zu Ende und steht so lange als „arbeitet“ in der Liste. Ein Klick darauf wartet, bis er fertig ist, dann geht die Session weiter.
- Cmd+Q lässt Chats weiterlaufen (Standard): Die App schließt nur ihre Seite der Verbindung. Ein ruhender Chat endet sofort, einer mitten in der Antwort schreibt sie zu Ende. Einstellungsmenü, Gruppe „The Orchestrator“, Zeile „Cmd+Q beendet Chats“: an beendet alle Chats sofort.
- Fortsetzen behält ID und Namen: jede Session mit `--bg --resume` und ihrem eigenen Titel als `--name`. Sie läuft danach im Hintergrund und übersteht Cmd+Q. Der Wechsel Terminal -> Chat (F5) gibt den eigenen Titel ebenso als `--name` mit.
- Panel, Notizdatei und Hooks laufen wie im Terminal (gleiche Session-ID).
- Nicht im Chat: Hintergrund-Sessions (`--bg` und `-p` schließen sich aus), Menüs von Claude als Text, `/resume`.
- Bericht und Testplan: `docs/chat-ansicht/bericht.md`.

![Chat-Ansicht mit Subagent und MCP-Aufruf](docs/bilder/chat-ansicht.png)
![Berechtigungsfrage im Chat](docs/bilder/chat-karte.png)

**Panel rechts**
- 6 Blöcke: Selbst entschieden, Entscheidung zu treffen, Unklarheiten / Ungeprüft, Ausstehende Fragen, ToDo, ToDo AI.
- Klick auf einen Punkt hakt ihn ab und öffnet ein Antwortfeld.
- Schnell-Knöpfe je Block: Optionen a, b als Knöpfe, Ja und Nein bei Ja-Nein-Fragen, Passt oder Einspruch, Jetzt prüfen, Erledigt, Jetzt erledigen. Ein zweiter Klick nimmt die Wahl zurück.
- Haken und Antworten hängt das Eingabefeld beim Senden sichtbar als JSON an die Nachricht.
- Vor dem Senden zeigt das Eingabefeld, wie viele Antworten mitgehen.
- Unten: Start, Ende, Aktivzeit (nur solange das Fenster vorne ist), Claude-Zeit.

## Voraussetzungen

- macOS 13 oder neuer
- Swift aus den Command Line Tools (`xcode-select --install`), Xcode ist nicht nötig. Für die fertige App entfällt das.
- Claude Code 2.1.287 oder neuer im `PATH` (ab dieser Version laden Mods)

## Bauen und starten

```
zsh werkzeuge/bauen.sh
open "dist/The Orchestrator.app"
```

Das Skript baut die App, zeichnet die Bilder in `docs/bilder` neu und erzeugt das App-Icon.
`zsh werkzeuge/release.sh` baut ohne neue Bilder und packt `dist/The-Orchestrator-<VERSION>.zip` für die Releases. Es zeigt Pfad und SHA-256 und lädt nichts hoch.

Tasten: Cmd+0 Projekte, Cmd+N Ordner hinzufügen, Cmd+T neuer Tab, Cmd+Option+Pfeil rechts und links nächster und vorheriger Tab. Ctrl bleibt Claude Code vorbehalten, bis auf die Bearbeitungstasten im Eingabefeld.

## Einrichten

The Orchestrator braucht zwei kleine Brücken in Claude Code. Beide liegen in `bruecke/`, `werkzeuge/einrichten.sh` richtet sie ein. Von Hand:

- **Statusline** liefert Modell, Effort, Kontext, Limits und Sessionzeiten: `"statusLine": { "type": "command", "command": "python3 -I /pfad/zu/bruecke/statusline.py" }` in `~/.claude/settings.json`.
- **Mod `session-pane`** meldet den Berechtigungsmodus und die Befehlsliste, führt die Dropdowns aus und hängt die Panel-Antworten an den Prompt: `claude plugin marketplace add /pfad/zu/bruecke`, dann `claude plugin install session-pane@the-orchestrator`. Für eine einzelne Session: `claude --plugin-dir /pfad/zu/bruecke/session-pane`.
- Ohne The Orchestrator zeigt der Mod dasselbe Panel als Pane im normalen Terminal.

**Notizdatei**: Claude schreibt die 6 Blöcke nach `~/.claude/notizen/<session-id>.md`. Dafür braucht Claude eine Anweisung in `~/.claude/CLAUDE.md` oder im Output-Style. Vorlage: [bruecke/notizdatei-anleitung.md](bruecke/notizdatei-anleitung.md).
Die Blocknamen bestimmen die Kachelfarbe. Unterpunkte mit zwei Leerzeichen erscheinen als Details. Farbcodes wie `&4` am Zeilenanfang werden ignoriert.

## Wie die Teile zusammenspielen

Alles hängt an der Session-ID, in `~/.claude/leitstand/`:

| Datei | schreibt | Inhalt |
|---|---|---|
| `<id>.lage.json` | `bruecke/statusline.py` | Statusline-Payload und Sessionzeiten |
| `<id>.modus` | Mod | Berechtigungsmodus |
| `<id>.zeigt` | App | Marke: ein Fenster zeigt diese Session, Statusline und Pane halten sich zurück |
| `<id>.rueck.json` | App | Haken und Antworten aus dem Panel. Die App hängt sie als JSON an die Nachricht. Im normalen Terminal hängt sie der Mod unsichtbar an |
| `<id>.befehl.json` | App | Slash-Befehle aus Dropdowns und Umbenennen (`/model`, `/effort`, `/rename`) mit Zeitstempel `zeit`. Der Mod führt sie aus, auch ohne offenes Fenster. Älter als 30 s: Der Mod löscht sie, ohne sie auszuführen. Vor jedem Fortsetzen löscht die App die Datei |
| `<id>.befehle.json` | Mod | Alle Slash-Befehle der Session mit Beschreibung, für die Vorschläge im Eingabefeld |

Die Session-Liste kommt aus `claude agents --json --all`. Neue Sessions startet die App mit `claude --bg`, beendete setzt sie mit `claude --bg --resume` fort, beide hängt sie mit `claude attach` an. Neue Sessions bekommen die Sterne als `--model`, `--effort` und `--permission-mode` (Nachfragen als `manual`), gespeichert in den Einstellungen der App (`standardModell`, `standardEffort`, `standardModus`). Beim Fortsetzen geht der eigene Titel aus dem Verlauf (`custom-title`) als `--name` mit, sonst vergäbe Claude Code einen neuen Agent-Namen. Beendete Sessions liest sie aus `~/.claude/projects`.
Das Eingabefeld schickt Text per Bracketed Paste und Enter an Claude Code. Slash-Befehle, `@`-Dateien und `!`-Befehle verarbeitet Claude wie getippt. Eingefügte Bilder legt die App als PNG in `/tmp/theorchestrator/bilder` ab, nicht im Claude-Ordner. Beim Start und danach täglich löscht die App dort alle Dateien, die älter als 7 Tage sind (nur in diesem Ordner). Bilder aus dem alten Ordner `~/.claude/leitstand/bilder` zieht sie beim Start um. Beim Senden wird aus „[Bild 1]“ der Dateipfad, Claude liest das Bild daraus.
Intern heißen Paket, Umgebungsvariablen und der Datenordner noch `leitstand`, der frühere Arbeitsname.

## Prüfen ohne Fenster

```
swift build && .build/debug/bilder docs/bilder
LEITSTAND_PROBE=/tmp/probe.png LEITSTAND_START=session .build/debug/Leitstand "<ordner>"
```

`bilder` zeichnet alle Ansichten mit erfundenen Daten und prüft den Parser.
`LEITSTAND_DESIGN=tag` oder `abend` legt das Aussehen fest, für `bilder` und die App. Die Variable geht der Einstellung „Aussehen“ vor. Ohne sie gilt die Einstellung und `bilder` zeichnet hell.
`LEITSTAND_PROBE` startet die App ohne sichtbares Fenster und speichert ein Bild. `LEITSTAND_START` = `projekt` oder `session`.
`LEITSTAND_START=attach:<kurz-id>` hängt eine Hintergrund-Session an.
`LEITSTAND_SENDETEST="<text>"` schickt Texte über das Eingabefeld, mehrere mit `|||` getrennt, `vorher [BILD:<pfad>] nachher` setzt ein Bild mitten in den Text, `PANEL:<antwort>|<text>` beantwortet vorher eine Frage im Panel, `ABLAGE:<pfad>|<text>` legt eine Datei wie beim Ziehen ab, `TIPPEN:<text>` schreibt nur ins Feld.
`LEITSTAND_PROTOKOLL=1` meldet jede Sekunde, ob das Eingabefeld Claudes Zeile abdeckt.
`LEITSTAND_EINSTELLUNGEN=<datei>` lässt das Einstellungsmenü eine andere Datei lesen und schreiben, `LEITSTAND_EINSTELLTEST="oeffnen|||setze:effortLevel=\"high\"|||standard:effortLevel"` prüft es ohne Klick.
`LEITSTAND_UEBERSICHTTEST="aktiv|||runter|||projekt:<name>|||projektaktiv|||hoch|||rechts|||wisch:rechts|||zurueck:2"` prüft Reiter, Pfeiltasten (`links`, `rechts`, `hoch`, `runter`, `return`, `umschalt:<pfeil>` mit Shift), Wischen (`wisch:rechts` hinein, `wisch:links` zurück), Scrollen (`scroll:runter`, `scroll:hoch` bewegen die Markierung, in der Projektliste die Karte) und die Rückkehr aus einer Session. Der Test öffnet keine echte Session. `testdaten` ersetzt die Sessions durch erfundene (drei Projekte, zwei Ordner, Resume) und hält die Abfrage an, `klappen:<titel>` klappt einen Ordner im Baum „Aktiv“. Dafür mit `CFFIXED_USER_HOME=<leerer ordner>` starten. `skills:<n>` listet die Skills der n-ten sichtbaren Session. `waehle:<n>`, `bereich:<n>`, `klick:<n>`, `shift:<n>` und `auswahlmenue` prüfen die Mehrfachauswahl. `projektresume` öffnet den Reiter „Resume“, `resumeliste` zeigt seine ersten Einträge. `gruppe:<name>`, `entwurf`, `entwurfgruppe:<name>`, `umbenennen:<n>`, `tippen:<text>`, `enter` und `esc` prüfen Benennen und Umbenennen. Neue Sessions startet der Test dabei nicht.
`LEITSTAND_START=session LEITSTAND_NAME=<name>` startet eine Probe-Session mit Namen.
`LEITSTAND_VERTRAUENTEST="ja|||sende:<text>|||reiter:terminal"` prüft die Vertrauensfrage: alle 4 s ein Schritt (`ja`, `nein`, `warten`, `sende:<text>` im Chat, `reiter:<name>`), je Schritt eine Zeile und ein Bild. „ja“ trägt den Ordner wirklich ein: nur mit Wegwerfordner.
`LEITSTAND_SKILLTEST=<skill>` schickt in einer Probe-Session `/<skill>` wie aus dem Rechtsklick-Menü. `LEITSTAND_SKILLHINTERGRUND=<skill>` startet den Skill in der ersten Hintergrund-Session des Ordners, ohne sie zu öffnen. `LEITSTAND_DIALOGTEST` wählt eine Option per Nummer oder Textanfang.
`LEITSTAND_TASTENTEST="roh:links|||runter|||links"` schickt Tasten in eine offene Session: `roh:` direkt ins Terminal, sonst über den Tastenweg der App. `tippe:<text>`, `leeren`, `uebersicht` und `wieder` prüfen den Entwurf. `terminal` wählt den Reiter Terminal, `zug:<zeile>` markiert per Maus einen Teil der Zeile. `LEITSTAND_TASTENSTART=<s>` legt den Start fest. Probeläufe haben einen eigenen Prompt-Verlauf.
`LEITSTAND_BYTETEST=<datei>` schickt Ctrl+X, Ctrl+S, Ctrl+C, Esc und Ctrl+B über den Tastenweg aus dem Terminal an einen PTY mit `head -c 5` und gibt die angekommenen Bytes aus, erwartet `18 13 03 1b 02`. Danach schickt er Ctrl+A, Ctrl+E, Ctrl+K und Ctrl+X ins fokussierte Feld, zeigt Text und Cursor und erwartet am zweiten PTY nur `18`.
`LEITSTAND_START=chat` öffnet einen Chat im Startordner (ohne Fenster, ohne Fokus). `LEITSTAND_CHAT=1` schaltet die Chat-Ansicht an. `LEITSTAND_CHATSENDEN="<text>"` sendet nach 2 s, `LEITSTAND_CHATANTWORT=<nr>` beantwortet Berechtigungskarten mit dieser Option, `LEITSTAND_CHATUNTERBRECHEN=<sek>` drückt Stopp, `LEITSTAND_CHATRESUME=<id>` setzt eine Session fort, `LEITSTAND_CHATREPLAY=<mitschnitt.ndjson>` spielt statt zu starten einen Mitschnitt ein, `LEITSTAND_CHATMITSCHNITT=<datei>` schreibt jede Zeile mit. `LEITSTAND_TESTMODELL=1` nimmt Haiku, `LEITSTAND_TESTMODUS=default` den Berechtigungsmodus. Beide gehen den Sternen vor. `.build/debug/chatspike` testet Protokoll und Modell ohne Fenster (`--replay-modell`, `--headless`).
`LEITSTAND_GRUPPENTEST=1` legt zwei Gruppen an und startet eine echte Session in der zweiten. Die Session danach selbst entfernen.

## Nächste Schritte

- Verlaufssuche (Ctrl+R) und externer Editor (Ctrl+G) im Eingabefeld
- Mitteilung von macOS, sobald eine Session auf Antwort wartet
- Startdialog für neue Sessions mit Modell, Effort, Modus und Name
- Diff-Ansicht je Session

## Lizenz

MIT, siehe [LICENSE](LICENSE). Das Terminal stammt aus [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).
