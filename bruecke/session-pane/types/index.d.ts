export type Punkt = { k: string; t: string; d: string[] }
export type Block = { c: string; titel: string; punkte: Punkt[] }
// an = abgehakt und noch nicht gesendet. gesendet = ging mit einem Prompt an Claude.
export type Haken = Record<string, 'an' | 'gesendet'>
export type Antworten = Record<string, string>
export type Zeit = { start: string; ende: string; aktiv: string; claude: string }

declare module 'claude-code' {
  interface PluginState {
    'session-pane': {
      offen: Shaped<boolean>
      datei: Shaped<string>
      text: Shaped<string>
      runde: Shaped<number>
      rad: Shaped<number>
      zu: Shaped<boolean>
      haken: Shaped<Haken>
      antworten: Shaped<Antworten>
      zeit: Shaped<Zeit>
      kopf: Shaped<{ id: string; modus: string }>
    }
  }
}
