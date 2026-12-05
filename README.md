# TIMELESSTCO — frontend aislado

Ejecutar desde esta carpeta:

```sh
python -m http.server 8000
```

Abrir http://localhost:8000 en el navegador.

Datos ficticios. Sin Supabase ni envío externo por WhatsApp. Textos legales provisionales.

## Estado del frontend
- Carrito flotante con una única bandera de descarte, reiniciada al vaciar y conservada al deshacer.
- Validación local de cantidades y consulta asistida de disponibilidad; H09 (bloqueo visual por stock máximo) descartado por decisión comercial.
- Contención vertical del drawer y vista previa de WhatsApp; desplazamiento del panel completo en ventanas bajas.
- Aislamiento del fondo mediante `inert` cuando existe soporte nativo, trampa y devolución del foco.
- Reserva estable del espacio de la barra de desplazamiento mediante `scrollbar-gutter: stable`.
- Categorías de escritorio y móvil sincronizadas con `aria-pressed`.
- Visibilidad de «↑ Arriba» mediante IntersectionObserver, conservando el umbral de 240 px y respaldo por scroll/resize cuando no existe soporte.
- Catálogo sin librerías externas, carga diferida de imágenes y galería cancelable.

## Validación
El despliegue n.º 30 de GitHub Pages (commit 112efa4, H11) finalizó correctamente. Esta referencia es anterior a H12–H15. Verificar el despliegue de la revisión actual en Actions.
La grabación del usuario permitió comprobar visualmente el ciclo básico del carrito flotante antes de H10–H15. Las pruebas completas de teclado, accesibilidad, consola, CSP, móvil y rendimiento siguen pendientes. La ejecución histórica de `node --check js/store.js` fue correcta; repetir en cada revisión. Una compilación exitosa de Pages no sustituye pruebas funcionales.

## SEO y alojamiento
La vista de desarrollo conserva `noindex, nofollow` en el HTML inicial. No se emiten canonical comercial, sitemap ni JSON-LD de productos ficticios. Noindex no es control de acceso. No bloquear el rastreo de la página mediante robots.txt si se necesita que los buscadores lean noindex.
Alojamiento vigente: GitHub Pages, repositorio independiente. Cloudflare Pages es una opción futura, sin comando de compilación, directorio de salida raíz, sin dominio personalizado, Workers ni Analytics previstos en esta etapa. No se modifica DNS comercial.
Producción (pendiente): generar HTML indexable, canonical, Open Graph, sitemap y datos estructurados a partir de productos reales y URLs de fichas permanentes; comprobar disponibilidad, precios CLP, imágenes y aprobación legal. Revisar CSP, autenticación, RLS y almacenamiento al incorporar backend. No habilitar indexación mediante JavaScript ni por un único booleano. Validar y aprobar el corte por separado.
