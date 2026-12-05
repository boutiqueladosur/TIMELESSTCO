# TIMELESSTCO — frontend aislado

## Ejecutar
`python -m http.server 8000` y abrir http://localhost:8000.

## Contrato comercial H09 — NO REINTRODUCIR
El carrito es una solicitud de disponibilidad: no limita cantidades al stock positivo, no reserva ni descuenta inventario. Conserva la cantidad al recargar y en el mensaje. Los productos agotados o inactivos no se agregan. Solo se admiten cantidades enteras positivas representables de forma segura.

Antes de integrar cambios ejecutar `node --check js/store.js` y `node tests/h09-regression.mjs`. El workflow valida estos controles en push y pull request. Para bloquear merges fallidos es necesario configurar protección de rama y requerir el check H09 (no configurado desde esta sesión).

## Alcance
Diseño marfil aprobado en PREVIEW e497f95c, con logo original local. Datos e imágenes de catálogo ficticios; foto de campaña pendiente. Sin Supabase ni envío externo de WhatsApp. CSP y noindex conservados. Noindex no restringe acceso. El sitio comercial y DNS no se modifican.

## Validación manual pendiente para cada revisión
Navegador móvil/escritorio, agregar 12 unidades a producto con stock 4, incrementar, disminuir, recargar, verificar subtotal y mensaje, vaciar/deshacer, agotados, teclado/foco, filtros, galería, scroll, CSP y consola. Las pruebas de lógica no sustituyen navegador real. Validar Pages antes de aprobar despliegue. No publicar datos ficticios ni habilitar checkout sin validación legal y backend.

## Accesibilidad y portada
Foco visible de alto contraste y botón Arriba con texto oscuro. Portada marfil sin solicitud de imagen ausente; añadir foto local y velo claro cuando exista el archivo definitivo. Las pruebas VM ejecutan el script completo sin disparar DOMContentLoaded, verifican H09, aria-pressed, inert y bloqueo del checkout. No sustituyen pruebas de navegador.
