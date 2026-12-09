import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'
import type { Antworten, Haken, Zeit } from '../types'
import { abschnitte, anhang, bestaetigung, dauer, gesendet, lesen, ohneSteuer, stutzen, wann } from './logik'

// Session-Pane: zeigt die 6 Blöcke aus ~/.claude/notizen/<session-id>.md als klickbare Felder.
// Claude schreibt die Datei (Regeln im Output-Style), der Nutzer hakt ab und antwortet im Pane.
// Beim nächsten Prompt gehen Rückmeldungen und offene Punkte als Kontext mit (prompt.submit).

const PANE = 'session-pane'
const TITEL = 'Session'

const offen = atom({ plugin: 'session-pane', key: 'offen' } as const, false, { shape: 'offen-1' })
const datei = atom({ plugin: 'session-pane', key: 'datei' } as const, '', { shape: 'datei-1' })
const text = atom({ plugin: 'session-pane', key: 'text' } as const, '', { shape: 'text-1' })
// Steigt, wenn die Hooks Haken oder Antworten ändern: das Pane übernimmt sie dann.
const runde = atom({ plugin: 'session-pane', key: 'runde' } as const, 0, { shape: 'runde-1' })
// Summe aller Mausrad-Ticks über dem Pane.
const rad = atom({ plugin: 'session-pane', key: 'rad' } as const, 0, { shape: 'rad-1' })
// Das Pane wurde in dieser Session von Hand geschlossen: nach einem Reload nicht neu öffnen.
const zu = atom({ plugin: 'session-pane', key: 'zu' } as const, false, { shape: 'zu-1' })
const haken = atom({ plugin: 'session-pane', key: 'haken' } as const, {} as Haken, { shape: 'haken-1' })
const antworten = atom({ plugin: 'session-pane', key: 'antworten' } as const, {} as Antworten, { shape: 'antworten-1' })
const LEER: Zeit = { start: '-', ende: '-', aktiv: '00:00:00', claude: '00:00:00' }
const zeit = atom({ plugin: 'session-pane', key: 'zeit' } as const, LEER, { shape: 'zeit-1' })
const kopf = atom({ plugin: 'session-pane', key: 'kopf' } as const, { id: '', modus: '' }, { shape: 'kopf-1' })

let timer: { cancel: () => void } | undefined
let mtime = 0 // mtime der Notizdatei beim letzten Lesen
let aktivMs = -1 // Fokuszeit dieser Session, -1 = noch nicht geladen
let aktivGespeichert = 0
let takt = 0
let zuletztTick = 0

const home = async ($: EngineInterface) => (await $.env.get('HOME')) ?? ''

// Leitstand (eigenes Terminal-Programm): zeigt er diese Session, legt er alle paar Sekunden die Marke
// ~/.claude/leitstand/<session-id>.zeigt neu an. Dann ist der Mod nur Brücke:
// kein Pane, Rückmeldungen aus <session-id>.rueck.json. Den Modus meldet er immer.
const bruecke = async ($: EngineInterface, endung: string) =>
  `${await home($)}/.claude/leitstand/${await $.session.id()}.${endung}`
