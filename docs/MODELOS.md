# Usar modelos propios

El espacio Modelos lee una carpeta con un catálogo `areas.json` y, por cada área, un DXF y un archivo de sólidos. Para abrir la tuya, cierra la aplicación e indica la carpeta:

```sh
DRAWINGS_MODELS_DIR="/ruta/a/mis-modelos" "/Applications/Drawings Preview.app/Contents/MacOS/DrawingsPilot"
```

El ejemplo completo es [`scripts/generate-demo-models.py`](../scripts/generate-demo-models.py).

## `areas.json`

```json
{
  "project": "Mi proyecto",
  "units": "mm",
  "areas": [
    {"code": "A-01", "title": "Sala", "reference": "Lámina A-101",
     "plan": "A-01.dxf", "solids": "A-01.solids.json", "assumed": false}
  ]
}
```

`assumed: true` señala que las dimensiones no están confirmadas.

## Plano 2D

DXF de texto con `$INSUNITS` en pulgadas, pies, mm, cm o m. Se leen `LINE`, `LWPOLYLINE` (los arcos se dibujan como cuerdas), `CIRCLE`, `ARC`, `TEXT` y `MTEXT`. El límite es de 64 MB.

## Sólidos 3D

Cajas en milímetros, con X al este, Y al norte y Z desde el piso terminado:

```json
{
  "units": "mm",
  "materials": {"muro": {"name": "Muro", "spec": "150 mm", "color": [0.6, 0.6, 0.6, 1]}},
  "solids": [
    {"material": "muro", "name": "Muro oeste", "group": "Estructura",
     "center": [-75, 3000, 1500], "size": [150, 6000, 3000], "yaw": 0, "source": "plano"}
  ]
}
```

`source` puede ser `plano`, `especificacion` o `representativo`; este último se muestra como no apto para medir. `yaw` es el giro en planta en grados y `note` es opcional.
