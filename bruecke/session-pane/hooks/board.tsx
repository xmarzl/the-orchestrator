import type { ClientModule, ClientSurface } from 'claude-code'

// Session-Pane als ein Client: Kopfzeile, 6 farbige Blöcke mit Checkboxen, Zeitblöcke unten.
// Klick auf einen Punkt hakt ihn ab und öffnet das Antwortfeld. Jede Änderung geht per post an die Hooks.
// Ohne Importe: die Hooks liefern fertig gelesene Blöcke als props.

type Punkt = { k: string; t: string; d: string[] }
type Block = { c: string; titel: string; punkte: Punkt[] }
type Haken = Record<string, 'an' | 'gesendet'>
type Antworten = Record<string, string>
type Props = {
  id: string
  modus: string
  bloecke: Block[]
  frei: string[]
  zeit: { start: string; ende: string; aktiv: string; claude: string }
  haken: Haken
  antworten: Antworten
  runde: number // steigt, wenn die Hooks Haken oder Antworten ändern (Senden, Datei)
  rad: number // Summe der Mausrad-Ticks
}
type State = {
  top: number
  wahl: string | null // Punkt mit offenem Antwortfeld
  cur: number
  haken: Haken
  antworten: Antworten
  runde: number
  rad: number
  kopiert: boolean
}

type Teil = { t: string; bg: string; fg: string; b?: true }
type Reihe = { teile: Teil[]; k?: string; cursor?: true }

const SCHWARZ = '#000000'
const WEISS = '#ffffff'
// Farben der 6 Blöcke: Hintergrund, Schrift, matte Schrift für Gesendetes.
const FARBE: Record<string, { bg: string; fg: string; matt: string }> = {
  '4': { bg: '#ee6f66', fg: SCHWARZ, matt: '#7a2f2a' },
  '1': { bg: '#3b5ba5', fg: WEISS, matt: '#a9b8dc' },
  '6': { bg: '#f7dc65', fg: SCHWARZ, matt: '#857424' },
  '2': { bg: '#62c466', fg: SCHWARZ, matt: '#2c6a2f' },
  '5': { bg: '#8b7fe8', fg: SCHWARZ, matt: '#3f3789' },
  '3': { bg: '#c9d9f9', fg: SCHWARZ, matt: '#66758f' },
}
const MODUS: Record<string, string> = {
  bypassPermissions: 'Bypass',
  acceptEdits: 'Edits frei',
  default: 'Nachfragen',
  plan: 'Plan',
  auto: 'Auto',
  dontAsk: 'Nie fragen',
}
const SONDER = new Set([
  'up', 'down', 'left', 'right', 'return', 'enter', 'tab', 'backspace', 'delete',
  'pageup', 'pagedown', 'home', 'end', 'escape', 'insert', 'space',
])
// Zeitblöcke: ab 56 Spalten 4 nebeneinander (2 Zeilen), darunter 4 untereinander.
const fussZeilen = (w: number) => (w >= 56 ? 2 : 4)
const KOPF = 1

const breite = (s: ClientSurface<State>) => Math.max(20, s.columns || 40)
const hoehe = (s: ClientSurface<State>) => Math.max(KOPF + 5, s.rows || 20)
const sauber = (t: string) => t.replace(/[\u0000-\u001f\u007f-\u009f]/g, '')

// Umbruch an Wortgrenzen, überlange Wörter hart.
const umbruch = (text: string, w: number): string[] => {
  const n = Math.max(4, w)
  const out: string[] = []
  let z = ''
  for (const wort of text.split(' ')) {
    let rest = wort
    while (rest.length > n) {
      if (z) out.push(z)
      z = ''
      out.push(rest.slice(0, n))
      rest = rest.slice(n)
    }
    if (z === '') z = rest
    else if (z.length + 1 + rest.length <= n) z += ' ' + rest
    else {
      out.push(z)
      z = rest
    }
  }
  out.push(z)
  return out
}