const imLeitstand = async ($: EngineInterface) => {
  if (await $.env.get('LEITSTAND_FENSTER')) return true
  const p = await bruecke($, 'zeigt')
  if (!(await $.fs.exists(p))) return false
  return (await $.clock.now()) - (await $.fs.stat(p)).mtimeMs < 120000
}
// Läuft die Session als Kind eines Orchestrator-Fensters, meldet sie ihm ihre ID (auch ohne Session-Namen).
let fensterGemeldet = ''
const fensterMelden = async ($: EngineInterface) => {
  const f = ((await $.env.get('LEITSTAND_FENSTER')) ?? '').replace(/[^a-zA-Z0-9-]/g, '')
  const id = await $.session.id()
  if (!f || id === fensterGemeldet) return
  fensterGemeldet = id
  await $.fs.write(`${await home($)}/.claude/leitstand/fenster-${f}.session`, id)
}
// Dropdowns in der Kopfleiste von The Orchestrator: die App legt <session-id>.befehl.json ab,
// der Mod führt die Slash-Befehle aus (Modell, Effort), ohne die Eingabezeile anzufassen.
const befehleAusfuehren = async ($: EngineInterface) => {
  const p = await bruecke($, 'befehl.json')
  const j = await json($, p)
  if (!j) return
  await $.fs.remove(p)
  const liste = Array.isArray(j.befehle) ? j.befehle : []
  for (const b of liste) {
    const c = (b as { command?: unknown }).command
    const a = (b as { args?: unknown }).args
    if (typeof c === 'string' && /^[a-z-]+$/.test(c))
      await $.command.run({ command: c, args: typeof a === 'string' ? a : '' } as Parameters<typeof $.command.run>[0])
  }
}
// Befehlsliste für das Eingabefeld von The Orchestrator: alle Slash-Befehle der Session, auch Skills, Plugins und MCP.
let befehleGemeldet = ''
const befehleMelden = async ($: EngineInterface) => {
  if (!(await $.fs.exists(`${await home($)}/.claude/leitstand`))) return
  const liste = (await $.command.list()).map(c => ({ name: c.name, beschreibung: c.description ?? '' }))
  const text = JSON.stringify(liste)
  if (text === befehleGemeldet) return
  befehleGemeldet = text
  await $.fs.write(await bruecke($, 'befehle.json'), text)
}
let befehleTakt = 0
let modusGemeldet = ''
// Zeigt gerade ein Fenster von The Orchestrator diese Session? Der Takt frischt es auf, Zeichen-Hooks lesen es.
let leit = false
const modusMelden = async ($: EngineInterface) => {
  const { value } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
  const m = typeof value === 'string' ? value : ''
  if (m === '' || m === modusGemeldet) return // beim Beenden meldet die Engine keinen Modus mehr
  if (!(await $.fs.exists(`${await home($)}/.claude/leitstand`))) return
  modusGemeldet = m
  await $.fs.write(await bruecke($, 'modus'), m)
}

const pfad = async ($: EngineInterface) => {
  const gesetzt = await read($, datei)
  if (gesetzt) return gesetzt
  const neu = `${await home($)}/.claude/notizen/${await $.session.id()}.md`
  await update($, datei, () => neu)
  return neu
}

const gleich = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)

// Liest die Datei nur bei geänderter mtime. Haken zu entfernten Punkten fallen weg.
const laden = async ($: EngineInterface) => {
  const p = await pfad($)
  if (!(await $.fs.exists(p))) return
  const { mtimeMs } = await $.fs.stat(p)
  if (mtimeMs === mtime) return
  mtime = mtimeMs
  const inhalt = await $.fs.read(p)
  if (inhalt === (await read($, text))) return
  await update($, text, () => inhalt)
  const { bloecke } = lesen(inhalt)
  const h = await read($, haken)
  const a = await read($, antworten)
  const h2 = stutzen(h, bloecke)
  const a2 = stutzen(a, bloecke)
  if (gleich(h, h2) && gleich(a, a2)) return
  await update($, haken, () => h2)
  await update($, antworten, () => a2)
  await update($, runde, x => x + 1)
}

const json = async ($: EngineInterface, p: string): Promise<Record<string, unknown> | null> => {
  try {
    if (!(await $.fs.exists(p))) return null
    const w: unknown = JSON.parse(await $.fs.read(p))
    return w && typeof w === 'object' ? (w as Record<string, unknown>) : null
  } catch {
    return null
  }
}

const aktivPfad = async ($: EngineInterface) => `${await home($)}/.claude/notizen/${await $.session.id()}.aktiv.json`

// Aktiv zählt nur, während das Terminalfenster dieser Session den Fokus hat.
const fokusZaehlen = async ($: EngineInterface) => {
  if (aktivMs < 0) {
    const alt = await json($, await aktivPfad($))
    aktivMs = typeof alt?.ms === 'number' ? alt.ms : 0
    aktivGespeichert = aktivMs
  }
  const jetzt = await $.clock.now()
  const seit = zuletztTick ? Math.min(5000, Math.max(0, jetzt - zuletztTick)) : 0
  zuletztTick = jetzt
  const { value } = await $.state.get({ plugin: 'engine', key: 'focus' } as const)
  if (value === 'focused') aktivMs += seit
  if (aktivMs - aktivGespeichert >= 30000) {
    aktivGespeichert = aktivMs
    await $.fs.write(await aktivPfad($), JSON.stringify({ ms: aktivMs }))
  }
}

