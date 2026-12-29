#!/usr/bin/env python3
"""Genera los modelos sintéticos de demostración: DXF 2D + sólidos 3D, ambos en mm.

Uso: generate-demo-models.py <directorio_salida>

La geometría es inventada y no corresponde a ninguna obra. Sirve también como
ejemplo del formato que lee el espacio Modelos (ver docs/MODELOS.md).
Solo usa la biblioteca estándar de Python.
"""
import json
import sys
from pathlib import Path

if len(sys.argv) != 2:
    raise SystemExit(__doc__)
out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)

WALL, HEIGHT = 150.0, 3000.0                 # espesor de muro, cara inferior de cubierta
SLAT_W, SLAT_H, SLAT_Z = 40.0, 90.0, 2600.0  # sección y cara inferior del listón
SLAT_STEP, SLAT_INSET = 300.0, 100.0

LAYERS = {"MUROS": 7, "LIMITE": 8, "LISTONES": 30, "LUMINARIAS": 4, "TEXTOS": 3}
MATERIALS = {
    "liston": {"name": "Listón de madera", "spec": "40 × 90 mm cada 300 mm", "color": [0.86, 0.66, 0.42, 1]},
    "muro": {"name": "Muro", "spec": "150 mm", "color": [0.62, 0.62, 0.64, 0.9]},
    "losa": {"name": "Cubierta", "spec": "Cara inferior +3000 mm", "color": [0.75, 0.77, 0.80, 0.18]},
    "piso": {"name": "Piso terminado", "spec": "Referencia ±0", "color": [0.40, 0.42, 0.45, 0.10]},
    "luminaria": {"name": "Luminaria lineal", "spec": "80 mm de ancho", "color": [0.35, 0.85, 0.95, 1]},
}
AREAS = [("DM-01", "estancia", "Estancia", 9000.0, 6000.0), ("DM-02", "estudio", "Estudio", 6000.0, 4500.0)]


class DXF:
    def __init__(self):
        self.entities = []

    def line(self, layer, x1, y1, x2, y2):
        self.entities += [0, "LINE", 8, layer, 10, x1, 20, y1, 11, x2, 21, y2]

    def rect(self, layer, x1, y1, x2, y2):
        for a, b, c, d in [(x1, y1, x2, y1), (x2, y1, x2, y2), (x2, y2, x1, y2), (x1, y2, x1, y1)]:
            self.line(layer, a, b, c, d)

    def text(self, layer, x, y, height, value):
        self.entities += [0, "TEXT", 8, layer, 10, x, 20, y, 40, height, 1, value]

    def finish(self):
        head = [0, "SECTION", 2, "HEADER", 9, "$INSUNITS", 70, 4, 0, "ENDSEC",
                0, "SECTION", 2, "TABLES", 0, "TABLE", 2, "LAYER"]
        for name, color in LAYERS.items():
            head += [0, "LAYER", 2, name, 70, 0, 62, color, 6, "CONTINUOUS"]
        head += [0, "ENDTAB", 0, "ENDSEC", 0, "SECTION", 2, "ENTITIES"]
        return "\n".join(str(v) for v in head + self.entities + [0, "ENDSEC", 0, "EOF"]) + "\n"


def box(material, name, group, lo, hi, source="plano", note=None):
    item = {"material": material, "name": name, "group": group,
            "center": [(a + b) / 2 for a, b in zip(lo, hi)], "size": [b - a for a, b in zip(lo, hi)],
            "yaw": 0.0, "source": source}
    if note:
        item["note"] = note
    return item


manifest = []
for code, key, title, W, D in AREAS:
    dxf, solids = DXF(), []
    # El origen es la esquina interior suroeste; el lado sur queda abierto.
    walls = {"Muro oeste": (-WALL, 0.0, 0.0, D + WALL), "Muro este": (W, 0.0, W + WALL, D + WALL), "Muro norte": (0.0, D, W, D + WALL)}
    for name, (x1, y1, x2, y2) in walls.items():
        dxf.rect("MUROS", x1, y1, x2, y2)
        solids.append(box("muro", name, "Estructura", (x1, y1, 0), (x2, y2, HEIGHT)))
    dxf.line("LIMITE", 0.0, 0.0, W, 0.0)
    solids.append(box("piso", "Piso terminado", "Referencia", (-WALL, 0, -10), (W + WALL, D + WALL, 0)))
    solids.append(box("losa", "Cubierta", "Estructura", (-WALL, 0, HEIGHT), (W + WALL, D + WALL, HEIGHT + 200), "representativo", "Espesor representativo"))
    for k in range(1, round(W / SLAT_STEP)):
        x = k * SLAT_STEP
        x1, y1, x2, y2 = x - SLAT_W / 2, SLAT_INSET, x + SLAT_W / 2, D - SLAT_INSET
        dxf.rect("LISTONES", x1, y1, x2, y2)
        solids.append(box("liston", f"Listón L{k}", "Plafón", (x1, y1, SLAT_Z), (x2, y2, SLAT_Z + SLAT_H)))
    for i, x in enumerate((W / 4 + SLAT_STEP / 2, W * 3 / 4 - SLAT_STEP / 2), 1):
        dxf.rect("LUMINARIAS", x - 40, D / 4, x + 40, D * 3 / 4)
        solids.append(box("luminaria", f"Luminaria {i}", "Instalaciones", (x - 40, D / 4, 2750), (x + 40, D * 3 / 4, 2810), "representativo", "Altura representativa"))
    dxf.text("TEXTOS", 0, -500, 200, f"{code} {title} - DEMO")
    stem = f"{code}-{key}"
    (out / f"{stem}.dxf").write_text(dxf.finish(), encoding="utf-8")
    (out / f"{stem}.solids.json").write_text(json.dumps({"units": "mm", "materials": MATERIALS, "solids": solids}, ensure_ascii=False), encoding="utf-8")
    manifest.append({"code": code, "title": title, "reference": "Geometría sintética", "plan": f"{stem}.dxf", "solids": f"{stem}.solids.json", "assumed": False})

(out / "areas.json").write_text(json.dumps({"project": "Casa del patio · Demostración", "units": "mm", "areas": manifest}, indent=2, ensure_ascii=False), encoding="utf-8")
print(f"{len(manifest)} modelos de demostración generados en {out}")
