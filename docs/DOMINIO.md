# Modelo de dominio inicial

Estado: contrato conceptual; el Preview implementa solo una parte (conjuntos, revisiones, láminas, marcas, favoritos y calibraciones). Todos los registros incluyen un identificador estable; los cambios auditables incluyen autor, fecha y versión. Las fechas del cliente se conservan como evidencia, sin usarlas como único orden de publicación compartida.

## Entidades

| Entidad | Significado | Datos principales |
| --- | --- | --- |
| Project | Contexto de trabajo | Nombre, disciplinas, unidades por defecto, miembros |
| SourceAsset | Original inmutable | Hash SHA-256, tamaño, tipo detectado, ubicación, nombre recibido |
| Document | Identidad lógica de un documento | Proyecto, título, tipo; independiente de cada archivo recibido |
| DocumentRevision | Versión concreta de un documento | Document, SourceAsset, etiqueta, origen, fecha recibida |
| Sheet | Identidad estable de una lámina | Proyecto, disciplina, número y título; metadatos versionados |
| SheetRevision | Contenido concreto de una lámina | Sheet, DocumentRevision, página o layout, etiqueta y geometría de página |
| IssueSet | Emisión de un conjunto de láminas | Propósito, estado, fecha, autor, manifiesto de SheetRevision |
| Markup | Observación editable | SheetRevision, geometría, estilo, autor, estado y versión |
| Calibration | Relación entre página y medidas | SheetRevision, región, puntos de referencia, unidad, transformación |
| Comparison | Relación de dos revisiones | Revisiones A/B, transformaciones, parámetros y validación de alineación |
| ModelRevision | Versión de un modelo | DocumentRevision, unidades, origen, metadatos y versión del adaptador |
| Rfi | Solicitud de información | Número por proyecto, asunto, estado, responsables y vencimiento |
| RfiMessage | Pregunta, respuesta o aclaración | Rfi, autor, cuerpo, adjuntos y referencias exactas |
| Transmittal | Entrega a destinatarios | IssueSet, destinatarios, manifiesto y eventos de distribución |
| AuditEvent | Hecho verificable | Actor, operación, entidad, versión anterior/nueva y tiempo registrado |

Los índices de página se almacenan desde cero; la interfaz muestra numeración humana desde uno. Un PDF de 200 páginas tiene un original, una revisión de documento y hasta 200 revisiones de lámina; no necesita 200 copias del mismo archivo.

## Identidad y revisiones

El número `A-101` identifica una lámina dentro de su contexto; no es una clave global. Una disciplina, edificio o paquete puede reutilizar numeración. El emparejamiento al importar utiliza contexto, metadatos y similitud como sugerencias. Los casos ambiguos quedan pendientes de resolver.

No existe un único campo universal `latest` que resuelva todos los usos. Se distinguen revisión recibida más reciente, borrador de trabajo y revisión emitida para un propósito. Para una emisión concreta, la vigencia la determina su manifiesto explícito.

Estados de una emisión: `draft → in_review → issued → withdrawn`. Una devolución de revisión produce un nuevo borrador o versión del borrador con historial. El manifiesto se congela al emitir; retirar conserva el contenido y agrega un motivo. Sustituir una emisión requiere una nueva emisión con relación a la anterior.

## Invariantes

1. Un SourceAsset nunca cambia de contenido bajo el mismo hash.
2. Toda SheetRevision apunta a contenido existente, página o layout válido y proyecto consistente.
3. Toda etiqueta de revisión es metadato; no determina por orden alfabético cuál es vigente.
4. Una emisión no contiene dos revisiones de la misma lámina. Antes de emitir se valida que todo su contenido esté disponible y autorizado.
5. Una anotación conserva su revisión de origen. Migrarla a otra revisión crea una relación y una transformación revisable, preservando el origen.
6. La edición de una anotación usa su versión esperada; un conflicto no se resuelve por el último reloj recibido.
7. Una respuesta RFI emitida se conserva. Una corrección se agrega como mensaje posterior.
8. Una comparación siempre conserva A, B y la transformación usada. Cambiar parámetros produce una nueva versión del resultado derivado.
9. La revisión interna de un editor externo no es una SheetRevision ni una emisión de Drawings.
10. Retirar una emisión no elimina la evidencia de que se entregó anteriormente.

## Referencias espaciales

Una referencia 2D contiene `sheetRevisionId`, geometría en espacio de página y versión de la transformación canónica. Puede incluir el ID de una anotación y una captura como derivado. La captura acompaña al vínculo; no lo sustituye.

Una referencia 3D contiene `modelRevisionId`, identificador de objeto si el formato lo permite, punto o región, cámara y plano de corte. Los IDs de entidades pueden cambiar al reexportar: cualquier migración entre modelos debe registrar cómo se estableció la correspondencia.

Una calibración declara su región y la transformación admitida. Dos puntos pueden establecer una escala uniforme, pero no justifican corregir distorsión anisotrópica o perspectiva de un escaneo. Las zonas sin calibrar muestran medidas en papel o indican que necesitan calibración.

## RFI Arena

Estados propuestos: `draft → open → answered → closed`, con `cancelled` desde estados activos y reapertura auditada hacia `open`. Publicar una respuesta no cierra automáticamente la RFI. El responsable autorizado valida su cierre.

Los mensajes contienen referencias a revisiones exactas, aun si después se emiten otras. La búsqueda debe permitir recuperar el historial y mostrar cuándo una referencia pertenece a una revisión anterior. Las notificaciones y entregas son operaciones registradas por separado del guardado de un borrador.

## Ejemplo de revisión parcial

Una emisión E01 contiene A-101/R1 y A-102/R1. Después llega un PDF que modifica solo A-101. Se importa su original, se confirma la correspondencia y se crea A-101/R2. La emisión E02 puede contener A-101/R2 y A-102/R1. E01 mantiene su manifiesto, y una RFI sobre A-101/R1 sigue abriendo esa revisión.

Este escenario, junto con importaciones interrumpidas y emisiones concurrentes, será parte de las pruebas del dominio cuando se implemente.