// Start, Ende und Claude-Zeit rechnet die Statusline (sessionzeit.py) je Session in einen Cache.
const zeitLesen = async ($: EngineInterface) => {
  const c = await json($, `${await home($)}/.claude/statusline/sessionzeit/${await $.session.id()}.json`)
  const sek = (k: string) => (typeof c?.[k] === 'number' ? (c[k] as number) * 1000 : null)
  const start = sek('start')
  const ende = sek('last')
  const neu: Zeit = {
    start: start ? wann(start) : '-',
    ende: c?.in_turn === true ? 'läuft' : ende ? wann(ende) : '-',
    aktiv: dauer(Math.max(0, aktivMs)),
    claude: dauer(typeof c?.claude_ms === 'number' ? c.claude_ms : 0),
  }
  if (!gleich(neu, await read($, zeit))) await update($, zeit, () => neu)
}

const kopfLesen = async ($: EngineInterface) => {
  const { value } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
  const neu = { id: (await $.session.id()).split('-')[0] ?? '', modus: typeof value === 'string' ? value : '' }
  if (!gleich(neu, await read($, kopf))) await update($, kopf, () => neu)
}

const tick = async ($: EngineInterface) => {
  await fensterMelden($).catch(() => undefined)
  await modusMelden($).catch(() => undefined)
  // Befehle aus The Orchestrator (Dropdowns, Umbenennen) gelten auch für Sessions, die gerade kein Fenster zeigt.
  await befehleAusfuehren($).catch(() => undefined)
  leit = await imLeitstand($)
  if (leit && befehleTakt++ % 20 === 0) await befehleMelden($).catch(() => undefined)
  if (leit) {
    // Das Panel steht dort rechts neben dem Terminal: das Pane im Terminal wäre doppelt.
    if (await read($, offen)) await $.ui.close({ id: PANE })
    return
  }
  takt++
  await fokusZaehlen($)
  if (!(await read($, offen))) return
  await laden($)
  await kopfLesen($)
  if (takt % 5 === 1) await zeitLesen($)
}

const starten = ($: EngineInterface) => {
  if (timer) return
  timer = $.clock.every(1000, () => {
    void tick($).catch(() => undefined)
  })
}

const oeffnen = async ($: EngineInterface, fokus: boolean) => {
  const p = await pfad($)
  if (!(await $.fs.exists(p))) await $.fs.write(p, '')
  mtime = 0
  await laden($)
  await kopfLesen($)
  await fokusZaehlen($)
  await zeitLesen($)
  await update($, offen, () => true)
  starten($)
  const basis = { id: PANE, title: TITEL, backgroundColor: '#000000' } as const
  return $.ui.open(fokus ? { ...basis, focus: true } : basis)
}

const istMap = (w: unknown): w is Record<string, string> =>
  !!w && typeof w === 'object' && Object.values(w).every(x => typeof x === 'string')

