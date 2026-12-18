import { expect, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import { BEFEHL_FRIST, abschnitte, anhang, befehlGilt, bestaetigung, dauer, lesen } from './logik'
import { ABGELEHNT, auswahlAntworten, auswahlFrage, entscheiden, freigabeFrage, kurzbeschreibung, planAbgelehnt } from './rueckfrage'
import type { Antwort, Frage } from './rueckfrage'

const PFAD = '/h/.claude/notizen/abc12345-77d0.md'
const CACHE = '/h/.claude/statusline/sessionzeit/abc12345-77d0.json'

const NOTIZ = [
  '&4Selbst entschieden:',
  '&4- Blöcke stehen oben',
  '&4  - Folge: sofort sichtbar',
  '',
  '&1Entscheidung zu treffen:',
  '&1- Pane automatisch öffnen?',
  '',
  '&2Ausstehende Fragen:',
  '&2- keine',
  '',
  '&6Ungeprüft:',
  '&6- Tasten im echten Terminal',
  '',
  '&3Todo Claude:',
  '&3- Style anpassen',
  '',
  '&5ToDo:',
  '&5- Texte freigeben',
  '',
  'Zusammenfassung:',
  'freier Text',
].join('\n')

const PANE = {
  plugin: 'session-pane',
  component: 'Pane',
  requestId: 'session-pane',
  props: {
    title: 'Session',
    isFocused: true,
    bodyColumns: 60,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 30 },
    view: {},
  },
} as const

test('lesen: 6 Blöcke in fester Reihenfolge, keine = leer, Rest frei', () => {
  const { bloecke, frei } = lesen(NOTIZ)
  expect(bloecke.map(b => b.titel)).toEqual([
    'Selbst entschieden',
    'Entscheidung zu treffen',
    'Unklarheiten / Ungeprüft',
    'Ausstehende Fragen',
    'ToDo',
    'ToDo AI',
  ])
  expect(bloecke.map(b => b.punkte.length)).toEqual([1, 1, 1, 0, 1, 1])
  expect(bloecke[0]?.punkte[0]).toEqual({ k: '4:blöcke stehen oben', t: 'Blöcke stehen oben', d: ['- Folge: sofort sichtbar'] })
  expect(frei).toEqual(['Zusammenfassung:', 'freier Text'])
})

test('anhang: Rückmeldung mit Text, Haken ohne Text, offene Punkte, leer = null', () => {
  const { bloecke } = lesen(NOTIZ)
  const t = anhang(
    bloecke,
    { '1:pane automatisch öffnen?': 'an', '4:blöcke stehen oben': 'an', '5:texte freigeben': 'gesendet' },
    { '1:pane automatisch öffnen?': 'ja, immer' },
    PFAD,
  )
  const j = JSON.parse((t ?? '').slice((t ?? '').indexOf('{')))
  expect(j.rueckmeldungen).toEqual([
    { block: 'Selbst entschieden', nr: 1, punkt: 'Blöcke stehen oben', details: ['- Folge: sofort sichtbar'], antwort: 'Der Nutzer bestätigt die Entscheidung.' },
    { block: 'Entscheidung zu treffen', nr: 1, punkt: 'Pane automatisch öffnen?', antwort: 'ja, immer' },
  ])
  expect(j.offen).toContainEqual({ block: 'Unklarheiten / Ungeprüft', nr: 1, punkt: 'Tasten im echten Terminal' })
  expect(j.offen).toContainEqual({ block: 'ToDo', nr: 1, punkt: 'Texte freigeben', rueckmeldung_schon_gesendet: true })
  expect(j.notizdatei).toBe(PFAD)
  expect(anhang(lesen('').bloecke, {}, {}, PFAD)).toBeNull()
  expect(bestaetigung(bloecke, { '1:pane automatisch öffnen?': 'an', '4:blöcke stehen oben': 'an', '5:texte freigeben': 'gesendet' })).toBe(
    'Panel an Claude: 2 Rückmeldungen mitgeschickt (Selbst entschieden 1 · Entscheidung zu treffen 1)',
  )
  expect(bestaetigung(bloecke, {})).toBeNull()
  expect(dauer(26 * 3600000 + 5 * 60000)).toBe('01:02:05')
  expect(abschnitte('ohne Code')).toBeNull()
  expect(abschnitte('&4rot')).toEqual([{ farbe: '#9c1f14', schrift: '#ffffff', text: 'rot' }])
})