const voll = (t: string, w: number) => (t.length >= w ? t.slice(0, w) : t + ' '.repeat(w - t.length))

// Antwortfeld: harter Umbruch, damit Cursor und Spalte einfach bleiben.
const feld = (text: string, w: number, cur: number | null, k: string): Reihe[] => {
  const n = Math.max(4, w - 5)
  const bg = cur === null ? '#dddddd' : WEISS
  const zeilen: string[] = []
  for (let i = 0; i < text.length; i += n) zeilen.push(text.slice(i, i + n))
  if (zeilen.length === 0 || (cur !== null && cur === text.length && text.length % n === 0)) zeilen.push('')
  const cz = cur === null ? -1 : Math.min(zeilen.length - 1, Math.floor(cur / n))
  return zeilen.map((z, i) => {
    const vor = i === 0 ? '   > ' : '     '
    if (i !== cz || cur === null) return { k, teile: [{ t: voll(vor + z, w), bg, fg: SCHWARZ }] }
    const sp = cur - i * n
    return {
      k,
      cursor: true as const,
      teile: [
        { t: vor + z.slice(0, sp), bg, fg: SCHWARZ },
        { t: z.charAt(sp) || ' ', bg: SCHWARZ, fg: WEISS },
        { t: voll(z.slice(sp + 1), Math.max(0, w - vor.length - sp - 1)), bg, fg: SCHWARZ },
      ],
    }
  })
}

// Alle Reihen des scrollbaren Teils.
const reihen = (p: Props, st: State, w: number, fokus: boolean): Reihe[] => {
  const out: Reihe[] = []
  for (const b of p.bloecke) {
    const f = FARBE[b.c] ?? { bg: '#555555', fg: WEISS, matt: '#aaaaaa' }
    const zahl = b.punkte.length ? ` (${b.punkte.length})` : ''
    out.push({ teile: [{ t: voll(` ${b.titel}${zahl}`, w), bg: f.bg, fg: f.fg, b: true }] })
    for (const pk of b.punkte) {
      const stand = st.haken[pk.k]
      const fg = stand === 'gesendet' ? f.matt : f.fg
      const kasten = stand ? '[x] ' : '[ ] '
      umbruch(pk.t, w - 6).forEach((z, i) =>
        out.push({ k: pk.k, teile: [{ t: voll(` ${i === 0 ? kasten : '    '}${z}`, w), bg: f.bg, fg }] }),
      )
      for (const d of pk.d)
        for (const z of umbruch(d, w - 8)) out.push({ k: pk.k, teile: [{ t: voll(`       ${z}`, w), bg: f.bg, fg }] })
      const a = st.antworten[pk.k] ?? ''
      const offen = st.wahl === pk.k
      if (offen || a !== '') out.push(...feld(a, w, offen && fokus ? st.cur : offen ? Math.min(st.cur, a.length) : null, pk.k))
    }
  }
  if (p.frei.length) {
    out.push({ teile: [{ t: voll(' Notizen', w), bg: '#555555', fg: WEISS, b: true }] })
    for (const zl of p.frei)
      for (const z of umbruch(zl, w - 2)) out.push({ teile: [{ t: voll(` ${z}`, w), bg: '#262626', fg: WEISS }] })
  }
  return out
}

const koerper = (s: ClientSurface<State>) => hoehe(s) - KOPF - fussZeilen(breite(s))

// Fenster so schieben, dass die Cursor-Reihe sichtbar ist, und an den Inhalt klemmen.
const sichtbar = (st: State, r: Reihe[], h: number): State => {
  let top = st.top
  const c = r.findIndex(x => x.cursor)
  if (c >= 0) {
    if (c < top) top = c
    if (c >= top + h) top = c - h + 1
  }
  return { ...st, top: Math.max(0, Math.min(top, Math.max(0, r.length - h))) }
}

let letzte: Props | undefined

const idText = (p: Props, st: State) => (st.kopiert ? ' kopiert ' : ` ${p.id} `)