export const register: Register = on => {
  // Chat: Zeilen mit Farbcode am Anfang bekommen ihren Hintergrund (aus dem früheren Notiz-Mod).
  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    const teile = abschnitte(e.props.text)
    if (!teile) return next(e)
    const { Box, Text, Markdown } = $.ui.resolve(e)

    return (
      <Box flexDirection="column">
        {teile.map(t =>
          'md' in t ? (
            <Markdown text={t.md} />
          ) : (
            <Text
              backgroundColor={t.farbe}
              color={t.schrift}
              {...(t.fett && { bold: true })}
              {...(t.kursiv && { italic: true })}
              {...(t.unter && { underline: true })}
            >
              {t.text === '' ? ' ' : t.text}
            </Text>
          ),
        )}
      </Box>
    )
  })

  // In The Orchestrator stehen Modus und Hinweise in der Kopfleiste: die Zeile unter der Eingabe bleibt leer.
  on('ui.render', { component: 'PromptHint' }, ($, e, next) => {
    if (!leit) return next(e)
    // Ein leerer Baum lässt die Engine den Modus allein zeichnen: ein Leerzeichen ersetzt die ganze Zeile.
    const { Text } = $.ui.resolve(e)
    return <Text> </Text>
  })
  on('ui.render', { component: 'SessionMode' }, ($, e, next) => {
    if (!leit) return next(e)
    const { Box } = $.ui.resolve(e)
    return <Box />
  })

  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'pane',
      description: 'Session-Pane neben dem Chat öffnen (Entscheidungen, Fragen, Todos, Zeiten)',
    })
    await modusMelden($).catch(() => undefined)
    await fensterMelden($).catch(() => undefined)
    leit = await imLeitstand($)
    starten($)
    if (leit) {
      // kein Pane
    } else if (e.isInteractive) {
      if (!(await read($, zu))) void oeffnen($, false)
    }

    return next(e)
  })

  on('command.run', { command: 'pane' }, async $ => {
    if (await imLeitstand($)) return { text: 'Im Leitstand steht das Panel rechts neben dem Terminal.' }
    await update($, zu, () => false)
    const r = await oeffnen($, true)

    return { text: r.isPlaced ? `Session-Pane: ${await read($, datei)}` : `Session-Pane wartet: ${r.reason}` }
  })

  on('ui.close', { id: PANE }, async ($, e, next) => {
    const r = await next(e)
    await update($, offen, () => false)
    if (e.origin.kind === 'person') await update($, zu, () => true)

    return r
  }).catch(($, e, next) => next(e))

  // Mausrad über dem Pane: der Client zeichnet sein eigenes Fenster.
  on('ui.scroll', { component: 'Pane', requestId: PANE }, async ($, e, next) => {
    if (e.origin.kind !== 'person') return next(e)
    await update($, rad, x => x + e.by)

    return {}
  })

  // Das Pane meldet Haken, Antworten und den Klick auf die Session-ID.
  on('ui.message', async ($, e, next) => {
    const d = e.data as { haken?: unknown; antworten?: unknown; kopie?: unknown } | null
    if (e.requestId === PANE && d) {
      if (istMap(d.haken)) {
        const neu = d.haken as Haken
        await update($, haken, () => neu)
      }
      if (istMap(d.antworten)) {
        const neu = d.antworten
        await update($, antworten, () => neu)
      }
      if (d.kopie === 'id') await $.ui.copy({ text: await $.session.id(), surface: e.surface })
    }

    return next(e)
  })

  // Nächster Prompt: Rückmeldungen und offene Punkte gehen als Kontext mit, unsichtbar im Chat.
  on('prompt.submit', async ($, e, next) => {
    if (e.command || e.isMeta) return next(e)
    await laden($)
    const { bloecke } = lesen(await read($, text))
    // In The Orchestrator stehen die Rückmeldungen sichtbar als JSON in der Nachricht: nichts unsichtbar anhängen.
    if (await imLeitstand($)) return next(e)
    const imFenster = false
    // Im Leitstand kommen Haken und Antworten aus der Datei des Fensters.
    const datei = imFenster ? await json($, await bruecke($, 'rueck.json')) : null
    const h = imFenster ? stutzen((istMap(datei?.haken) ? datei.haken : {}) as Haken, bloecke) : await read($, haken)
    const a = imFenster ? (istMap(datei?.antworten) ? datei.antworten : {}) : await read($, antworten)
    const t = anhang(bloecke, h, a, await pfad($))
    if (!t) return next(e)
    const r = await next({ ...e, context: [...(e.context ?? []), t] })
    if (!('drop' in r) && Object.values(h).includes('an')) {
      const zeile = bestaetigung(bloecke, h)
      if (zeile) $.ui.log(zeile)
      if (imFenster) await $.fs.write(await bruecke($, 'rueck.json'), JSON.stringify({ haken: gesendet(h), antworten: a }))
      else {
        await update($, haken, x => gesendet(x))
        await update($, runde, x => x + 1)
      }
    }

    return r
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { bloecke, frei } = lesen(await read($, text))
    if (e.surface !== 'terminal') {
      // Client gibt es nur im Terminal: anderswo eine Leseansicht.
      const { Box, Text } = $.ui.resolve(e)
      return (
        <Box flexDirection="column">
          {bloecke.map(b => (
            <Box flexDirection="column">
              <Text bold>{b.titel}</Text>
              {b.punkte.map(p => (
                <Text>- {ohneSteuer(p.t)}</Text>
              ))}
            </Box>
          ))}
        </Box>
      )
    }
    const { Client } = $.ui.resolve(e)
    const k = await read($, kopf)

    return (
      <Client
        key="board"
        module="./board.tsx"
        props={{
          id: k.id,
          modus: k.modus,
          bloecke,
          frei,
          zeit: await read($, zeit),
          haken: await read($, haken),
          antworten: await read($, antworten),
          runde: await read($, runde),
          rad: await read($, rad),
        }}
        width="100%"
        height={Math.max(6, e.props.scroll.bodyRows)}
      />
    )
  })
}
