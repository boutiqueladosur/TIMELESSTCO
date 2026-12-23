# Vista previa aislada

Este cambio requiere un alojamiento HTTPS independiente. El editor queda sin
vista previa hasta configurar ambos orígenes. La tienda pública sigue funcionando.

## Configuración

1. Crea un proyecto de Cloudflare Pages para la vista previa. Conserva el
   dominio comercial actual y utiliza inicialmente el subdominio pages.dev.
2. En preview-settings.js indica el origen exacto del panel y el de Pages.
   Usa únicamente HTTPS, sin rutas ni barra final. Deben ser distintos.
3. Configura el comando de compilación `python3 scripts/build-preview.py`
   y el directorio de salida `preview-dist`. El mismo archivo de configuración
   debe estar desplegado en el panel y en la vista previa.
4. Publica primero la vista previa y luego el panel actualizado. No publiques
   el repositorio completo como vista previa. El script excluye admin.html.
5. Ejecuta `node --test tests/preview-bridge.test.cjs`. Comprueba PC, tablet,
   móvil, cambios sin publicar, comparación, actividad e inactividad.
   Verifica también el rechazo de mensajes de otro origen y otra ventana.

El archivo _headers generado restringe frame-ancestors al origen del panel.
La restricción funciona mediante cabeceras HTTP de Pages. Los borradores viajan
solo al origen configurado. No agregues secretos ni sesiones del panel al sitio
de vista previa. Los mensajes de actividad son señales de interfaz y no sustituyen
la validación de sesión del servidor.

El origen de GitHub Pages abarca todas las rutas del mismo usuario. En el
lanzamiento conviene servir el panel desde un origen dedicado si se necesita
aislar también otros sitios de ese usuario.