const tasten = (surface: ClientSurface<State>) =>
  surface.onKey(k => {
    const st = surface.state
    const p = letzte
    if (!st || !p) return
    const w = breite(surface)
    const h = koerper(surface)
    const fertig = (neu: State) => surface.setState(sichtbar(neu, reihen(p, neu, w, true), h))
    const rollen = { up: -1, down: 1, pageup: -h, pagedown: h }[k.key]
    if (st.wahl === null || k.key === 'pageup' || k.key === 'pagedown') {
      if (rollen !== undefined) fertig({ ...st, top: st.top + rollen, kopiert: false })
      return
    }
    const key = st.wahl
    let text = st.antworten[key] ?? ''
    let cur = Math.min(st.cur, text.length)
    let wahl: string | null = key
    const n = Math.max(4, w - 5)
    const weg = (von: number, bis: number) => {
      text = text.slice(0, von) + text.slice(bis)
      cur = von
    }
    const ein = (t: string) => {
      text = text.slice(0, cur) + t + text.slice(cur)
      cur += t.length
    }
    const wortL = () => {
      let i = cur
      while (i > 0 && text.charAt(i - 1) === ' ') i--
      while (i > 0 && text.charAt(i - 1) !== ' ') i--
      return i
    }
    if ((k.key === 'backspace' && (k.meta || k.ctrl)) || (k.ctrl && k.key === 'w')) weg(wortL(), cur)
    else if (k.ctrl && k.key === 'u') weg(0, cur)
    else
      switch (k.key) {
        case 'left':
          cur = Math.max(0, cur - 1)
          break
        case 'right':
          cur = Math.min(text.length, cur + 1)
          break
        case 'up':
          cur = Math.max(0, cur - n)
          break
        case 'down':
          cur = Math.min(text.length, cur + n)
          break
        case 'home':
          cur = 0
          break
        case 'end':
          cur = text.length
          break
        case 'return':
        case 'enter':
          wahl = null // Antwort fertig, Feld bleibt mit Text stehen
          break
        case 'backspace':
          weg(Math.max(0, cur - 1), cur)
          break
        case 'delete':
          weg(cur, Math.min(text.length, cur + 1))
          break
        case 'space':
          ein(' ')
          break
        case 'tab':
          break
        default:
          if (k.ctrl || k.meta || SONDER.has(k.key) || /^f\d+$/.test(k.key)) return
          if (sauber(k.key) !== k.key) return
          ein(k.key)
      }
    const antworten = { ...st.antworten, [key]: text }
    fertig({ ...st, antworten, cur, wahl, kopiert: false })
    if (text !== (st.antworten[key] ?? '')) surface.post({ antworten })
  })

const maus = (surface: ClientSurface<State>) =>
  surface.onPointer(e => {
    if (e.type !== 'down') return
    if (e.button !== undefined && e.button !== 'left') return
    const st = surface.state
    const p = letzte
    if (!st || !p) return
    const w = breite(surface)
    const h = koerper(surface)
    const y = Math.floor(e.y)
    if (y < KOPF) {
      // Klick auf die Session-ID kopiert die volle ID.
      if (Math.floor(e.x) < idText(p, st).length) {
        surface.setState({ ...st, kopiert: true })
        surface.post({ kopie: 'id' })
      }
      return
    }
    if (y >= KOPF + h) return
    const r = reihen(p, st, w, true)
    const k = r[st.top + y - KOPF]?.k
    if (k === undefined) {
      if (st.wahl !== null) surface.setState({ ...st, wahl: null, kopiert: false })
      return
    }
    const haken = { ...st.haken }
    let wahl: string | null = k
    if (st.wahl === k) {
      // Zweiter Klick auf den offenen Punkt nimmt den Haken zurück.
      delete haken[k]
      wahl = null
    } else haken[k] = 'an'
    const neu = { ...st, haken, wahl, cur: (st.antworten[k] ?? '').length, kopiert: false }
    surface.setState(sichtbar(neu, reihen(p, neu, w, true), h))
    surface.post({ haken })
  })

