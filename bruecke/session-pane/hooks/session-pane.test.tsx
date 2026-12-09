import { expect, test } from 'claude-code/testing'
import { abschnitte, anhang, bestaetigung, dauer, lesen } from './logik'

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
  expect(JSON.parse(kontext[0]!.slice(kontext[0]!.indexOf('{'))).rueckmeldungen).toEqual([
    { block: 'Entscheidung zu treffen', nr: 1, punkt: 'Pane automatisch öffnen?', antwort: 'ja' },
  ])
  expect(JSON.parse(dateien.get(RUECK) ?? '{}')).toEqual({
    haken: { '1:pane automatisch öffnen?': 'gesendet' },
    antworten: { '1:pane automatisch öffnen?': 'ja' },
  })
})
