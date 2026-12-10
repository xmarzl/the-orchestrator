"""Baut einstellungen-katalog.json aus roh.json und den deutschen Beschreibungen.

Aufruf: python3 -I build_katalog.py <roh.json> - <ziel.json>
Mit einer settings.json statt „-“ kommen Ist-Werte dazu. Diese Fassung gehört nie ins Repo.
Gibt keine Werte aus env oder sensiblen Schlüsseln aus.
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from beschreibungen import ABGELEITET, B, BEDINGT, ENTFERNT, SENSIBEL, VERALTET, WIRKSAM  # noqa: E402

roh_pfad, settings_pfad, ziel = sys.argv[1:4]
roh = json.load(open(roh_pfad, encoding="utf-8"))
nutzer = {} if settings_pfad == "-" else json.load(open(settings_pfad, encoding="utf-8"))
BASIS = "https://code.claude.com/docs/en/settings-reference#"

GRUPPE = {
    "Model and responses": "Modell und Denken",
    "Permission settings": "Berechtigungen",
    "Sandbox settings": "Sandbox",
    "Memory and context": "Verlauf, Speicher und Kontext",
    "Interface and terminal": "Oberfläche",
    "Git and attribution": "Git und Kennzeichnung",
    "Hooks and automation": "Hooks und Automation",
    "Plugins and skills": "Plugins, Mods und Skills",
    "MCP": "MCP",
    "Agents, sessions, and worktrees": "Sessions, Agents und Worktrees",
    "Remote, desktop, and notifications": "Fernsteuerung, Desktop und Mitteilungen",
    "Authentication and providers": "Anmeldung und Anbieter",
    "Updates and versioning": "Updates und Versionen",
    "Tools": "Werkzeuge",
    "Privacy and telemetry": "Datenschutz und Telemetrie",
    "Enterprise and managed settings": "Unternehmen",
    "Global config settings": "Globale Konfiguration (~/.claude.json)",
}
EBENE = {
    "Any file": ["user", "projekt", "lokal", "managed"],
    "Managed": ["managed"],
    "User or managed": ["user", "managed"],
    "User, local, or managed": ["user", "lokal", "managed"],
    "User": ["user"],
    "Global config": ["global"],
}
MODELL_ALIASE = ["default", "best", "fable", "opus", "sonnet", "haiku", "sonnet[1m]", "opus[1m]", "opusplan"]


# Pfade der Nutzerdatei, die gesetzt sind
def pfade(o, praefix=""):
    out = {}
    if isinstance(o, dict):
        for k, v in o.items():
            p = f"{praefix}.{k}" if praefix else k
            out[p] = v
            if praefix == "" and k in ("env", "hooks"):
                continue
            if isinstance(v, dict):
                out.update(pfade(v, p))
    return out


gesetzt = pfade(nutzer)


def entlinken(t):
    return re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", t or "").strip()


def standard_lesen(t):
    if not t:
        return None, "unklar"
    t0 = t.strip()
    m = re.match(r"^`([^`]+)`", t0)
    if m:
        v = m.group(1)
        try:
            return json.loads(v), "wert"
        except Exception:
            return v, "wert"
    if re.match(r"^(unset|none|not locked)", t0, re.I):
        return None, "nicht gesetzt"
    return None, "unklar"


def typ_lesen(e):
    t = (e["typ_text"] or "").strip()
    tl = t.lower()
    inline = list(dict.fromkeys(re.findall(r'`"([^"`]+)"`', t)))
    sub = []
    for u in e["typ_unter"]:
        m = re.match(r'`"?([^"`]+)"?`', u)
        if m:
            sub.append(m.group(1))
    sub = list(dict.fromkeys(sub))
    werte = sub or inline
    k = e["schluessel"]
    if k.startswith("strictPluginOnlyCustomization."):
        return "bool", None, "Eintrag im Array strictPluginOnlyCustomization"
    if tl.startswith("boolean"):
        return "bool", None, None
    if tl.startswith("the string"):
        return "auswahl", inline, "einziger gültiger Wert"
    if tl.startswith(("number", "integer")):
        return "zahl", None, None
    if tl.startswith("array"):
        return "liste", (werte if "each one of" in tl else None), None
    if tl.startswith("object"):
        return "objekt", None, None
    if tl.startswith("`true`"):
        return "liste", ["skills", "agents", "hooks", "mcp"], "auch true für alle"
    if tl.startswith("string"):
        if "one of" in tl or (" or `\"" in t and len(inline) >= 2) or k in ("browserExternalPageTools",):
            return "auswahl", werte, None
        if " or array" in tl:
            return "text", None, "auch Liste mehrerer Werte möglich"
        return "text", None, None
    if tl.startswith("boolean;"):
        return "bool", None, None
    return "text", None, "Typ unklar"


eintraege = []
for e in roh:
    k = e["schluessel"]
    typ, werte, typ_hinweis = typ_lesen(e)
    std, art = standard_lesen(e["standard_text"])
    ebene = EBENE.get(e["scope"] or "", [])
    gruppe = GRUPPE.get(e["thema"], e["thema"])
    if k == "statusLine":
        gruppe = "Statusleiste"
    elif k == "sandbox.network" or k.startswith("sandbox.network."):
        gruppe = "Netzwerk und Proxy"
    elif k == "env":
        gruppe = "Umgebungsvariablen"
    if ebene == ["managed"]:
        gruppe = "Unternehmen"
    x = {
        "schluessel": k,
        "typ": typ,
    }
    if werte:
        x["werte"] = werte
    if typ_hinweis:
        x["typ_hinweis"] = typ_hinweis
    if k == "model":
        x["vorschlaege"] = MODELL_ALIASE
        x["freie_eingabe"] = True
    if k == "language":
        x["typ"] = "text"
        x.pop("werte", None)
        x["vorschlaege"] = ["german", "english", "japanese", "spanish", "french"]
    if k == "advisorModel":
        x["werte"] = ["fable", "opus", "sonnet"]
    if k in ("advisorModel", "theme", "timeFormat", "maxEffortLevel"):
        x["freie_eingabe"] = k in ("advisorModel", "theme", "timeFormat")
    if k == "maxEffortLevel":
        x["werte"] = ["low", "medium", "high", "xhigh", "max"]
    x["standard"] = std
    x["standard_art"] = art
    x["standard_unklar"] = art == "unklar"
    if k in WIRKSAM:
        x["standard_wirksam"] = WIRKSAM[k]
    elif k.startswith("strictPluginOnlyCustomization."):
        x["standard_wirksam"] = False
    elif art == "wert":
        x["standard_wirksam"] = std
    if k in BEDINGT:
        x["standard_bedingt"] = BEDINGT[k]
    x["standard_doku"] = entlinken(e["standard_text"]) or None
    x["gruppe"] = gruppe
    x["thema_doku"] = e["thema"]
    x["beschreibung"] = B.get(k) or "FEHLT"
    x["ebene"] = ebene
    rest = entlinken(e["scope_text"] or "")
    rest = re.sub(r"^`?[^.`]+`?\s*\.?\s*", "", rest, count=1) if rest.startswith("`") else rest
    if rest and rest not in ("Any file", "Managed", "User or managed"):
        x["ebene_hinweis_doku"] = rest
    x["status"] = "entfernt" if k in ENTFERNT else "veraltet" if k in VERALTET else "aktiv"
    x["sensibel"] = k in SENSIBEL
    x["nur_lesen_im_menue"] = ebene == ["managed"] or k in ENTFERNT
    x["aktuell_gesetzt"] = k in gesetzt
    if k in gesetzt and not x["sensibel"] and not isinstance(gesetzt[k], (dict, list)):
        x["aktueller_wert"] = gesetzt[k]
        ref = x.get("standard_wirksam", None) if "standard_wirksam" in x else None
        x["entspricht_standard"] = (ref == gesetzt[k]) if "standard_wirksam" in x else None
    if k == "hooks" and k in gesetzt:
        x["aktuell_zusammenfassung"] = {ev: len(v) for ev, v in gesetzt[k].items()}
    x["quelle"] = BASIS + e["anker"]
    eintraege.append(x)

# Abgeleitete Unterschlüssel
for (k, typ, werte, std, art, beschr, eltern, quelle) in ABGELEITET:
    el = next((x for x in eintraege if x["schluessel"] == eltern), None)
    x = {"schluessel": k, "typ": typ}
    if werte:
        x["werte"] = werte
    x["standard"] = std
    x["standard_art"] = art
    x["standard_unklar"] = False
    if k in WIRKSAM:
        x["standard_wirksam"] = WIRKSAM[k]
    elif art == "wert":
        x["standard_wirksam"] = std
    x["gruppe"] = "Statusleiste" if k.startswith("statusLine") else (el["gruppe"] if el else "Sonstiges")
    x["beschreibung"] = beschr
    x["ebene"] = el["ebene"] if el else ["user", "projekt", "lokal"]
    x["status"] = "aktiv"
    x["sensibel"] = False
    x["nur_lesen_im_menue"] = False
    x["abgeleitet"] = True
    if k.startswith("modelSettings.<modell>."):
        feld = k.split(".")[-1]
        werte_je_modell = {m: v[feld] for m, v in nutzer.get("modelSettings", {}).items() if isinstance(v, dict) and feld in v}
        x["aktuell_gesetzt"] = bool(werte_je_modell)
        if werte_je_modell:
            x["aktueller_wert"] = werte_je_modell
    else:
        x["aktuell_gesetzt"] = k in gesetzt
        if k in gesetzt and not isinstance(gesetzt[k], (dict, list)):
            x["aktueller_wert"] = gesetzt[k]
            x["entspricht_standard"] = (x.get("standard_wirksam") == gesetzt[k]) if "standard_wirksam" in x else None
    x["quelle"] = quelle
    eintraege.append(x)

bekannt = {x["schluessel"] for x in eintraege}
unbekannt = [p for p in gesetzt if "." not in p and p not in bekannt]

zaehler = {
    "eintraege_gesamt": len(eintraege),
    "aus_settings_reference": len(roh),
    "abgeleitete_unterschluessel": len(ABGELEITET),
    "standard_konkreter_wert": sum(1 for x in eintraege if x["standard_art"] == "wert"),
    "standard_nicht_gesetzt_dokumentiert": sum(1 for x in eintraege if x["standard_art"] == "nicht gesetzt"),
    "standard_unklar": sum(1 for x in eintraege if x["standard_unklar"]),
    "mit_standard_wirksam": sum(1 for x in eintraege if "standard_wirksam" in x),
    "standard_bedingt": sum(1 for x in eintraege if "standard_bedingt" in x),
    "nur_managed": sum(1 for x in eintraege if x["ebene"] == ["managed"]),
    "globale_konfiguration": sum(1 for x in eintraege if x["ebene"] == ["global"]),
    "veraltet": sum(1 for x in eintraege if x["status"] == "veraltet"),
    "entfernt": sum(1 for x in eintraege if x["status"] == "entfernt"),
    "in_nutzerdatei_gesetzt": sum(1 for x in eintraege if x["aktuell_gesetzt"]),
}
meta = {
    "titel": "Katalog aller Claude-Code-Einstellungen für das Einstellungsmenü von The Orchestrator",
    "stand": "2026-12-09",
    "claude_code_version_lokal": "2.1.341",
    "quelle_haupt": "https://code.claude.com/docs/en/settings-reference (als Markdown geladen am 2026-12-09)",
    "quelle_vorrang": "https://code.claude.com/docs/en/settings#settings-precedence",
    "vorrang_hoechster_zuerst": ["managed", "kommandozeile (--settings)", "lokal (.claude/settings.local.json)",
                                 "projekt (.claude/settings.json)", "user (~/.claude/settings.json)"],
    "listen_verhalten": "Listen wie permissions.allow werden über Ebenen zusammengeführt; Ausnahmen: fallbackModel, modelPicker, availableModels (managed), modelSettings je Modell",
    "felder": {
        "standard": "Wert laut Zeile Default der Doku; null, wenn die Doku 'unset' nennt oder nichts sagt",
        "standard_art": "wert = konkreter Wert dokumentiert; nicht gesetzt = Doku sagt ausdrücklich unset, Verhalten in standard_doku; unklar = Doku nennt keinen Standard",
        "standard_wirksam": "Wert, der gilt, solange der Schlüssel fehlt; nur wo die Doku ihn klar nennt",
        "standard_bedingt": "Standard hängt von Tarif, Konto oder Plattform ab",
        "standard_doku": "Wortlaut der Doku (Englisch), Links entfernt",
        "ebene": "user = ~/.claude/settings.json, projekt = .claude/settings.json, lokal = .claude/settings.local.json, managed = Organisation, global = ~/.claude.json (keine settings.json)",
        "nur_lesen_im_menue": "managed-only oder entfernt: im Menü anzeigen, nicht schreiben",
        "aktuell_gesetzt": "in ~/.claude/settings.json gesetzt; Werte aus env und sensiblen Schlüsseln nie ausgegeben",
        "entspricht_standard": "true = gesetzter Wert gleicht dem Standard, Eintrag wäre überflüssig",
        "abgeleitet": "Unterschlüssel aus der Typbeschreibung des Elternschlüssels oder einer Fachseite, nicht als eigener Abschnitt in der Referenz",
    },
    "unsicher": [
        "Typen aus dem Fließtext der Doku automatisch abgeleitet, Mischtypen (Text oder Liste) per typ_hinweis markiert",
        "standard_wirksam für nicht gesetzte Schlüssel von Hand aus dem Doku-Satz abgeleitet",
        "Die Doku kann der lokalen Version 2.1.341 voraus- oder hinterherlaufen; die Referenz nennt Schlüssel bis v2.1.324+",
        "Unterschlüssel tieferer Objekte (hooks-Ereignisse, sandbox.ripgrep.*, spellcheck.*, spinnerVerbs.* …) nur am Elternschlüssel beschrieben",
    ],
    "zaehler": zaehler,
    "unbekannte_schluessel_in_nutzerdatei": unbekannt,
}
json.dump({"meta": meta, "eintraege": eintraege}, open(ziel, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
print(json.dumps(zaehler, ensure_ascii=False, indent=1))
print("unbekannt:", unbekannt)
print("ohne Beschreibung:", [x["schluessel"] for x in eintraege if x["beschreibung"] == "FEHLT"])
print("Beschreibungen ohne Schlüssel:", [k for k in B if k not in bekannt])
