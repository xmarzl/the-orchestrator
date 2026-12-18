import type { Antworten, Block, Haken, Punkt } from '../types'

// Reine Logik ohne Engine: Notizdatei lesen, Prompt-Anhang bauen, Zeiten formatieren.

// Palette der Farbcodes im Chat (feste Palette). Zahlen dunkel, Buchstaben hell.
export const FARBCODE: Record<string, string> = {
  '0': '#262626', '1': '#0000a3', '2': '#4ca730', '3': '#4ca7a9', '4': '#9c1f14',
  '5': '#9c1fa4', '6': '#f3ae3d', '7': '#aaaaaa', '8': '#555555', '9': '#5555f6',
  a: '#89fc6e', b: '#8afcfd', c: '#ec625c', d: '#ec62f8', e: '#ffff73', f: '#ffffff',
}

const SONSTIGES = '7'

// Reihenfolge und Namen der 6 Blöcke.
export const BLOECKE: { c: string; titel: string; re: RegExp }[] = [
  { c: '4', titel: 'Selbst entschieden', re: /^selbst entschieden/i },
  { c: '1', titel: 'Entscheidung zu treffen', re: /^(\S+ muss entscheiden|entscheidung für \S+|entscheidung zu treffen)/i },
  { c: '6', titel: 'Unklarheiten / Ungeprüft', re: /^(ungeprüft|unklarheiten)/i },
  { c: '2', titel: 'Ausstehende Fragen', re: /^ausstehende fragen/i },
  { c: '5', titel: 'ToDo', re: /^(todo (?!claude|ai)\S+\s*:|todo\s*:)/i },
  { c: '3', titel: 'ToDo AI', re: /^(todo claude|todo ai)/i },
]

// Farbcodes stehen nur am Zeilenanfang: ein „&“ im Text („R&D“, „Q&A“) bleibt unberührt.
const ohneCodes = (t: string) => t.replace(/^(\s*)(?:&[0-9a-fulomr])+/i, '$1')
// Steuerzeichen: die Engine verwirft sonst den ganzen Baum.
export const ohneSteuer = (t: string) => t.replace(/[\u0000-\u001f\u007f-\u009f]/g, '')

// Notizdatei -> 6 Blöcke in fester Reihenfolge + freier Rest.
export const lesen = (text: string): { bloecke: Block[]; frei: string[] } => {
  const bloecke: Block[] = BLOECKE.map(b => ({ c: b.c, titel: b.titel, punkte: [] }))
  // Punkte unter einer unbekannten Überschrift sammeln sich in „Sonstiges“ (wie in der App). Nur mit Punkten in der Liste.
  const sonstiges: Block = { c: SONSTIGES, titel: 'Sonstiges', punkte: [] }
  const frei: string[] = []
  const gesehen = new Map<string, number>()
  let akt: Block | null = null
  let punkt: Punkt | null = null
  for (const roh of text.split('\n')) {
    const z = ohneSteuer(ohneCodes(roh)).replace(/\s+$/, '')
    const t = z.trim()
    const kopf = t.includes(':') ? BLOECKE.findIndex(b => b.re.test(t)) : -1
    if (kopf >= 0 && !t.startsWith('- ')) {
      akt = bloecke[kopf] ?? null
      punkt = null
      continue
    }
    if (t.endsWith(':') && !t.startsWith('- ') && !/^\s/.test(z)) {
      akt = sonstiges
      punkt = null
      frei.push(z)
      continue
    }
    if (t === '') continue
    if (akt && z.startsWith('- ')) {
      const inhalt = t.slice(2).trim()
      if (/^keine\.?$/i.test(inhalt)) {
        punkt = null
        continue
      }
      const basis = `${akt.c}:${inhalt.toLowerCase()}`
      const n = (gesehen.get(basis) ?? 0) + 1
      gesehen.set(basis, n)
      punkt = { k: n > 1 ? `${basis}#${n}` : basis, t: inhalt, d: [] }
      akt.punkte.push(punkt)
      continue
    }
    if (akt && punkt && /^\s/.test(z)) {
      punkt.d.push(t)
      continue
    }
    akt = null
    punkt = null
    frei.push(z)
  }
  if (sonstiges.punkte.length) bloecke.push(sonstiges)
  return { bloecke, frei }
}

// Was ein Haken ohne Text je Block bedeutet.
const OHNE_TEXT: Record<string, string> = {
  '4': 'Der Nutzer bestätigt die Entscheidung.',
  '1': 'Der Nutzer sagt Ja.',
  '6': 'Der Nutzer will: jetzt prüfen und klären.',
  '2': 'Der Nutzer sagt Ja.',
  '5': 'Der Nutzer hat das erledigt.',
  '3': 'der Nutzer hakt ab: jetzt erledigen.',
}

// Anhang für den nächsten Prompt als JSON (JSON liest das Modell zuverlässig).
// rueckmeldungen = abgehakte Punkte mit der Antwort des Nutzers, offen = alle übrigen Punkte. null = nichts anzuhängen.
export const anhang = (bloecke: Block[], haken: Haken, antworten: Antworten, pfad: string): string | null => {
  const rueckmeldungen: Record<string, unknown>[] = []
  const offen: Record<string, unknown>[] = []
  for (const b of bloecke)
    b.punkte.forEach((p, i) => {
      const a = (antworten[p.k] ?? '').trim()
      const basis = { block: b.titel, nr: i + 1, punkt: p.t, ...(p.d.length && { details: p.d }) }
      if (haken[p.k] === 'an') rueckmeldungen.push({ ...basis, antwort: a || (OHNE_TEXT[b.c] ?? 'Abgehakt.') })
      else offen.push({ ...basis, ...(haken[p.k] === 'gesendet' && { rueckmeldung_schon_gesendet: true }) })
    })
  if (rueckmeldungen.length === 0 && offen.length === 0) return null
  return [
    'Stand des Panels in The Orchestrator beim Absenden dieses Prompts (JSON):',
    JSON.stringify(
      {
        notizdatei: pfad,
        rueckmeldungen,
        offen,
        regel:
          'Jede Rückmeldung umsetzen und in der Antwort je Punkt bestätigen. Erledigte und beantwortete Punkte danach aus der Notizdatei entfernen. Offene Punkte bleiben stehen.',
      },
      null,
      1,
    ),
  ].join('\n')
}

