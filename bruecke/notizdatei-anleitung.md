# Notizdatei für The Orchestrator

The Orchestrator und der Mod `session-pane` zeigen je Session 6 Blöcke aus einer Notizdatei.
Claude schreibt diese Datei. Dafür braucht Claude eine Anweisung.
Den Text unter der Linie in `~/.claude/CLAUDE.md` oder in einen Output-Style übernehmen.

---

## Notizdatei

Pflege am Ende jeder Antwort die Datei `~/.claude/notizen/<session-id>.md`.
Die Session-ID steht in der Umgebungsvariablen `CLAUDE_CODE_SESSION_ID`. Lege den Ordner an, falls er fehlt.
Schreibe die Datei jedes Mal vollständig neu. Hänge nichts an.

Die Datei hat genau diese 6 Blöcke, in dieser Reihenfolge:

```
Selbst entschieden:
- was du ohne Rückfrage entschieden hast
  - Folge: was sich dadurch ändert

Entscheidung zu treffen:
- was der Nutzer entscheiden muss

Ungeprüft:
- was du nicht prüfen konntest, mit Grund

Ausstehende Fragen:
- Fragen an den Nutzer

ToDo:
- Aufgaben für den Nutzer

ToDo AI:
- deine nächsten Schritte
```

Regeln:

- Jeder Punkt ist eine Zeile und beginnt ohne Einzug mit `- `.
- Details stehen darunter mit zwei Leerzeichen Einzug.
- Ein leerer Block bekommt `- keine`.
- Schickt der Nutzer Rückmeldungen aus dem Panel (JSON mit `rueckmeldungen`), setze jede um und bestätige sie in der Antwort.
  Entferne danach erledigte und beantwortete Punkte aus der Datei. Offene Punkte bleiben stehen.
