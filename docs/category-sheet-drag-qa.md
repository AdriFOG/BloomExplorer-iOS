# QA: categorías y arrastre entre paneles

Cambios pendientes de validar con Xcode y un iPhone (instalación nativa y dentro de BloomBox).
No se requiere una carpeta personal: crear dos carpetas de prueba con archivos pequeños.

## Categorías
- Abrir Imágenes, Música, Documentos y Todos desde Inicio: la hoja modal debe dejar ver el fondo desenfocado de Inicio; no debe aparecer el explorador vacío debajo.
- Cerrar con el botón y deslizando: regresar a Inicio. Abrir un archivo y volver a la lista; Mostrar en su carpeta debe abrir la ubicación autorizada exacta.
- Probar Claro, Oscuro, Sistema y Reducir transparencia: contraste y fondo opaco al reducir transparencia.
- Cerrar y reabrir mientras se escanea una carpeta grande: ninguna tanda de la búsqueda cancelada debe aparecer en la búsqueda siguiente.

## Arrastre
- Deslizar directamente el asa (tres líneas), en lista y cuadrícula; el resto de la fila conserva toque, menú y acciones.
- Dividir pantalla; arrastrar uno y varios archivos del primer panel al segundo y a la inversa, tanto a una carpeta visible como al espacio vacío del panel. Comprobar resaltado, nombre del destino, vibración y vista flotante. Copiar conserva original; Mover lo retira únicamente tras completar la operación existente.
- Arrastrar un archivo sobre una subcarpeta del mismo panel; acercar dedo a ambos bordes para auto-desplazar. Filas fuera del área visible nunca son destinos.
- Abrir la misma raíz en ambos paneles: una carpeta de iCloud añadida debe resaltarse solo en el panel bajo el dedo.
- Intentar soltar una carpeta en sí misma, una descendiente, fuera de ambos paneles o cancelar el diálogo; no se debe encolar operación.
- Interrumpir arrastre con cambio de app/gesto cancelado: la sombra y el resaltado desaparecen, sin mover archivos.
- La bóveda sigue usando el diálogo y ruta cifrada existente, nunca la copia ordinaria. No probar con documentos privados reales.

Build 63 device regression: Home category sheet appeared as opaque grey. Follow-up removes the NavigationStack layer for Home categories only, retains native modal close/reveal, and uses the shared Home backdrop with a translucent base over ultra-thin material. Header, filters and search retain contrast; Reduce Transparency stays opaque. Confirm visible green/blue glow on a real device in dark and light mode, and confirm preview and reveal behavior.