const Board: ClientModule<Props, State> = (props, surface) => {
  const { Box, Text } = surface.elements
  letzte = props
  let st = surface.state
  if (!st) {
    tasten(surface)
    maus(surface)
    st = {
      top: 0, wahl: null, cur: 0, haken: props.haken, antworten: props.antworten,
      runde: props.runde, rad: props.rad, kopiert: false,
    }
    surface.setState(st)
  } else if (props.runde !== st.runde) {
    // Die Hooks haben Haken oder Antworten geändert (gesendet, Punkt aus der Datei entfernt).
    const wahl = st.wahl !== null && props.haken[st.wahl] === 'an' ? st.wahl : null
    st = { ...st, haken: props.haken, antworten: props.antworten, runde: props.runde, wahl }
    surface.setState(st)
  }
  const w = breite(surface)
  const hk = koerper(surface)
  const r = reihen(props, st, w, true)
  if (props.rad !== st.rad) {
    const max = Math.max(0, r.length - hk)
    st = { ...st, top: Math.max(0, Math.min(max, st.top + props.rad - st.rad)), rad: props.rad }
    surface.setState(st)
  }
  const s = st
  const sicht = r.slice(s.top, s.top + hk)
  const leer = Math.max(0, hk - sicht.length)

  const idT = idText(props, s)
  const mod = ` ${MODUS[props.modus] ?? props.modus} `
  const bypass = props.modus === 'bypassPermissions'
  const sp = Math.floor(w / 4)
  const zellen: [string, string][] = [
    ['Start', props.zeit.start],
    ['Ende', props.zeit.ende],
    ['Aktiv', props.zeit.aktiv],
    ['Claude', props.zeit.claude],
  ]
  const fuss = (i: 0 | 1) =>
    zellen.map((z, n) => voll(` ${z[i]}`, n === 3 ? w - 3 * sp : sp)).join('')

  const zeile = (x: Reihe) => (
    <Box flexDirection="row">
      {x.teile.map(t => (
        <Text color={t.fg} backgroundColor={t.bg} wrap="truncate-end" {...(t.b && { bold: true })}>
          {sauber(t.t) || ' '}
        </Text>
      ))}
    </Box>
  )

  return (
    <Box flexDirection="column" width="100%" height="100%">
      <Box flexDirection="row">
        <Text color={SCHWARZ} backgroundColor={WEISS} bold>
          {idT}
        </Text>
        <Text color={bypass ? WEISS : SCHWARZ} backgroundColor={bypass ? '#c0261b' : '#c9d9f9'} bold>
          {mod}
        </Text>
        <Text color={WEISS} backgroundColor={SCHWARZ}>
          {voll('', Math.max(1, w - idT.length - mod.length))}
        </Text>
      </Box>
      {sicht.map(zeile)}
      {Array.from({ length: leer }, () => (
        <Text color={WEISS}> </Text>
      ))}
      {fussZeilen(w) === 2 ? (
        <Box flexDirection="column">
          <Text color={SCHWARZ} backgroundColor="#c9d9f9" bold wrap="truncate-end">
            {fuss(0)}
          </Text>
          <Text color={SCHWARZ} backgroundColor={WEISS} wrap="truncate-end">
            {fuss(1)}
          </Text>
        </Box>
      ) : (
        <Box flexDirection="column">
          {zellen.map(z => (
            <Box flexDirection="row">
              <Text color={SCHWARZ} backgroundColor="#c9d9f9" bold>
                {voll(` ${z[0]}`, 8)}
              </Text>
              <Text color={SCHWARZ} backgroundColor={WEISS} wrap="truncate-end">
                {voll(` ${z[1]}`, w - 8)}
              </Text>
            </Box>
          ))}
        </Box>
      )}
    </Box>
  )
}

export default Board
