# Identificar textos de la tienda
El editor permite buscar por etiqueta o contenido, localizar un texto desde su campo
y seleccionar elementos directamente en la vista previa. La selección funciona
solo con mensajes entre los orígenes configurados. El título de portada se edita
en Portada. Ver publicado desactiva los resaltados.

## Despliegue
1. Generar la vista previa con `python3 scripts/build-preview.py`.
2. Subir el contenido de `preview-dist` a Cloudflare Pages. Incluir `_headers`.
3. Integrar los cambios del panel en GitHub después de actualizar la vista previa.
4. Comprobar selección, búsqueda, comparación y dispositivos en el panel.

Pruebas locales
- `node --test tests/preview-bridge.test.cjs tests/preview-inspector.test.cjs`
- `node tests/visual-inspector.e2e.cjs` requiere Playwright y Chromium.
  Se puede indicar el ejecutable mediante `CHROMIUM_PATH`.