test('Pane: Klick hakt ab, Tippen antwortet, Prompt nimmt alles mit', async ($, on) => {
  const dateien = new Map<string, { text: string; mtimeMs: number }>()
  let uhr = 1
  dateien.set(PFAD, { text: NOTIZ, mtimeMs: uhr++ })
  dateien.set(CACHE, {
    text: JSON.stringify({ start: 1796727412, last: 1796735584, in_turn: false, claude_ms: 1511234 }),
    mtimeMs: uhr++,
  })

  on('command.register', () => ({ value: { command: 'pane' } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  const kopiert: string[] = []
  on('ui.copy', (_, e) => {
    kopiert.push(e.text)
    return { value: { isCopied: true } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('env.get', (_, e) => ({ value: e.name === 'HOME' ? '/h' : undefined }))
  on('session.id', () => ({ value: 'abc12345-77d0' }))
  on('clock.now', () => ({ value: 1000 }))
  on('clock.every', () => new Promise(() => undefined))
  on('fs.exists', (_, e) => ({ value: dateien.has(e.path) }))
  on('fs.write', (_, e) => {
    dateien.set(e.path, { text: e.text, mtimeMs: uhr++ })
    return { value: undefined }
  })
  on('fs.stat', (_, e) => ({
    value: { kind: 'file', size: 0, mtimeMs: dateien.get(e.path)?.mtimeMs ?? 0, isLink: false },
  }))
  on('fs.read', (_, e) => ({ value: dateien.get(e.path)?.text ?? '' }))
  on('state.get', (_, e, next) => {
    const r = e as { plugin: string; key: string }
    if (r.plugin !== 'engine') return next(e)
    return { value: { value: r.key === 'mode' ? 'bypassPermissions' : 'focused', version: 1 } }
  })
  const kontext: string[] = []
  on('prompt.submit', (_, e) => {
    kontext.push(...(e.context ?? []))
    return { text: e.text }
  })

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.command.run({ command: 'pane', args: '' } as Parameters<typeof $.command.run>[0])
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })

  // Kopf: kurze ID und Berechtigungsmodus. Fuß: 4 Zeitblöcke.
  expect((await ui.find({ type: 'Text', text: /abc12345/, in: 'board' }))?.text).toBe(' abc12345 ')
  expect((await ui.find({ type: 'Text', text: /Bypass/, in: 'board' }))?.text).toBe(' Bypass ')
  expect((await ui.find({ type: 'Text', text: /Start/, in: 'board' }))?.text).toBe(' Start  ')
  expect((await ui.find({ type: 'Text', text: /^ \d\d\.\d\d\. \d\d:\d\d/, in: 'board' }))?.text).toMatch(/^ \d\d\.\d\d\. \d\d:\d\d +$/)
  expect((await ui.find({ type: 'Text', text: /00:00:25/, in: 'board' }))?.text).toMatch(/^ 00:00:25 +$/)

  // Reihen: 0 Kopf, 1 Titel rot, 2 Punkt, 3 Detail, 4 Titel blau, 5 Punkt.
  expect((await ui.find({ type: 'Text', text: /Selbst entschieden/, in: 'board' }))?.props.backgroundColor).toBe('#ee6f66')
  expect((await ui.find({ type: 'Text', text: /Pane automatisch/, in: 'board' }))?.text).toMatch(/^ \[ \] Pane automatisch öffnen\?/)

  // Klick auf die ID kopiert die volle ID.
  await ui.pointer({ type: 'down', x: 2, y: 0, button: 'left' })
  for (let i = 0; i < 20 && kopiert.length === 0; i++) await ui.advance(20)
  expect(kopiert).toEqual(['abc12345-77d0'])

  // Klick auf den blauen Punkt: Haken und Antwortfeld. Tippen füllt die Antwort.
  await ui.pointer({ type: 'down', x: 8, y: 5, button: 'left' })
  for (const c of 'ja') await ui.key({ key: c })
  await ui.key({ key: 'return' })
  expect((await ui.find({ type: 'Text', text: /Pane automatisch/, in: 'board' }))?.text).toMatch(/^ \[x\] Pane/)
  expect((await ui.find({ type: 'Text', text: /> ja/, in: 'board' }))?.text).toMatch(/^ {3}> ja/)

  // Prompt: Rückmeldung und offene Punkte gehen als Kontext mit, danach gilt der Haken als gesendet.
  for (let i = 0; i < 10; i++) await ui.advance(20)
  await $.prompt.submit({ text: 'weiter', wait: false } as Parameters<typeof $.prompt.submit>[0])
  expect(kontext).toHaveLength(1)
  const js = (x: string | undefined) => JSON.parse((x ?? '').slice((x ?? '').indexOf('{')))
  expect(js(kontext[0]).rueckmeldungen).toEqual([{ block: 'Entscheidung zu treffen', nr: 1, punkt: 'Pane automatisch öffnen?', antwort: 'ja' }])
  expect(js(kontext[0]).offen).toContainEqual({ block: 'ToDo AI', nr: 1, punkt: 'Style anpassen' })
  await $.prompt.submit({ text: 'nochmal', wait: false } as Parameters<typeof $.prompt.submit>[0])
  expect(js(kontext[1]).rueckmeldungen).toEqual([])
  expect(js(kontext[1]).offen).toContainEqual({ block: 'Entscheidung zu treffen', nr: 1, punkt: 'Pane automatisch öffnen?', rueckmeldung_schon_gesendet: true })
  await ui.unmount()
})

test('Leitstand: kein Pane, Modus als Datei, Rückmeldungen aus der Fensterdatei', async ($, on) => {
  const RUECK = '/h/.claude/leitstand/abc12345-77d0.rueck.json'
  const dateien = new Map<string, string>([
    [PFAD, NOTIZ],
    ['/h/.claude/leitstand', ''],
    ['/h/.claude/leitstand/abc12345-77d0.zeigt', ''],
    [RUECK, JSON.stringify({ haken: { '2:weg': 'an', '1:pane automatisch öffnen?': 'an' }, antworten: { '1:pane automatisch öffnen?': 'ja' } })],
  ])
  on('command.register', () => ({ value: { command: 'pane' } }))
  let geoeffnet = 0
  on('ui.open', () => {
    geoeffnet++
    return { value: { isPlaced: true } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('env.get', (_, e) => ({ value: e.name === 'HOME' ? '/h' : undefined }))
  on('session.id', () => ({ value: 'abc12345-77d0' }))
  on('clock.now', () => ({ value: 1000 }))
  on('clock.every', () => new Promise(() => undefined))
  on('fs.exists', (_, e) => ({ value: dateien.has(e.path) }))
  on('fs.write', (_, e) => {
    dateien.set(e.path, e.text)
    return { value: undefined }
  })
  on('fs.stat', () => ({ value: { kind: 'file', size: 0, mtimeMs: 900, isLink: false } }))
  on('fs.read', (_, e) => ({ value: dateien.get(e.path) ?? '' }))
  on('state.get', (_, e, next) => {
    const r = e as { plugin: string; key: string }
    return r.plugin === 'engine' ? { value: { value: 'plan', version: 1 } } : next(e)
  })
  const kontext: string[] = []
  on('prompt.submit', (_, e) => {
    kontext.push(...(e.context ?? []))
    return { text: e.text }
  })

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  expect(geoeffnet).toBe(0)
  expect(dateien.get('/h/.claude/leitstand/abc12345-77d0.modus')).toBe('plan')
  await $.prompt.submit({ text: 'weiter', wait: false } as Parameters<typeof $.prompt.submit>[0])
  // In The Orchestrator geht nichts unsichtbar mit, die Fensterdatei bleibt unverändert.
  expect(kontext).toEqual([])
  expect(JSON.parse(dateien.get(RUECK) ?? '{}').haken['1:pane automatisch öffnen?']).toBe('an')
})

test('befehlGilt: Befehle aus der App gelten 30 s, Zeitstempel vor Dateizeit', () => {
  const jetzt = 1_796_000_000_000
  const TAG = 86_400_000
  expect(BEFEHL_FRIST).toBe(30000)
  // Mit Zeitstempel zählt nur er.
  expect(befehlGilt({ zeit: jetzt - 1000 }, jetzt - 1000, jetzt)).toBe(true)
  expect(befehlGilt({ zeit: jetzt - 30000 }, jetzt, jetzt)).toBe(true)
  expect(befehlGilt({ zeit: jetzt - 30001 }, jetzt, jetzt)).toBe(false)
  expect(befehlGilt({ zeit: jetzt - 2 * TAG }, jetzt, jetzt)).toBe(false)
  expect(befehlGilt({ zeit: jetzt - 5000 }, jetzt - 2 * TAG, jetzt)).toBe(true)
  expect(befehlGilt({ zeit: jetzt + 60000 }, jetzt, jetzt)).toBe(false)
  // Alte Dateien ohne Zeitstempel (oder mit kaputtem): nach der Dateizeit.
  expect(befehlGilt({ befehle: [{ command: 'rename', args: 'x' }] }, jetzt - 10000, jetzt)).toBe(true)
  expect(befehlGilt({ befehle: [{ command: 'rename', args: 'x' }] }, jetzt - 2 * TAG, jetzt)).toBe(false)
  expect(befehlGilt({ zeit: String(jetzt) }, jetzt - 60000, jetzt)).toBe(false)
  expect(befehlGilt({ zeit: Number.NaN }, jetzt - 1000, jetzt)).toBe(true)
})

// Rückfragen: Freigaben, Auswahlfragen und Plan-Freigaben in The Orchestrator.
const L = '/h/.claude/leitstand/abc12345-77d0'
const FRAGEN = [
  {
    question: 'Welche Datenbank nehmen wir?',
    header: 'Datenbank',
    options: [
      { label: 'SQLite', description: 'Eine Datei, kein Server' },
      { label: 'Postgres', description: 'Eigener Server' },
    ],
    multiSelect: false,
  },
  {
    question: 'Welche Sprachen zuerst?',
    header: 'Sprachen',
    options: [
      { label: 'Deutsch', description: '' },
      { label: 'Englisch', description: '' },
      { label: 'Französisch', description: '' },
    ],
    multiSelect: true,
  },
]

// Engine-Ersatz für die Rückfragen: Dateien im Speicher, Uhr, die bei jeder Pause weiterläuft,
// und eine App, die die Frage-Datei liest und antwortet (app = null: sie antwortet nie).
const umgebung = (
  on: On,
  o: { zeigt: boolean; app: ((f: Frage) => Omit<Antwort, 'id'> | null) | null; schritt?: number; lebt?: boolean; nachPause?: () => void },
) => {
  const dateien = new Map<string, { text: string; mtimeMs: number }>()
  const st = { uhr: 1000, pausen: 0, fragen: [] as Frage[], modus: 'default', dateien }
  const setzen = (p: string, text: string) => dateien.set(p, { text, mtimeMs: st.uhr })
  setzen('/h/.claude/leitstand', '')
  if (o.zeigt) setzen(`${L}.zeigt`, '')
  on('env.get', (_, e) => ({ value: e.name === 'HOME' ? '/h' : undefined }))
  on('session.id', () => ({ value: 'abc12345-77d0' }))
  on('clock.now', () => ({ value: st.uhr }))
  on('clock.sleep', () => ({ value: undefined }))
  on('fs.exists', (_, e) => ({ value: dateien.has(e.path) }))
  on('fs.read', (_, e) => ({ value: dateien.get(e.path)?.text ?? '' }))
  on('fs.write', (_, e) => {
    setzen(e.path, e.text)
    if (e.path === `${L}.frage.json`) st.fragen.push(JSON.parse(e.text) as Frage)
    return { value: undefined }
  })
  on('fs.remove', (_, e) => {
    dateien.delete(e.path)
    return { value: undefined }
  })
  on('fs.stat', (_, e) => ({ value: { kind: 'file', size: 0, mtimeMs: dateien.get(e.path)?.mtimeMs ?? 0, isLink: false } }))
  on('state.get', (_, e, next) => {
    const r = e as { plugin: string; key: string }
    return r.plugin === 'engine' ? { value: { value: st.modus, version: 1 } } : next(e)
  })
  on('process.run', () => {
    st.pausen++
    st.uhr += o.schritt ?? 2000
    // Lebenszeichen der App: sie läuft, zeigt die Session aber nicht (Übersicht offen).
    if (o.lebt) setzen('/h/.claude/leitstand/app.lebt', '')
    const f = dateien.get(`${L}.frage.json`)
    if (f && o.app && !dateien.has(`${L}.antwort.json`)) {
      const frage = JSON.parse(f.text) as Frage
      const a = o.app(frage)
      if (a) setzen(`${L}.antwort.json`, JSON.stringify({ id: frage.id, ...a }))
    }
    o.nachPause?.()
    return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  return st
}

test('Rückfrage: Beschreibung, Optionen, Entscheidung', () => {
  expect(kurzbeschreibung('Bash', { command: 'npm test', description: 'Tests laufen lassen' })).toEqual({
    beschreibung: 'npm test',
    details: 'Tests laufen lassen',
  })
  expect(kurzbeschreibung('Edit', { file_path: '/p/a.ts', old_string: 'x', new_string: 'y' }).beschreibung).toBe('/p/a.ts')
  expect(kurzbeschreibung('Grep', { pattern: 'TODO', path: 'src' }).beschreibung).toBe('TODO  in  src')
  expect(kurzbeschreibung('mcp__x__y', { a: 1 }).beschreibung).toBe('{"a":1}')

  const f = freigabeFrage('Bash', { command: 'npm test' }, 'Subagent')
  expect(f.art).toBe('freigabe')
  expect(f.agent).toBe('Subagent')
  expect(f.optionen).toEqual([
    { id: 'erlauben', label: 'Erlauben' },
    { id: 'ablehnen', label: 'Ablehnen' },
  ])

  expect(entscheiden({ id: 'a', wahl: 'erlauben' })).toEqual({ decision: 'allow' })
  expect(entscheiden({ id: 'a', wahl: 'ablehnen' })).toEqual({ decision: 'deny', reason: ABGELEHNT })
  expect(entscheiden({ id: 'a', wahl: 'ablehnen', text: 'lieber yarn' })).toEqual({ decision: 'deny', reason: 'Der Nutzer hat den Aufruf abgelehnt: lieber yarn' })
  // Nie ein stilles allow: alles Unbekannte lässt das Verdikt der Engine stehen.
  expect(entscheiden(null)).toBeNull()
  expect(entscheiden({ id: 'a', terminal: true, wahl: 'erlauben' })).toBeNull()
  expect(entscheiden({ id: 'a', wahl: 'immer' })).toBeNull()

  const q = auswahlFrage(FRAGEN)
  expect(q?.fragen.map(x => [x.kopf, x.mehrfach, x.optionen.length])).toEqual([
    ['Datenbank', false, 2],
    ['Sprachen', true, 3],
  ])
  expect(auswahlFrage([{ header: 'ohne Frage' }])).toBeNull()
  expect(auswahlAntworten({ id: 'a', antworten: { 'Welche Datenbank nehmen wir?': 'SQLite', fremd: 'x', 'Welche Sprachen zuerst?': ' ' } }, q!)).toEqual({
    'Welche Datenbank nehmen wir?': 'SQLite',
  })
  expect(auswahlAntworten({ id: 'a', antworten: {} }, q!)).toBeNull()
  expect(planAbgelehnt('kleiner schneiden')).toBe('Der Nutzer hat den Plan nicht freigegeben und will weiter planen. Rückmeldung: kleiner schneiden')
})

// Engine unter dem Hook: ihr Verdikt (core fragt), der Dialog (im Test der PermissionRequest) und der Lauf des Werkzeugs.
const engine = (on: On, decision: 'allow' | 'ask' | 'deny' = 'ask') => {
  const e = { decision, dialog: 0, lauf: 0 }
  on('tool.check', () => ({ decision: e.decision }))
  on('classic.PermissionRequest', () => {
    e.dialog++
    return {}
  })
  on('tool.run', () => {
    e.lauf++
    return { result: 'gelaufen' } as never
  })
  return e
}

test('Freigabe: nur das ask der Engine wird zur Karte, Klick erlaubt', async ($, on) => {
  const st = umgebung(on, { zeigt: true, app: () => ({ wahl: 'erlauben' }) })
  // Eine liegengebliebene Antwort auf eine andere Frage zählt nicht.
  st.dateien.set(`${L}.antwort.json`, { text: JSON.stringify({ id: 'alt', wahl: 'ablehnen' }), mtimeMs: 1 })
  const en = engine(on)
  const r = await $.tool.call({ tool: 'Bash', command: 'npm test', description: 'Tests' })
  expect(r.result).toBe('gelaufen')
  expect(en.lauf).toBe(1)
  expect(en.dialog).toBe(0)
  expect(st.fragen).toHaveLength(1)
  const f = st.fragen[0]!
  expect(f).toMatchObject({ version: 1, art: 'freigabe', werkzeug: 'Bash', beschreibung: 'npm test', details: 'Tests', fragen: [] })
  expect(f.id).toMatch(/^abc12345-/)
  expect(f.optionen.map(o => o.id)).toEqual(['erlauben', 'ablehnen'])
  // Danach ist aufgeräumt.
  expect(st.dateien.has(`${L}.frage.json`)).toBe(false)
  expect(st.dateien.has(`${L}.antwort.json`)).toBe(false)

  // allow und deny der Engine bleiben unverändert, ohne Karte.
  en.decision = 'allow'
  await $.tool.call({ tool: 'Bash', command: 'ls' })
  expect(en.lauf).toBe(2)
  en.decision = 'deny'
  expect((await $.tool.call({ tool: 'Bash', command: 'rm -rf /' })).isError).toBe(true)
  expect(en.lauf).toBe(2)
  expect(st.fragen).toHaveLength(1)
})

test('Freigabe: Ablehnen in der App, Modus auto und plan greifen nicht vor', async ($, on) => {
  const st = umgebung(on, { zeigt: true, app: () => ({ wahl: 'ablehnen', text: 'lieber yarn' }) })
  const en = engine(on)
  const r = await $.tool.call({ tool: 'Bash', command: 'npm test' })
  expect(r.isError).toBe(true)
  expect(r.text).toContain('Der Nutzer hat den Aufruf abgelehnt: lieber yarn')
  expect(en.lauf).toBe(0)
  expect(st.fragen).toHaveLength(1)

  for (const m of ['auto', 'plan', 'dontAsk']) {
    st.modus = m
    await $.tool.call({ tool: 'Bash', command: 'npm test' })
  }
  expect(st.fragen).toHaveLength(1)
  expect(en.dialog).toBe(3)
})

test('Freigabe: ohne Leitstand, im Terminal, App weg und Zeitlimit = normaler Dialog', async ($, on) => {
  const app: { wahl: ((f: Frage) => Omit<Antwort, 'id'> | null) | null } = { wahl: null }
  const st = umgebung(on, { zeigt: false, app: f => app.wahl?.(f) ?? null, schritt: 60000 })
  const en = engine(on)
  const frage = () => $.tool.call({ tool: 'Write', file_path: '/p/neu.txt', content: 'x' })

  // Die App zeigt die Session nicht: keine Datei, gleich der Dialog.
  await frage()
  expect(en.dialog).toBe(1)
  expect(st.fragen).toHaveLength(0)

  // „Im Terminal“ in der App.
  st.dateien.set(`${L}.zeigt`, { text: '', mtimeMs: st.uhr })
  app.wahl = () => ({ terminal: true })
  await frage()
  expect(en.dialog).toBe(2)
  expect(st.fragen).toHaveLength(1)

  // Die App antwortet nicht und zeigt die Session nicht mehr: nach 2 Minuten ohne Marke der Dialog.
  app.wahl = null
  st.dateien.set(`${L}.zeigt`, { text: '', mtimeMs: st.uhr })
  await frage()
  expect(en.dialog).toBe(3)
  expect(en.lauf).toBe(0)
  expect(st.dateien.has(`${L}.frage.json`)).toBe(false)
})

test('Freigabe: Übersicht offen hält die Frage, Zeitlimit 15 Minuten', async ($, on) => {
  const st = umgebung(on, { zeigt: true, app: null, schritt: 60000, lebt: true })
  const en = engine(on)
  await $.tool.call({ tool: 'Bash', command: 'rm -rf build' })
  expect(en.dialog).toBe(1)
  expect(en.lauf).toBe(0)
  expect(st.pausen).toBeGreaterThanOrEqual(15)
  expect(st.pausen).toBeLessThanOrEqual(17)
  // Die Frage-Datei wurde zwischendurch aufgefrischt und am Ende entfernt.
  expect(st.fragen.length).toBeGreaterThan(1)
  expect(st.dateien.has(`${L}.frage.json`)).toBe(false)
})

test('Auswahlfrage: Antworten aus der App ersetzen den Dialog', async ($, on) => {
  const st = umgebung(on, {
    zeigt: true,
    app: f => ({ antworten: { [f.fragen[0]!.frage]: 'Postgres', [f.fragen[1]!.frage]: 'Deutsch, Englisch' } }),
  })
  let engine = 0
  on('tool.call', () => {
    engine++
    return { result: { questions: [], answers: {} } } as never
  })
  const r = await $.tool.call({ tool: 'AskUserQuestion', questions: FRAGEN })
  expect(engine).toBe(0)
  expect(r.result).toEqual({
    questions: FRAGEN,
    answers: { 'Welche Datenbank nehmen wir?': 'Postgres', 'Welche Sprachen zuerst?': 'Deutsch, Englisch' },
  })
  const f = st.fragen[0]!
  expect(f.art).toBe('auswahl')
  expect(f.fragen[1]).toEqual({
    frage: 'Welche Sprachen zuerst?',
    kopf: 'Sprachen',
    optionen: [
      { label: 'Deutsch', beschreibung: '' },
      { label: 'Englisch', beschreibung: '' },
      { label: 'Französisch', beschreibung: '' },
    ],
    mehrfach: true,
  })

  // Ohne Leitstand geht die Frage unverändert an die Engine.
  st.dateien.delete(`${L}.zeigt`)
  await $.tool.call({ tool: 'AskUserQuestion', questions: FRAGEN })
  expect(engine).toBe(1)
})

test('Plan: Freigabe wartet auf den Modus, Weiter planen lehnt mit Rückmeldung ab', async ($, on) => {
  const PLAN = '/h/.claude/plans/beispiel.md'
  const app: { a: Omit<Antwort, 'id'>; um: number } = { a: { wahl: 'auto' }, um: 0 }
  const st = umgebung(on, {
    zeigt: true,
    app: () => {
      app.um = st.pausen
      return app.a
    },
    // The Orchestrator schaltet nach der Antwort per Shift+Tab: hier zwei Pausen später.
    nachPause: () => {
      if (app.um && st.pausen >= app.um + 2 && st.modus === 'plan') st.modus = 'acceptEdits'
    },
  })
  st.modus = 'plan'
  st.dateien.set(PLAN, { text: '# Plan\n1. Schema anlegen\n2. Tests', mtimeMs: 1 })
  let engine = 0
  on('tool.call', () => {
    engine++
    return { deny: 'Engine' }
  })
  // Die Engine setzt die Plan-Datei in die Eingabe, den Text liest der Mod aus der Datei.
  const r = await $.tool.call({ tool: 'ExitPlanMode', planFilePath: PLAN } as { tool: 'ExitPlanMode' })
  expect(engine).toBe(0)
  expect(st.modus).toBe('acceptEdits')
  expect(r.result).toEqual({ plan: '# Plan\n1. Schema anlegen\n2. Tests', isAgent: false, filePath: PLAN })
  expect(st.fragen[0]).toMatchObject({ art: 'plan', werkzeug: 'ExitPlanMode', beschreibung: PLAN, details: '# Plan\n1. Schema anlegen\n2. Tests' })
  expect(st.fragen[0]!.optionen).toEqual([
    { id: 'auto', label: 'Ja, Edits automatisch', modus: 'acceptEdits' },
    { id: 'einzeln', label: 'Ja, Edits einzeln', modus: 'default' },
    { id: 'planen', label: 'Weiter planen', text: true },
  ])

  expect(st.pausen).toBe(app.um + 2)

  st.modus = 'plan'
  app.um = 0
  app.a = { wahl: 'planen', text: 'Erst die Tests' }
  const r2 = await $.tool.call({ tool: 'ExitPlanMode', planFilePath: PLAN } as { tool: 'ExitPlanMode' })
  expect(r2.deny).toBe('Der Nutzer hat den Plan nicht freigegeben und will weiter planen. Rückmeldung: Erst die Tests')
  expect(engine).toBe(0)
})
