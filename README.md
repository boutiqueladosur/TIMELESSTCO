# TIMELESSTCO — frontend aislado

Ejecutar desde esta carpeta: python -m http.server 8000
Abrir http://localhost:8000 en el navegador.

Datos ficticios. Sin Supabase ni envío WhatsApp. Textos legales provisionales.
Validación: node --check js/store.js correcto. Chromium bloqueó navegación local (ERR_BLOCKED_BY_ADMINISTRATOR); pruebas funcionales pendientes.

## SEO y alojamiento
La vista de desarrollo conserva noindex, nofollow en el HTML inicial. No se emiten canonical comercial, sitemap ni JSON-LD de productos ficticios. Noindex no es control de acceso. No bloquear el rastreo de la página mediante robots.txt si se necesita que los buscadores lean noindex.
Cloudflare Pages: sitio estático, sin comando de compilación, directorio de salida raíz, sin dominio personalizado, Workers ni Analytics. No se modifica DNS comercial. Revisar CSP y comportamiento real antes de activar cualquier servicio adicional.
Producción (pendiente): generar HTML indexable, canonical, Open Graph, sitemap y datos estructurados a partir de productos reales y URLs de fichas permanentes; comprobar disponibilidad, precios CLP, imágenes y aprobación legal. No habilitar indexación mediante JavaScript ni por un único booleano. Validar y aprobar el corte por separado.
