import type { ToolCheckResult } from 'claude-code'

// Rückfragen an The Orchestrator: Freigaben, Auswahlfragen und Plan-Freigaben als Datei.
// Reine Logik ohne Engine. Dateiformat: <session-id>.frage.json (Mod) und <session-id>.antwort.json (App).

export type Option = { id: string; label: string; hinweis?: string; modus?: string; text?: true }
export type Teilfrage = { frage: string; kopf: string; optionen: { label: string; beschreibung: string }[]; mehrfach: boolean }
export type Frage = {
  version: 1
  id: string
  art: 'freigabe' | 'auswahl' | 'plan'
  werkzeug: string
  beschreibung: string
  details?: string
  agent?: string
  optionen: Option[]
  fragen: Teilfrage[]
  seit: number
}
// Inhalt ohne id und Zeit: die vergibt der Mod beim Ablegen.
export type FrageInhalt = Omit<Frage, 'version' | 'id' | 'seit'>
export type Antwort = { id: string; wahl?: string; text?: string; antworten?: Record<string, string>; terminal?: true }

// Werkzeuge, deren Dialog die Engine selbst führt: sie laufen über tool.call, nicht über tool.check.
export const EIGENER_DIALOG = new Set(['AskUserQuestion', 'ExitPlanMode'])

const text = (w: unknown) => (typeof w === 'string' ? w : '')
const kuerzen = (t: string, n: number) => (t.length > n ? `${t.slice(0, n - 1)}…` : t)
// Steuerzeichen raus, Zeilenumbrüche bleiben.
const sauber = (t: string) => t.replace(/[\u0000-\u0009\u000b-\u001f\u007f]/g, ' ').trim()

// Was die Karte über dem Werkzeug zeigt: Bash-Befehl, Dateipfad, URL, Muster.
export const kurzbeschreibung = (werkzeug: string, eingabe: unknown): { beschreibung: string; details: string } => {
  const i = eingabe && typeof eingabe === 'object' ? (eingabe as Record<string, unknown>) : {}
  const feld = (...k: string[]) => k.map(x => text(i[x])).find(Boolean) ?? ''
  let b = ''
  let d = ''
  if (werkzeug === 'Bash') {
    b = feld('command')
    d = feld('description')
  } else if (werkzeug === 'Glob' || werkzeug === 'Grep') {
    b = [feld('pattern'), feld('path')].filter(Boolean).join('  in  ')
  } else if (werkzeug === 'WebFetch') {
    b = feld('url')
    d = feld('prompt')
  } else {
    b = feld('file_path', 'notebook_path', 'path', 'url', 'command', 'query', 'skill', 'description')
  }
  if (!b) {
    try {
      b = JSON.stringify(eingabe) ?? ''
    } catch {
      b = ''
    }
  }
  return { beschreibung: kuerzen(sauber(b), 600), details: kuerzen(sauber(d), 300) }
}

export const freigabeFrage = (werkzeug: string, eingabe: unknown, agent?: string): FrageInhalt => {
  const { beschreibung, details } = kurzbeschreibung(werkzeug, eingabe)
  return {
    art: 'freigabe',
    werkzeug,
    beschreibung,
    ...(details && { details }),
    ...(agent && { agent }),
    optionen: [
      { id: 'erlauben', label: 'Erlauben' },
      { id: 'ablehnen', label: 'Ablehnen' },
    ],
    fragen: [],
  }
}

export const ABGELEHNT = 'Der Nutzer hat den Aufruf abgelehnt. Halte an und warte auf seine Anweisung.'

// Antwort der App -> Verdikt für tool.check. null = das Verdikt der Engine bleibt (normaler Dialog), nie ein stilles allow.
export const entscheiden = (a: Antwort | null): ToolCheckResult | null => {
  if (!a || a.terminal) return null
  const t = (a.text ?? '').trim()
  if (a.wahl === 'erlauben') return { decision: 'allow' }
  if (a.wahl === 'ablehnen') return { decision: 'deny', reason: t ? `Der Nutzer hat den Aufruf abgelehnt: ${t}` : ABGELEHNT }
  return null
}

// AskUserQuestion: die Fragen der Eingabe. null = Form unbekannt, dann normaler Dialog.
export const auswahlFrage = (fragen: unknown): FrageInhalt | null => {
  if (!Array.isArray(fragen) || fragen.length === 0) return null
  const liste: Teilfrage[] = fragen.map(q => {
    const o = (q && typeof q === 'object' ? q : {}) as Record<string, unknown>
    const optionen = Array.isArray(o.options) ? o.options : []
    return {
      frage: sauber(text(o.question)),
      kopf: sauber(text(o.header)),
      optionen: optionen.map(x => {
        const w = (x && typeof x === 'object' ? x : {}) as Record<string, unknown>
        return { label: sauber(text(w.label)), beschreibung: sauber(text(w.description)) }
      }),
      mehrfach: o.multiSelect === true,
    }
  })
  if (liste.some(f => !f.frage || f.optionen.some(o => !o.label))) return null
  return { art: 'auswahl', werkzeug: 'AskUserQuestion', beschreibung: liste[0]?.kopf ?? '', optionen: [], fragen: liste }
}

// Antworten je Fragetext (Mehrfachauswahl kommagetrennt, sonst Label oder freier Text). null = keine brauchbare Antwort.
export const auswahlAntworten = (a: Antwort | null, inhalt: FrageInhalt): Record<string, string> | null => {
  if (!a || a.terminal || !a.antworten) return null
  const raus: Record<string, string> = {}
  for (const f of inhalt.fragen) {
    const w = a.antworten[f.frage]
    if (typeof w === 'string' && w.trim()) raus[f.frage] = kuerzen(w.trim(), 2000)
  }
  return Object.keys(raus).length ? raus : null
}

export const planFrage = (plan: string, datei: string): FrageInhalt => ({
  art: 'plan',
  werkzeug: 'ExitPlanMode',
  beschreibung: datei,
  ...(plan.trim() && { details: kuerzen(plan.trim(), 8000) }),
  optionen: [
    { id: 'auto', label: 'Ja, Edits automatisch', modus: 'acceptEdits' },
    { id: 'einzeln', label: 'Ja, Edits einzeln', modus: 'default' },
    { id: 'planen', label: 'Weiter planen', text: true },
  ],
  fragen: [],
})

export const planAbgelehnt = (t?: string) => {
  const r = (t ?? '').trim()
  return `Der Nutzer hat den Plan nicht freigegeben und will weiter planen.${r ? ` Rückmeldung: ${r}` : ''}`
}

// Antwortdatei prüfen: nur bekannte Felder mit passendem Typ.
export const antwortPruefen = (j: Record<string, unknown> | null): Antwort | null => {
  if (!j || typeof j.id !== 'string' || !j.id) return null
  const a: Antwort = { id: j.id }
  if (typeof j.wahl === 'string') a.wahl = j.wahl
  if (typeof j.text === 'string') a.text = j.text
  if (j.terminal === true) a.terminal = true
  const m = j.antworten
  if (m && typeof m === 'object' && !Array.isArray(m))
    a.antworten = Object.fromEntries(Object.entries(m as Record<string, unknown>).filter(([, v]) => typeof v === 'string')) as Record<string, string>
  return a
}
