# Drawings

Visor de planos y modelos para macOS: navega láminas, compara revisiones, mide con una regla que se ajusta al dibujo y exporta con marcas. Todo queda en tu equipo.

*A local, read-only viewer for construction drawings on macOS: browse PDF sheets, compare revisions, measure with a snapping ruler, and inspect DXF plans in 2D and 3D. The interface is in Spanish.*

> **Preview 0.2.** Software en desarrollo. Verifica toda medida contra la emisión vigente antes de cortar, comprar o construir.

## Qué hace

- Abre PDF de varias láminas, con índice, búsqueda de texto y favoritos.
- Conserva cada revisión y las compara lado a lado.
- Añade marcas y notas sin modificar el PDF original, y exporta una copia con ellas.
- Mide sobre el PDF según la escala del rótulo o una cota que calibres.
- Muestra modelos por área en 2D (DXF) y 3D, con medición en milímetros y pies-pulgadas.

## Instalar

Requiere macOS 14 o posterior.

1. Descarga `Drawings-Preview-macOS.zip` desde la sección **Releases** de este repositorio y descomprímelo.
2. Mueve `Drawings Preview.app` a Aplicaciones y ábrela.
3. La aplicación no está notarizada por Apple, así que macOS la bloqueará la primera vez. Si confías en ella, ve a **Ajustes del Sistema → Privacidad y seguridad** y pulsa **Abrir igualmente**.

Si prefieres no hacerlo, compílala tú.

## Compilar

Necesitas Xcode y Python 3. No hay más dependencias.

```sh
./scripts/build-macos.sh
./scripts/test.sh
open "artifacts/Drawings Preview.app"
```

## Primeros pasos

La primera vez se abre «Casa del patio», un proyecto sintético para probar. Para usar tus planos, pulsa **Abrir PDF** (⌘O). Cuando recibas una versión nueva, usa **Importar revisión** (⇧⌘O).

| Acción | Atajo |
| --- | --- |
| Lámina anterior / siguiente | ← / → |
| Ajustar lámina | ⌘0 |
| Comparar revisiones | ⇧⌘D |
| Exportar PDF con marcas | ⇧⌘E |
| Imprimir | ⌘P |
| Modo presentación | ⇧⌘F |

Para ver tus propios modelos, consulta [docs/MODELOS.md](docs/MODELOS.md).

## Tus datos

Los PDF se copian a `~/Library/Application Support/DrawingsPreview`. La aplicación no usa cuentas ni envía datos a ningún servidor. Para borrar todo, cierra la aplicación y elimina esa carpeta.

## Límites

- Las revisiones se emparejan por posición y deben tener el mismo número de láminas.
- No hay OCR: la búsqueda y la regla con imán necesitan PDF con texto y trazos vectoriales.
- La comparación es lado a lado, sin detección automática de cambios.
- RFI Arena aparece en la interfaz como área futura; todavía no funciona.
- Solo hay versión para macOS. No se ha medido el rendimiento con paquetes grandes.

## Más información

[Arquitectura](docs/ARQUITECTURA.md) · [Modelo de dominio](docs/DOMINIO.md) · [Objetivos de calidad](docs/CALIDAD.md) · [Contribuir](CONTRIBUTING.md)

Licencia [MIT](LICENSE).