// Sichtbare Bestätigung im Verlauf: was aus dem Panel mitgeschickt wurde. null = keine Rückmeldung dabei.
export const bestaetigung = (bloecke: Block[], haken: Haken): string | null => {
  const teile: string[] = []
  let summe = 0
  for (const b of bloecke) {
    const n = b.punkte.filter(p => haken[p.k] === 'an').length
    if (n > 0) teile.push(`${b.titel} ${n}`)
    summe += n
  }
  if (summe === 0) return null
  return `Panel an Claude: ${summe} ${summe === 1 ? 'Rückmeldung' : 'Rückmeldungen'} mitgeschickt (${teile.join(' · ')})`
}

// Nach dem Senden: an -> gesendet. Mit `bloecke` nur für Punkte, die es noch gibt: verwaiste Haken (Punkt umformuliert)
// gingen nicht mit und bleiben ungesendet.
export const gesendet = (haken: Haken, bloecke?: Block[]): Haken => {
  const da = bloecke && new Set(bloecke.flatMap(b => b.punkte.map(p => p.k)))
  return Object.fromEntries(Object.entries(haken).map(([k, v]) => [k, !da || da.has(k) ? ('gesendet' as const) : v]))
}

// Haken und Antworten zu Punkten, die nicht mehr in der Datei stehen, fallen weg.
// Mit `haken` bleiben die ungesendeten (Haken „an“) als verwaiste Einträge erhalten: Claude hat den Punkt nur umformuliert.
export const stutzen = <T>(werte: Record<string, T>, bloecke: Block[], haken?: Haken): Record<string, T> => {
  const da = new Set(bloecke.flatMap(b => b.punkte.map(p => p.k)))
  return Object.fromEntries(Object.entries(werte).filter(([k]) => da.has(k) || haken?.[k] === 'an'))
}

const zwei = (n: number) => String(n).padStart(2, '0')

// Dauer als dd:hh:mm.
export const dauer = (ms: number) => {
  const min = Math.max(0, Math.floor(ms / 60000))
  return `${zwei(Math.floor(min / 1440))}:${zwei(Math.floor(min / 60) % 24)}:${zwei(min % 60)}`
}

// Zeitpunkt als TT.MM. HH:MM in Ortszeit.
export const wann = (ms: number) => {
  const d = new Date(ms)
  return `${zwei(d.getDate())}.${zwei(d.getMonth() + 1)}. ${zwei(d.getHours())}:${zwei(d.getMinutes())}`
}

// Chat: Zeile mit &-Code am Anfang bekommt den Hintergrund aus der Palette .
// Zeilen ohne Code bleiben Markdown. Ohne Code-Zeile zeichnet die Engine selbst.
const DUNKEL = new Set(['0', '1', '2', '3', '4', '5', '8'])
const CODE_ZEILE = /^((?:&[0-9a-fulomr])+)(.*)$/is

export type Abschnitt =
  | { md: string }
  | { farbe: string; schrift: string; text: string; fett?: true; kursiv?: true; unter?: true }

export const abschnitte = (text: string): Abschnitt[] | null => {
  const out: Abschnitt[] = []
  let md: string[] = []
  let gefunden = false
  let fence = false
  const leeren = () => {
    if (md.length) out.push({ md: md.join('\n') })
    md = []
  }
  for (const z of text.split('\n')) {
    if (/^\s*(```|~~~)/.test(z)) fence = !fence
    const m = fence ? null : CODE_ZEILE.exec(z)
    const farbe = m ? [...m[1]!.matchAll(/&([0-9a-f])/gi)].map(x => x[1]!.toLowerCase()).pop() : undefined
    if (!m || !farbe) {
      md.push(z)
      continue
    }
    gefunden = true
    leeren()
    const codes = m[1]!.toLowerCase()
    out.push({
      farbe: FARBCODE[farbe] ?? '#ffffff',
      schrift: DUNKEL.has(farbe) ? '#ffffff' : '#000000',
      text: m[2]!,
      ...(codes.includes('&l') && { fett: true as const }),
      ...(codes.includes('&o') && { kursiv: true as const }),
      ...(codes.includes('&u') && { unter: true as const }),
    })
  }
  leeren()
  return gefunden ? out : null
}

// Befehle aus The Orchestrator (<session-id>.befehl.json) gelten 30 s. Holt keine laufende Session die Datei ab, bleibt sie liegen:
// ohne Frist stünde ein alter Befehl (/rename) Tage später beim nächsten Start der Session in der Eingabezeile.
export const BEFEHL_FRIST = 30000

// Gilt der Befehl noch? Alter nach dem Zeitstempel im JSON (zeit, ms seit 1970), alte Dateien ohne ihn nach der Dateizeit.
// Ein Zeitstempel mehr als 30 s in der Zukunft gilt auch nicht.
export const befehlGilt = (j: Record<string, unknown>, dateiMs: number, jetzt: number): boolean => {
  const zeit = typeof j.zeit === 'number' && Number.isFinite(j.zeit) ? j.zeit : dateiMs
  return Math.abs(jetzt - zeit) <= BEFEHL_FRIST
}
