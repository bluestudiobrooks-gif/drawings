# Arquitectura

Drawings es una aplicación nativa de macOS en Swift (SwiftUI, AppKit, PDFKit y SceneKit), sin dependencias de terceros.

| Archivo en `apps/macos/Sources` | Responsabilidad |
| --- | --- |
| `Domain.swift` | Conjuntos, revisiones, láminas, marcas, calibraciones y sus reglas |
| `LibraryStore.swift` | Biblioteca local: originales por SHA-256, índice y respaldo del índice anterior |
| `WorkspaceModel.swift` | Casos de uso y estado de la interfaz |
| `PDFCanvas.swift`, `PDFRuler.swift`, `PDFVectorScan.swift` | Visor PDF, regla y extracción de trazos vectoriales |
| `CADDrawing.swift` | Lector DXF e imán de medición |
| `ModelsSpace.swift`, `ModelPlanView.swift`, `Model3DView.swift` | Espacio Modelos en 2D y 3D |
| `Fixtures.swift`, `PilotSelfTest.swift`, `ModelSelfTest.swift` | Planos sintéticos y pruebas |

## Reglas

- **Originales inmutables.** Un PDF importado se copia y se identifica por su hash; anotar nunca lo reescribe.
- **Importación en dos pasos.** Primero se confirma el archivo y después su referencia en el índice. Una interrupción puede dejar un archivo sin referencia, nunca una referencia a un archivo incompleto.
- **Marcas ancladas al documento.** Usan puntos PDF, con origen inferior izquierdo y antes de la rotación, y pertenecen a una revisión concreta.
- **Unidades explícitas.** Un DXF sin `$INSUNITS` se rechaza. En PDF, la escala sale de una calibración, de una elección del usuario o de un rótulo único, en ese orden.
- **Trabajo pesado fuera de la interfaz.** Importar, indexar y extraer trazos ocurre en segundo plano.
- **Todo local.** La aplicación no envía planos ni datos a ningún servidor.

El modelo conceptual completo está en [DOMINIO.md](DOMINIO.md) y los objetivos de rendimiento en [CALIDAD.md](CALIDAD.md).
