# Rendimiento, fidelidad y precisión

Estado: **presupuestos propuestos, sin mediciones todavía**. Se revisarán tras el primer benchmark. Ninguna cifra es una promesa pública de capacidad.

## Condiciones de referencia

Para escritorio, comenzar con un equipo de 16 GB de RAM, SSD y GPU integrada, pantalla de 60 Hz y viewport de aproximadamente 1920 × 1080 píxeles lógicos. Registrar modelo exacto, CPU, GPU, SO, densidad y modo de energía; no comparar equipos distintos como si fueran una misma línea base.

El corpus inicial cubrirá un paquete de 200 láminas PDF de hasta 500 MB, páginas vectoriales densas, transparencias, fuentes incrustadas, hojas mixtas y escaneos. Agregar un conjunto de estrés de 1.000 láminas. El número de páginas y el peso del archivo no explican solos la complejidad; registrar dimensiones, primitivas aproximadas y resolución de imágenes por caso.

Las pruebas móviles requieren sus propios dispositivos y presupuestos, todavía pendientes. El objetivo de escritorio no se traslada automáticamente a teléfonos o tabletas.

## Presupuestos iniciales de escritorio

| Medida | Objetivo propuesto | Inicio y fin |
| --- | --- | --- |
| Primera lámina útil, archivo local y arranque frío | p95 ≤ 2 s | Aceptar apertura → vista legible al ajuste inicial, anotando si es preliminar |
| Refinamiento inicial | p95 ≤ 5 s | Aceptar apertura → región visible a resolución objetivo |
| Cambio a lámina adyacente precargada | p95 ≤ 100 ms | Acción → primer frame útil de esa lámina |
| Cambio sin caché de lámina | p95 ≤ 1 s | Acción → vista útil; índice del documento ya disponible |
| Respuesta visual a pan o zoom | p95 ≤ 50 ms | Entrada → composición con transformación de cámara actualizada |
| Tiempo de frame durante navegación | p95 ≤ 16,7 ms; p99 ≤ 33,3 ms | Frames presentados durante el gesto, incluyendo espera de presentación |
| Búsqueda de metadatos con índice listo | p95 ≤ 100 ms | Consulta → primeros resultados utilizables |
| Confirmación de guardado local | p95 ≤ 500 ms | Terminar edición → transacción durable confirmada |
| Memoria de la aplicación | Pico ≤ 1,5 GB en corpus base | Suma de procesos de la app y trabajadores; registrar GPU aparte |
| Estabilidad de memoria | Sin crecimiento sostenido tras estabilizar caché | 30 minutos de navegación repetida con patrón fijo |

Medir por separado arranque del proceso, apertura del archivo, parseo, primera vista, resolución final e indexación completa. No declarar apertura instantánea mostrando un lienzo vacío o una miniatura ilegible.

El presupuesto de caché CPU/GPU será una fracción configurable del límite de memoria. No fijar el mismo número en todos los dispositivos. Los trabajos visibles tienen prioridad sobre prefetch, OCR y comparación.

## Protocolo de benchmark

1. Fijar versión de aplicación, motor, configuración y hashes del corpus.
2. Separar ejecución fría y caliente. Explicar si se controló la caché del SO; borrar solo caché de la app no equivale a una lectura física fría.
3. Para aperturas, realizar al menos 30 ejecuciones independientes por caso y publicar muestras, p50, p95, máximo y dispersión; ampliar muestras si la decisión es incierta.
4. Para interacción, repetir un recorrido fijo de al menos 60 segundos en varias ejecuciones, conservando tiempos de frame y entrada.
5. Registrar RSS de procesos, memoria GPU disponible, picos, cancelaciones y errores.
6. Repetir con indexación, comparación o importación de fondo para medir interferencia.
7. Conservar resultados en un formato legible por máquina, con hardware, caso, condiciones y unidades.

Tras establecer una línea base, una regresión relativa superior al 10% en una métrica crítica exige investigación considerando la variabilidad; no sustituye el cumplimiento del presupuesto absoluto. No adoptar decisiones de motor con un único archivo o con solo el promedio.

## Fidelidad visual

El corpus debe probar líneas finas, grosores, guiones, textos rotados, fuentes, símbolos, transparencias, recortes, capas, escalas, hojas grandes y contenido raster. Comparar con salidas de referencia inspeccionadas, no únicamente con la versión anterior de nuestro motor.

La comparación de píxeles ayuda a detectar regresiones, pero requiere tolerancias por antialiasing y plataforma. Una revisión visual debe distinguir diferencias cosméticas de pérdida de texto, geometría o significado.

## Medición y geometría

- Las conversiones de página a pantalla y vuelta deben conservar una posición dentro de 0,25 píxeles lógicos en el rango de zoom ensayado.
- Las medidas se verifican contra segmentos, áreas y unidades de referencia, con casos métricos e imperiales.
- La precisión de visualización decimal se separa de la tolerancia geométrica.
- La precisión física de un escaneo depende del origen y de la calibración; no se garantiza con más decimales.

## Impresión y exportación

Validar tamaño físico de página, cajas, rotación, selección de hojas, escala, estilos y anotaciones. En exportaciones vectoriales de referencia, proponer error de escala ≤ 0,1% en segmentos conocidos; medir por separado el tamaño final en papel. El controlador, el modo de ajuste y el plotter pueden modificar el resultado físico.

Reabrir cada salida de prueba con un lector independiente, comprobar contenido y medir dimensiones. Ensayar papel mixto y casos de recorte. Una salida con escala incorrecta o elementos ausentes bloquea la entrega de esa funcionalidad, aunque el renderizado sea rápido.

## Fiabilidad

Probar cierre abrupto durante importación y guardado, falta de espacio, archivo corrupto, fuente ausente, fallo de un trabajador y desconexión durante una entrega. La recuperación debe preservar el último estado confirmado y distinguir contenido parcial de contenido listo.
