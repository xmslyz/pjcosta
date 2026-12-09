#!/usr/bin/env python3
"""Convierte los calendarios exportados de LitCal (<codigo>-AAAA.json, prueba CalendarExportTests)
en data/calendario/<codigo>-AAAA.js y escribe data/calendario/index.json.

Uso:  python3 tools/calendario_js.py <carpeta con subcarpetas ec/, ec-gye/, ...>

Mismo formato que daule-AAAA.js (scripts/calendario_js.py del repo diocesisdedaule):
n nombre, t grado, c color, s tiempo, w semana del tiempo, p semana del salterio, sub, src capa de LitCal,
op otras celebraciones (memorias libres), tr trasladada desde. Nuevo: "propio" = código de la capa propia
(ec = Ecuador, ec-xxx = la diócesis); "lat" (América Latina) no es propio.
Solo hechos del calendario; ningún texto litúrgico.
"""
import json
import pathlib
import sys

RAIZ = pathlib.Path(__file__).resolve().parent.parent
DESTINO = RAIZ / "data" / "calendario"

# código LitCal -> (nombre, ¿tiene calendario propio en LitCal?)
CALENDARIOS = {
    "ec": ("Ecuador (calendario general)", True),
    "ec-esm": ("Vicariato Apostólico de Esmeraldas", False),
    "ec-sdo": ("Diócesis de Santo Domingo en Ecuador", True),
    "ec-pvo": ("Arquidiócesis de Portoviejo", True),
    "ec-sel": ("Diócesis de Santa Elena", False),
    "ec-gye": ("Arquidiócesis de Guayaquil", True),
    "ec-sja": ("Diócesis de San Jacinto de Yaguachi", True),
    "ec-bab": ("Diócesis de Babahoyo", True),
    "ec-gal": ("Vicariato Apostólico de Galápagos", True),
}


def convertir(datos, codigo):
    dias = {}
    for d in datos["days"]:
        c = d["celebration"]
        e = {"n": c["name"], "t": c["type"], "c": d["color"], "s": d["season"]}
        if d.get("season_week"):
            e["w"] = d["season_week"]
        if d.get("psalter_week"):
            e["p"] = d["psalter_week"]
        if c.get("sub"):
            e["sub"] = c["sub"]
        src = c.get("source")
        if src not in (None, "general"):
            e["src"] = src
            if src == "ec" or src == codigo:
                e["propio"] = src
        otras = [o["name"] for o in d.get("options", []) + d.get("commemorations", [])]
        if otras:
            e["op"] = otras
        if d.get("transferred_from"):
            e["tr"] = d["transferred_from"]
        dias[d["date"]] = e
    return dias


def main(origen):
    indice = []
    for codigo, (nombre, propio) in CALENDARIOS.items():
        anios = []
        for f in sorted((origen / codigo).glob(f"{codigo}-*.json")):
            anio = f.stem.rsplit("-", 1)[1]
            dias = convertir(json.loads(f.read_text(encoding="utf-8")), codigo)
            (DESTINO / f"{codigo}-{anio}.js").write_text(
                "(window.CALENDARIO = window.CALENDARIO || {})[%s] = %s;\n"
                % (json.dumps(anio), json.dumps(dias, ensure_ascii=False, separators=(",", ":"))),
                encoding="utf-8")
            anios.append(int(anio))
        e = {"codigo": codigo, "nombre": nombre, "archivo": codigo, "anios": anios}
        if not propio:
            e["sin_propio"] = True  # LitCal no tiene su calendario propio: se usa el general de Ecuador
        indice.append(e)
        print(codigo, anios[0] if anios else "-", "…", anios[-1] if anios else "-")
    # Daule: archivos existentes (daule-AAAA.js), no se regeneran aquí
    anios = sorted(int(p.stem.split("-")[1]) for p in DESTINO.glob("daule-*.js"))
    indice.insert(1 + list(CALENDARIOS).index("ec-sel"),
                  {"codigo": "ec-dau", "nombre": "Diócesis de Daule", "archivo": "daule", "anios": anios})
    lineas = ",\n".join("  " + json.dumps(e, ensure_ascii=False) for e in indice)
    (DESTINO / "index.json").write_text(
        '{"formato": 1, "fuente": "LitCal (Manna)", "calendarios": [\n' + lineas + "\n]}\n", encoding="utf-8")


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
