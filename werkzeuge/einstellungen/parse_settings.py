"""Liest settings-reference.md und schreibt eine Rohliste aller Schlüssel als JSON.

Aufruf: python3 -I parse_settings.py <settings-reference.md> <ausgabe.json>
"""
import json
import re
import sys

quelle, ziel = sys.argv[1], sys.argv[2]
text = open(quelle, encoding="utf-8").read()
zeilen = text.split("\n")

# Index-Tabelle: Schlüssel -> (Beschreibung, Thema, Scope)
index = {}
for z in zeilen:
    m = re.match(r"^\| \[`([^`]+)`\]\(#([^)]+)\) \| (.*) \| (.*) \| (.*) \|$", z)
    if m:
        index[m.group(1)] = {"anker": m.group(2), "beschreibung_en": m.group(3), "thema": m.group(4), "scope": m.group(5)}

# Abschnitte
abschnitte = {}
thema = None
aktuell = None
for z in zeilen:
    if z.startswith("## "):
        thema = z[3:].strip()
        aktuell = None
        continue
    m = re.match(r"^### `([^`]+)`\s*$", z)
    if m:
        aktuell = m.group(1)
        abschnitte[aktuell] = {"thema": thema, "zeilen": []}
        continue
    if z.startswith("### "):
        aktuell = None
        continue
    if aktuell:
        abschnitte[aktuell]["zeilen"].append(z)


def bullets(zl):
    """Feld -> (Haupttext, [Unterpunkte])."""
    felder = {}
    feld = None
    for z in zl:
        m = re.match(r"^\* \*\*([^*]+)\*\*:\s*(.*)$", z)
        if m:
            feld = m.group(1)
            felder[feld] = [m.group(2), []]
            continue
        if feld and re.match(r"^  +\* ", z):
            felder[feld][1].append(z.strip()[2:])
            continue
        if feld and z.strip() == "":
            continue
        if feld and not z.startswith(" "):
            feld = None
    return felder


def erster_absatz(zl):
    out = []
    for z in zl:
        if z.strip() == "":
            if out:
                break
            continue
        if z.startswith("*") or z.startswith("```") or z.startswith("<"):
            if out:
                break
            continue
        out.append(z.strip())
    return " ".join(out)


roh = []
alle = list(dict.fromkeys(list(index.keys()) + list(abschnitte.keys())))
for k in alle:
    a = abschnitte.get(k, {"thema": None, "zeilen": []})
    b = bullets(a["zeilen"])
    eintrag = {
        "schluessel": k,
        "thema": (index.get(k) or {}).get("thema") or a["thema"],
        "scope": (index.get(k) or {}).get("scope"),
        "beschreibung_en": (index.get(k) or {}).get("beschreibung_en"),
        "einleitung_en": erster_absatz(a["zeilen"]),
        "scope_text": b.get("Scope", [None])[0],
        "typ_text": b.get("Type", [None, []])[0],
        "typ_unter": b.get("Type", [None, []])[1],
        "standard_text": b.get("Default", [None])[0],
        "anker": (index.get(k) or {}).get("anker") or k.lower().replace(".", "-"),
        "hat_abschnitt": k in abschnitte,
    }
    roh.append(eintrag)

json.dump(roh, open(ziel, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
print(len(index), "im Index,", len(abschnitte), "Abschnitte,", len(roh), "gesamt")
print("ohne Abschnitt:", [r["schluessel"] for r in roh if not r["hat_abschnitt"]])
print("ohne Index:", [k for k in abschnitte if k not in index])
print("ohne Default:", [r["schluessel"] for r in roh if not r["standard_text"]])
print("ohne Type:", [r["schluessel"] for r in roh if not r["typ_text"]])
