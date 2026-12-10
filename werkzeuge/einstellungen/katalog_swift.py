#!/usr/bin/env python3
"""Bettet den Einstellungskatalog in die App ein: schreibt Sources/Kern/EinstellungenKatalog.swift.
Nur die Felder, die das Menü braucht. Nach jeder Änderung am Katalog neu ausführen."""
import json, pathlib

R = pathlib.Path(__file__).resolve().parents[2]
QUELLE = R / "werkzeuge/einstellungen/einstellungen-katalog.json"
ZIEL = R / "Sources/Kern/EinstellungenKatalog.swift"
FELDER = ["schluessel", "typ", "werte", "freie_eingabe", "standard", "standard_wirksam", "gruppe",
          "beschreibung", "ebene", "status", "sensibel", "nur_lesen_im_menue", "quelle"]

d = json.loads(QUELLE.read_text())
eintraege = [{k: e[k] for k in FELDER if k in e} for e in d["eintraege"]]
text = json.dumps({"stand": d["meta"]["stand"], "eintraege": eintraege}, ensure_ascii=False, separators=(",", ":"))
assert '"#' not in text
ZIEL.write_text("// Erzeugt von werkzeuge/einstellungen/katalog_swift.py aus einstellungen-katalog.json. Nicht von Hand ändern.\n"
                "let einstellungenKatalogJSON = #\"\"\"\n" + text + "\n\"\"\"#\n")
print(f"{ZIEL.relative_to(R)}: {len(eintraege)} Einstellungen, {len(text)} Zeichen")
