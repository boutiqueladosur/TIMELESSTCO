const ENV_CONFIG = Object.freeze({
  IS_PRODUCTION: false,
  LEGAL_APPROVED_FOR_PROD: false,
  WHATSAPP_NUMBER: null,
  CART_STORAGE_KEY: 'tco_cart_v2'
});

const CATEGORY_LABELS = Object.freeze({
  'cat-carteras': 'Carteras',
  'cat-bolsos': 'Bolsos',
  'cat-mochilas': 'Mochilas'
});

function createLocalMockAsset(label, bgHex, accentHex) {
  const svg = `
    <svg xmlns="http://www.w3.org/2000/svg" width="896" height="1200" viewBox="0 0 896 1200">
      <rect width="896" height="1200" fill="${bgHex}"/>
      <rect x="64" y="64" width="768" height="1072" fill="none" stroke="${accentHex}" stroke-width="3" opacity="0.45"/>
      <text x="448" y="580" font-family="Georgia, serif" font-size="38" fill="${accentHex}" text-anchor="middle">${label}</text>
      <text x="448" y="630" font-family="sans-serif" font-size="22" fill="${accentHex}" opacity="0.7" text-anchor="middle">896 × 1200 px · Muestra Local</text>
    </svg>
  `.trim();
  return `data:image/svg+xml;charset=UTF-8,${encodeURIComponent(svg)}`;
}

const LEGAL_DOCUMENTS = Object.freeze({
  terminos: {
    approved: false,
    title: 'Términos y Condiciones (Borrador No Aprobado)',
    body: 'DOCUMENTO PROVISIONAL — NO APTO PARA PRODUCCIÓN.\n\nLas compras en TIMELESS TCO se gestionan mediante consulta asistida por WhatsApp. El envío del detalle desde el carrito no constituye reserva automática ni cobro en línea.\n\nPendiente de completar antes de publicar: razón social, RUT, domicilio comercial y correo oficial.'
  },
  privacidad: {
    approved: false,
    title: 'Política de Privacidad (Borrador No Aprobado)',
    body: 'DOCUMENTO PROVISIONAL — NO APTO PARA PRODUCCIÓN.\n\nTIMELESS TCO utiliza almacenamiento local del navegador únicamente para conservar la selección temporal del carrito.\n\nPendiente de completar antes de publicar: identidad del responsable del tratamiento y canal de ejercicio de derechos.'
  },
  envios: {
    approved: false,
    title: 'Políticas de Despacho y Cambios (Borrador No Aprobado)',
    body: 'DOCUMENTO PROVISIONAL — NO APTO PARA PRODUCCIÓN.\n\nEnvíos a todo Chile a través de operadores logísticos certificados. Plazos, tarifas y condiciones de cambio según Ley 19.496 se formalizarán en la versión comercial.'
  }
});

const MOCK_PRODUCTS = [
  {
    id: 'prod-01',
    category_id: 'cat-carteras',
    sku: 'TCO-CAR-001',
    slug: 'cartera-tote-aurelia-conac',
    name: 'Cartera Tote Aurelia Coñac',
    description: 'Estructura firme con compartimento interior acolchado, cierre metálico reforzado y correa desmontable.',
    price: 48990,
    offer_price: 39990,
    stock: 4,
    active: true,
    images: [
      createLocalMockAsset('Aurelia Coñac · Vista Principal', '#E8DFD5', '#6E4726'),
      createLocalMockAsset('Aurelia Coñac · Detalle Interior', '#DFD3C3', '#6E4726')
    ]
  },
  {
    id: 'prod-02',
    category_id: 'cat-bolsos',
    sku: 'TCO-BOL-014',
    slug: 'bolso-bandolera-milano-negro',
    name: 'Bolso Bandolera Milano Negro',
    description: 'Diseño compacto de uso diario con herrajes dorados cepillados y bolsillo trasero de acceso rápido.',
    price: 36990,
    offer_price: null,
    stock: 6,
    active: true,
    images: [
      createLocalMockAsset('Milano Negro · Vista Principal', '#D8D5D0', '#1A1918')
    ]
  },
  {
    id: 'prod-03',
    category_id: 'cat-mochilas',
    sku: 'TCO-MOC-008',
    slug: 'mochila-urbana-nordic-arena',
    name: 'Mochila Urbana Nordic Arena',
    description: 'Acabado mate resistente al agua, capacidad para notebook de hasta 14 pulgadas y espalda ergonómica.',
    price: 54990,
    offer_price: 46990,
    stock: 0,
    active: true,
    images: [
      createLocalMockAsset('Nordic Arena · Vista Principal', '#EBE6DD', '#5C5346')
    ]
  }
];

const state = {
  products: [],
  cardNodes: new Map(),
  category: 'all',
  search: '',
  sort: 'featured',
  cart: [],
  cartPromptDismissed: false,
  previousCartSnapshot: null,
  undoTimerId: null,
  copySkuRequest: 0,
  storageWarningShown: false,
  galleryAbortController: null,
  activeModalObjectUrl: null,
  lastFocusedElement: null
};

const clpFormatter = new Intl.NumberFormat('es-CL', {
  style: 'currency',
  currency: 'CLP',
  maximumFractionDigits: 0
});
const formatCLP = (amount) => clpFormatter.format(amount);

function showStatusBanner(message) {
  const banner = document.getElementById('status-banner');
  if (!banner) return;
  banner.textContent = message;
  banner.classList.remove('hidden');
}

function isProductionCheckoutAllowed() {
  const allLegalApproved = Object.values(LEGAL_DOCUMENTS).every((doc) => doc.approved === true);
  return Boolean(
    ENV_CONFIG.IS_PRODUCTION &&
    ENV_CONFIG.LEGAL_APPROVED_FOR_PROD &&
    allLegalApproved &&
    ENV_CONFIG.WHATSAPP_NUMBER
  );
}

// Descarga cancelable real mediante AbortController + decodificación previa al pintado
async function loadCancelableImage(imgEl, url, abortSignal = null) {
  if (!url || imgEl.dataset.currentUrl === url) return;
  if (!abortSignal) {
    imgEl.src = url;
    imgEl.dataset.currentUrl = url;
    delete imgEl.dataset.pendingSrc;
    return;
  }
  let objectUrl;
  try {
    const response = await fetch(url, { signal: abortSignal });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const blob = await response.blob();
    if (abortSignal.aborted) return;
    objectUrl = URL.createObjectURL(blob);
    const decoder = new Image();
    decoder.src = objectUrl;
    await decoder.decode();
    if (abortSignal.aborted) return;
    const previous = state.activeModalObjectUrl;
    imgEl.src = objectUrl;
    imgEl.dataset.currentUrl = url;
    state.activeModalObjectUrl = objectUrl;
    objectUrl = null;
    if (previous) URL.revokeObjectURL(previous);
  } catch (err) {
    if (!abortSignal.aborted) imgEl.alt = 'Imagen no disponible';
  } finally {
    if (objectUrl) URL.revokeObjectURL(objectUrl);
  }
}

const lazyImageObserver = typeof IntersectionObserver !== 'undefined'
  ? new IntersectionObserver((entries, observer) => {
      entries.forEach((entry) => {
        if (!entry.isIntersecting) return;
        const imgEl = entry.target;
        const pendingUrl = imgEl.dataset.pendingSrc;
        if (pendingUrl) {
          loadCancelableImage(imgEl, pendingUrl);
        }
        observer.unobserve(imgEl);
      });
    }, { rootMargin: '250px 0px' })
  : null;

function scheduleLazyImage(imgEl, url) {
  if (!url) return;
  if (!lazyImageObserver) {
    loadCancelableImage(imgEl, url);
    return;
  }
  imgEl.dataset.pendingSrc = url;
  lazyImageObserver.observe(imgEl);
}

const feedbackTimers = new WeakMap();

function flashAddedFeedback(buttonEl, defaultLabel) {
  if (!buttonEl) return;
  buttonEl.textContent = 'Agregado';
  buttonEl.classList.add('is-added');
  window.clearTimeout(feedbackTimers.get(buttonEl));
  const timer = window.setTimeout(() => {
    if (!buttonEl.disabled) buttonEl.textContent = defaultLabel;
    buttonEl.classList.remove('is-added');
    feedbackTimers.delete(buttonEl);
  }, 900);
  feedbackTimers.set(buttonEl, timer);
}

function buildProductCardNode(product) {
  const activePrice = product.offer_price ?? product.price;
  const hasOffer = typeof product.offer_price === 'number' && product.offer_price < product.price;
  const isSoldOut = product.stock <= 0;

  const article = document.createElement('article');
  article.className = 'product-card';
  article.dataset.id = product.id;

  const frame = document.createElement('div');
  frame.className = 'image-frame';

  const img = document.createElement('img');
  img.alt = product.name;
  img.width = 896;
  img.height = 1200;
  frame.appendChild(img);

  if (isSoldOut) {
    const badge = document.createElement('span');
    badge.className = 'badge-soldout';
    badge.textContent = 'Agotado';
    frame.appendChild(badge);
  } else if (hasOffer) {
    const badge = document.createElement('span');
    badge.className = 'badge-offer';
    badge.textContent = 'Oferta';
    frame.appendChild(badge);
  }

  const info = document.createElement('div');
  info.className = 'card-info';

  const sku = document.createElement('span');
  sku.className = 'card-sku';
  sku.textContent = `SKU: ${product.sku}`;

  const title = document.createElement('h2');
  title.className = 'card-title';
  title.textContent = product.name;

  const priceRow = document.createElement('div');
  priceRow.className = 'price-row';

  const priceCurrent = document.createElement('span');
  priceCurrent.className = 'price-current';
  priceCurrent.textContent = formatCLP(activePrice);
  priceRow.appendChild(priceCurrent);

  if (hasOffer) {
    const priceOld = document.createElement('span');
    priceOld.className = 'price-old';
    priceOld.textContent = formatCLP(product.price);
    priceRow.appendChild(priceOld);
  }

  const actions = document.createElement('div');
  actions.className = 'card-actions';

  const detailBtn = document.createElement('button');
  detailBtn.type = 'button';
  detailBtn.className = 'btn-outline';
  detailBtn.textContent = 'Ver detalles';
  detailBtn.addEventListener('click', () => openProductModal(product.id));

  const addBtn = document.createElement('button');
  addBtn.type = 'button';
  addBtn.className = 'btn-primary';
  addBtn.disabled = isSoldOut;
  addBtn.textContent = isSoldOut ? 'Sin stock' : 'Agregar al carrito';
  addBtn.addEventListener('click', () => {
    if (addToCart(product.id)) flashAddedFeedback(addBtn, 'Agregar al carrito');
  });

  actions.append(addBtn, detailBtn);
  info.append(sku, title, priceRow, actions);
  article.append(frame, info);

  if (product.images[0]) {
    scheduleLazyImage(img, product.images[0]);
  }

  return article;
}

function mountCatalogNodes() {
  const grid = document.getElementById('product-grid');
  grid.replaceChildren();
  state.cardNodes.clear();

  state.products.forEach((product) => {
    if (!product.active) return;
    const node = buildProductCardNode(product);
    state.cardNodes.set(product.id, node);
    grid.appendChild(node);
  });

  applyCatalogView();
}

function applyCatalogView() {
  const grid = document.getElementById('product-grid');
  const emptyState = document.getElementById('empty-state');
  const query = state.search.trim().toLowerCase();

  const matchingProducts = state.products
    .filter((p) => p.active)
    .filter((p) => state.category === 'all' || p.category_id === state.category)
    .filter((p) => !query || p.name.toLowerCase().includes(query) || p.sku.toLowerCase().includes(query))
    .sort((a, b) => {
      const priceA = a.offer_price ?? a.price;
      const priceB = b.offer_price ?? b.price;
      if (state.sort === 'offers-first') {
        const isOffer = (p) => p.stock > 0 && typeof p.offer_price === 'number' && p.offer_price < p.price;
        return Number(isOffer(b)) - Number(isOffer(a)) || priceA - priceB;
      }
      if (state.sort === 'available-first') return Number(b.stock > 0) - Number(a.stock > 0);
      if (state.sort === 'price-asc') return priceA - priceB;
      if (state.sort === 'price-desc') return priceB - priceA;
      if (state.sort === 'name-asc') return a.name.localeCompare(b.name, 'es', { sensitivity: 'base' });
      return 0;
    });

  const visibleIds = new Set(matchingProducts.map((p) => p.id));

  state.cardNodes.forEach((node, id) => {
    node.classList.toggle('hidden', !visibleIds.has(id));
  });

  let nextVisible = grid.firstElementChild;
  for (const product of matchingProducts) {
    while (nextVisible?.classList.contains('hidden')) nextVisible = nextVisible.nextElementSibling;
    const node = state.cardNodes.get(product.id);
    if (!node) continue;
    if (node === nextVisible) {
      nextVisible = node.nextElementSibling;
    } else {
      grid.insertBefore(node, nextVisible);
    }
  }

  emptyState.classList.toggle('hidden', matchingProducts.length > 0);
}

function resetAllFilters() {
  state.category = 'all';
  state.search = '';
  state.sort = 'featured';

  syncCategoryButtons('all');

  const searchInput = document.getElementById('search-input');
  const sortSelect = document.getElementById('sort-select');
  if (searchInput) searchInput.value = '';
  if (sortSelect) sortSelect.value = 'featured';

  applyCatalogView();
  searchInput?.focus();
}

// Gestión de overlays y trampa de foco real (Tab / Shift+Tab)
function getActiveOverlayContainer() {
  const overlayIds = ['product-modal', 'legal-modal', 'cart-drawer'];
  for (const id of overlayIds) {
    const backdrop = document.getElementById(id);
    if (backdrop && !backdrop.classList.contains('hidden')) {
      return backdrop.firstElementChild;
    }
  }
  return null;
}

function trapOverlayFocus(event) {
  if (event.key !== 'Tab') return;
  const activeContainer = getActiveOverlayContainer();
  if (!activeContainer) return;

  const focusableSelectors = [
    'button:not([disabled])',
    '[href]',
    'input:not([disabled])',
    'select:not([disabled])',
    'textarea:not([disabled])',
    '[tabindex]:not([tabindex="-1"])'
  ].join(', ');

  const focusables = Array.from(activeContainer.querySelectorAll(focusableSelectors)).filter(
    (el) => isElementFocusableTarget(el) && el.tabIndex >= 0
  );

  if (focusables.length === 0) {
    event.preventDefault();
    activeContainer.focus();
    return;
  }

  const first = focusables[0];
  const last = focusables[focusables.length - 1];

  if (event.shiftKey) {
    if (document.activeElement === first || document.activeElement === activeContainer || !activeContainer.contains(document.activeElement)) {
      event.preventDefault();
      last.focus();
    }
  } else if (document.activeElement === last || !activeContainer.contains(document.activeElement)) {
    event.preventDefault();
    first.focus();
  }
}

const SCROLL_TOP_THRESHOLD = 240;
let isCatalogScrolledPast = false;

function syncScrollTopButton() {
  const btn = document.getElementById('scroll-top-btn');
  btn.classList.toggle('hidden', !isCatalogScrolledPast || Boolean(getActiveOverlayContainer()));
}

function initScrollTopVisibility() {
  const catalog = document.getElementById('catalogo');
  const hero = document.getElementById('top');
  const updateFromGeometry = () => {
    isCatalogScrolledPast = catalog.getBoundingClientRect().top < -SCROLL_TOP_THRESHOLD;
    syncScrollTopButton();
  };

  updateFromGeometry();

  if ('IntersectionObserver' in window && hero) {
    // The hero ends at the start of the catalog. Expand the root upwards
    // to preserve the original 240 px threshold.
    const observer = new IntersectionObserver(([entry]) => {
      isCatalogScrolledPast = entry.boundingClientRect.bottom < -SCROLL_TOP_THRESHOLD;
      syncScrollTopButton();
    }, { rootMargin: `${SCROLL_TOP_THRESHOLD}px 0px 0px 0px` });
    observer.observe(hero);
  } else {
    window.addEventListener('scroll', updateFromGeometry, { passive: true });
    window.addEventListener('resize', updateFromGeometry, { passive: true });
  }
}

function syncFloatingCart() {
  const btn = document.getElementById('floating-cart-btn');
  const totalUnits = state.cart.reduce((acc, item) => acc + item.qty, 0);
  document.getElementById('floating-cart-count').textContent = String(totalUnits);
  btn.setAttribute('aria-label', `Ver mi carrito, ${totalUnits} ${totalUnits === 1 ? 'artículo' : 'artículos'}`);
  btn.classList.toggle('hidden', state.cartPromptDismissed || totalUnits === 0 || Boolean(getActiveOverlayContainer()));
}

const BACKGROUND_SELECTORS = [
  '#env-banner',
  'header.site-header',
  'section.hero-section',
  'main.main-catalog',
  'footer.site-footer',
  'div.floating-actions'
];

function syncBackgroundInert(isBlocked) {
  for (const selector of BACKGROUND_SELECTORS) {
    const el = document.querySelector(selector);
    if (el && 'inert' in el) el.inert = isBlocked;
  }
}

function syncBodyScrollLock() {
  const hasOverlay = Boolean(getActiveOverlayContainer());
  document.body.classList.toggle('modal-open', hasOverlay);
  syncBackgroundInert(hasOverlay);
  syncScrollTopButton();
  syncFloatingCart();
}

function openOverlay(backdropEl, focusTargetEl) {
  state.lastFocusedElement = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  backdropEl.classList.remove('hidden');
  if (focusTargetEl) focusTargetEl.focus({ preventScroll: true });
  syncBodyScrollLock();
}

function abortPendingGalleryDownload() {
  if (state.galleryAbortController) {
    state.galleryAbortController.abort();
    state.galleryAbortController = null;
  }
}

function isElementFocusableTarget(el) {
  return el instanceof HTMLElement && el.isConnected && !el.disabled &&
    !el.closest('.hidden, [inert]') && el.getClientRects().length > 0 && getComputedStyle(el).visibility === 'visible';
}

function closeAllOverlays() {
  if (!getActiveOverlayContainer()) return;
  abortPendingGalleryDownload();
  state.copySkuRequest += 1;
  document.getElementById('copy-sku-status').textContent = '';

  if (state.activeModalObjectUrl) {
    URL.revokeObjectURL(state.activeModalObjectUrl);
    state.activeModalObjectUrl = null;
  }

  const main = document.getElementById('modal-main-img');
  main.removeAttribute('src');
  delete main.dataset.currentUrl;
  document.getElementById('product-modal').classList.add('hidden');
  document.getElementById('legal-modal').classList.add('hidden');
  document.getElementById('cart-drawer').classList.add('hidden');
  document.getElementById('cart-toggle').setAttribute('aria-expanded', 'false');

  syncBodyScrollLock();

  const previous = state.lastFocusedElement;
  state.lastFocusedElement = null;
  const target = [previous, document.getElementById('cart-toggle'), document.getElementById('search-input')]
    .find(isElementFocusableTarget);
  target?.focus();
}

function requestModalGalleryImage(imgEl, url) {
  abortPendingGalleryDownload();
  state.galleryAbortController = new AbortController();
  loadCancelableImage(imgEl, url, state.galleryAbortController.signal);
}

function openProductModal(productId) {
  const product = state.products.find((p) => p.id === productId && p.active);
  if (!product) return;

  const modal = document.getElementById('product-modal');
  const modalCard = modal.querySelector('.modal-card');
  const mainImg = document.getElementById('modal-main-img');
  const thumbsContainer = document.getElementById('modal-thumbs');
  const catEl = document.getElementById('modal-category');
  const skuEl = document.getElementById('modal-sku');
  const titleEl = document.getElementById('modal-title');
  const priceEl = document.getElementById('modal-price');
  const oldPriceEl = document.getElementById('modal-old-price');
  const descEl = document.getElementById('modal-desc');
  const stockEl = document.getElementById('modal-stock');
  const addBtn = document.getElementById('modal-add-btn');

  const activePrice = product.offer_price ?? product.price;
  const hasOffer = typeof product.offer_price === 'number' && product.offer_price < product.price;
  const isSoldOut = product.stock <= 0;

  catEl.textContent = CATEGORY_LABELS[product.category_id] || 'Colección';
  skuEl.textContent = `SKU: ${product.sku}`;
  state.copySkuRequest += 1;
  const copyStatus = document.getElementById('copy-sku-status');
  copyStatus.textContent = '';
  document.getElementById('copy-sku-btn').onclick = async () => {
    const request = ++state.copySkuRequest;
    let copied = false;
    try {
      await navigator.clipboard.writeText(product.sku);
      copied = true;
    } catch {
      // Keep the visible SKU available for manual selection.
    }
    if (request !== state.copySkuRequest) return;
    copyStatus.textContent = copied ? 'SKU copiado' : 'Selecciona y copia el SKU manualmente.';
  };
  titleEl.textContent = product.name;
  priceEl.textContent = formatCLP(activePrice);

  if (hasOffer) {
    oldPriceEl.textContent = formatCLP(product.price);
    oldPriceEl.classList.remove('hidden');
  } else {
    oldPriceEl.classList.add('hidden');
  }

  descEl.textContent = product.description;
  stockEl.textContent = isSoldOut ? 'Agotado' : `${product.stock} unidades disponibles`;

  addBtn.disabled = isSoldOut;
  addBtn.textContent = isSoldOut ? 'Sin stock disponible' : 'Agregar al carrito';
  addBtn.classList.remove('is-added');
  addBtn.onclick = () => {
    if (addToCart(product.id)) closeAllOverlays();
  };

  mainImg.alt = product.name;
  mainImg.removeAttribute('src');
  delete mainImg.dataset.currentUrl;
  requestModalGalleryImage(mainImg, product.images[0]);

  thumbsContainer.replaceChildren();
  product.images.forEach((imgUrl, idx) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = idx === 0 ? 'thumb-btn active' : 'thumb-btn';
    btn.setAttribute('aria-label', `Ver imagen ${idx + 1}`);

    const thumbImg = document.createElement('img');
    thumbImg.src = imgUrl;
    thumbImg.alt = `${product.name} vista ${idx + 1}`;
    btn.appendChild(thumbImg);

    btn.addEventListener('click', () => {
      thumbsContainer.querySelectorAll('.thumb-btn').forEach((b) => b.classList.remove('active'));
      btn.classList.add('active');
      requestModalGalleryImage(mainImg, imgUrl);
    });

    thumbsContainer.appendChild(btn);
  });

  openOverlay(modal, modalCard);
}

function openLegalModal(docKey) {
  const doc = LEGAL_DOCUMENTS[docKey];
  if (!doc) return;

  const modal = document.getElementById('legal-modal');
  const modalCard = modal.querySelector('.modal-card');
  document.getElementById('legal-modal-title').textContent = doc.title;
  document.getElementById('legal-modal-body').textContent = doc.body;

  openOverlay(modal, modalCard);
}

function openCartDrawer() {
  if (state.cart.length > 0) state.cartPromptDismissed = true;
  const drawer = document.getElementById('cart-drawer');
  const panel = drawer.querySelector('.drawer-panel');
  document.getElementById('cart-toggle').setAttribute('aria-expanded', 'true');
  openOverlay(drawer, panel);
}

function notifyStorageFailureOnce() {
  if (state.storageWarningShown) return;
  state.storageWarningShown = true;
  showStatusBanner(
    'No se pudo guardar la selección en el almacenamiento local del navegador. Tus productos se conservarán solo durante esta sesión.'
  );
}

function loadSanitizedCart() {
  try {
    const raw = window.localStorage.getItem(ENV_CONFIG.CART_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];

    const validMap = new Map();
    for (const entry of parsed) {
      if (!entry || typeof entry.id !== 'string') continue;
      const qty = Number(entry.qty);
      if (!Number.isInteger(qty) || qty <= 0) continue;

      const product = state.products.find((p) => p.id === entry.id && p.active && p.stock > 0);
      if (!product) continue;

      validMap.set(product.id, Math.min(qty, product.stock));
    }

    return Array.from(validMap.entries()).map(([id, qty]) => ({ id, qty }));
  } catch {
    notifyStorageFailureOnce();
    return [];
  }
}

function persistCart() {
  try {
    window.localStorage.setItem(ENV_CONFIG.CART_STORAGE_KEY, JSON.stringify(state.cart));
  } catch {
    notifyStorageFailureOnce();
  }
  renderCart();
}

function hideUndoBanner() {
  if (state.undoTimerId) {
    window.clearTimeout(state.undoTimerId);
    state.undoTimerId = null;
  }
  state.previousCartSnapshot = null;
  const banner = document.getElementById('undo-banner');
  if (banner) {
    if (banner.contains(document.activeElement)) document.getElementById('cart-close').focus();
    banner.classList.add('hidden');
  }
}

function clearCartWithUndo() {
  if (state.cart.length === 0) return;
  state.previousCartSnapshot = state.cart.map((item) => ({ ...item }));
  state.cart = [];
  persistCart();

  const banner = document.getElementById('undo-banner');
  const msgEl = document.getElementById('undo-message');
  if (banner && msgEl) {
    msgEl.textContent = 'Selección vaciada.';
    banner.classList.remove('hidden');
    document.getElementById('undo-cart-btn').focus();
  }

  if (state.undoTimerId) window.clearTimeout(state.undoTimerId);
  state.undoTimerId = window.setTimeout(() => {
    hideUndoBanner();
  }, 5000);
}

function undoClearCart() {
  if (!state.previousCartSnapshot || state.previousCartSnapshot.length === 0) return;
  state.cart = state.previousCartSnapshot.map((item) => ({ ...item }));
  state.cartPromptDismissed = true;
  hideUndoBanner();
  persistCart();
}

function addToCart(productId) {
  const product = state.products.find((p) => p.id === productId && p.active);
  if (!product || product.stock <= 0) return false;

  const existingQty = state.cart.find((item) => item.id === productId)?.qty ?? 0;
  if (existingQty >= product.stock) return false;
  hideUndoBanner();
  const existing = state.cart.find((item) => item.id === productId);
  if (existing) {
    if (existing.qty < product.stock) existing.qty += 1;
  } else {
    state.cart.push({ id: productId, qty: 1 });
  }
  persistCart();
  return true;
}

function updateCartQty(productId, delta) {
  const product = state.products.find((p) => p.id === productId && p.active);
  const idx = state.cart.findIndex((i) => i.id === productId);
  if (idx === -1) return;

  const nextQty = state.cart[idx].qty + delta;
  if (nextQty <= 0 || !product || product.stock <= 0) {
    removeFromCart(productId);
    return;
  } else {
    state.cart[idx].qty = Math.min(nextQty, product.stock);
  }
  persistCart();
}

function removeFromCart(productId) {
  const idx = state.cart.findIndex((i) => i.id === productId);
  if (idx === -1) return;
  state.cart.splice(idx, 1);
  persistCart();
}

function buildWhatsAppMessage() {
  let subtotal = 0;
  const lines = [];

  for (const item of state.cart) {
    const p = state.products.find((prod) => prod.id === item.id && prod.active && prod.stock > 0);
    if (!p) continue;
    const validQty = Math.min(item.qty, p.stock);
    const price = p.offer_price ?? p.price;
    subtotal += price * validQty;
    lines.push(`• ${validQty}x ${p.name} (SKU: ${p.sku}) - ${formatCLP(price * validQty)}`);
  }

  return [
    'Hola TIMELESS TCO, quisiera consultar disponibilidad para los siguientes productos:',
    '',
    ...lines,
    '',
    `Subtotal referencial: ${formatCLP(subtotal)}`,
    'Quedo atento/a para coordinar pago y despacho.'
  ].join('\n');
}

function renderCart() {
  const container = document.getElementById('cart-items');
  const badge = document.getElementById('cart-count');
  const subtotalEl = document.getElementById('cart-subtotal');
  const checkoutBtn = document.getElementById('whatsapp-checkout');
  const clearBtn = document.getElementById('clear-cart-btn');
  const devNotice = document.getElementById('dev-whatsapp-notice');
  const previewBox = document.getElementById('whatsapp-preview-box');

  const focusedButton = container.contains(document.activeElement) ? document.activeElement : null;
  const focusedRow = focusedButton?.closest('.cart-item');
  const focusedId = focusedRow?.dataset.productId;
  const focusedAction = focusedButton?.dataset.cartAction;
  const focusedIndex = focusedRow ? Array.from(container.children).indexOf(focusedRow) : -1;

  container.replaceChildren();

  const totalUnits = state.cart.reduce((acc, item) => acc + item.qty, 0);
  badge.textContent = String(totalUnits);
  if (totalUnits === 0) state.cartPromptDismissed = false;
  syncFloatingCart();

  clearBtn.classList.toggle('hidden', state.cart.length === 0);
  if (state.cart.length === 0) {
    const emptyMsg = document.createElement('p');
    emptyMsg.className = 'cart-empty-copy';
    emptyMsg.textContent = 'Tu carrito está vacío. Explora nuestra colección y agrega tus favoritas.';
    container.appendChild(emptyMsg);

    subtotalEl.textContent = '$0';
    checkoutBtn.disabled = true;
    devNotice.classList.add('hidden');
    previewBox.classList.add('hidden');
    if (focusedRow) document.getElementById('cart-close').focus();
    return;
  }

  let subtotal = 0;
  state.cart.forEach((item) => {
    const product = state.products.find((p) => p.id === item.id);
    if (!product) return;

    const unitPrice = product.offer_price ?? product.price;
    subtotal += unitPrice * item.qty;

    const row = document.createElement('div');
    row.className = 'cart-item';
    row.dataset.productId = product.id;

    const meta = document.createElement('div');
    const nameEl = document.createElement('span');
    nameEl.className = 'cart-item-title';
    nameEl.textContent = product.name;

    const priceEl = document.createElement('span');
    priceEl.className = 'cart-item-price';
    priceEl.textContent = `${formatCLP(unitPrice)} c/u`;
    meta.append(nameEl, priceEl);

    const controls = document.createElement('div');
    controls.className = 'qty-controls';

    const minusBtn = document.createElement('button');
    minusBtn.type = 'button';
    minusBtn.className = 'qty-btn';
    minusBtn.dataset.cartAction = 'minus';
    minusBtn.textContent = '-';
    minusBtn.setAttribute('aria-label', `Disminuir cantidad de ${product.name}`);
    minusBtn.addEventListener('click', () => updateCartQty(product.id, -1));

    const qtyLabel = document.createElement('span');
    qtyLabel.textContent = String(item.qty);

    const plusBtn = document.createElement('button');
    plusBtn.type = 'button';
    plusBtn.className = 'qty-btn';
    plusBtn.dataset.cartAction = 'plus';
    plusBtn.disabled = item.qty >= product.stock;
    plusBtn.textContent = '+';
    plusBtn.setAttribute('aria-label', `Aumentar cantidad de ${product.name}`);
    plusBtn.addEventListener('click', () => updateCartQty(product.id, 1));

    controls.append(minusBtn, qtyLabel, plusBtn);
    const actionsWrap = document.createElement('div');
    actionsWrap.className = 'cart-item-actions';

    const removeBtn = document.createElement('button');
    removeBtn.type = 'button';
    removeBtn.className = 'remove-item-btn';
    removeBtn.dataset.cartAction = 'remove';
    removeBtn.textContent = 'Eliminar';
    removeBtn.setAttribute('aria-label', `Eliminar ${product.name} de la selección`);
    removeBtn.addEventListener('click', () => removeFromCart(product.id));

    actionsWrap.append(controls, removeBtn);
    row.append(meta, actionsWrap);
    container.appendChild(row);
  });

  if (focusedRow) {
    const rows = Array.from(container.children);
    const targetRow = rows.find((row) => row.dataset.productId === focusedId)
      ?? rows[Math.min(focusedIndex, rows.length - 1)];
    const target = Array.from(targetRow?.querySelectorAll('button') ?? [])
      .find((button) => button.dataset.cartAction === focusedAction && !button.disabled);
    (target ?? document.getElementById('cart-close')).focus();
  }

  subtotalEl.textContent = formatCLP(subtotal);

  if (!isProductionCheckoutAllowed()) {
    checkoutBtn.disabled = true;
    checkoutBtn.textContent = 'Envío WhatsApp bloqueado (Entorno Prueba / Legal Pendiente)';
    devNotice.classList.remove('hidden');
    previewBox.textContent = buildWhatsAppMessage();
    previewBox.classList.remove('hidden');
  } else {
    checkoutBtn.disabled = false;
    checkoutBtn.textContent = 'Enviar pedido por WhatsApp';
    devNotice.classList.add('hidden');
    previewBox.classList.add('hidden');
  }
}

function handleWhatsAppCheckout() {
  if (!isProductionCheckoutAllowed()) return;
  if (state.cart.length === 0) return;

  const message = buildWhatsAppMessage();
  const url = `https://wa.me/${ENV_CONFIG.WHATSAPP_NUMBER}?text=${encodeURIComponent(message)}`;
  window.open(url, '_blank', 'noopener,noreferrer');
}

function syncCategoryButtons(selectedCat) {
  for (const btn of document.querySelectorAll('.nav-link')) {
    const isSelected = btn.dataset.category === selectedCat;
    btn.classList.toggle('active', isSelected);
    btn.setAttribute('aria-pressed', String(isSelected));
  }
}

function selectCategory(selectedCat) {
  state.category = selectedCat;
  syncCategoryButtons(selectedCat);
  applyCatalogView();
}

document.addEventListener('DOMContentLoaded', () => {
  if (ENV_CONFIG.IS_PRODUCTION && !isProductionCheckoutAllowed()) {
    showStatusBanner('Bloqueo de seguridad: los textos legales aún no están aprobados para producción.');
  }

  state.products = MOCK_PRODUCTS;
  state.cart = loadSanitizedCart();

  mountCatalogNodes();
  persistCart();
  initScrollTopVisibility();
  document.getElementById('scroll-top-btn').addEventListener('click', () => {
    document.getElementById('search-input').focus({ preventScroll: true });
    document.getElementById('catalogo').scrollIntoView({
      behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth'
    });
  });

  document.querySelectorAll('.nav-link').forEach((btn) => {
    btn.addEventListener('click', () => selectCategory(btn.dataset.category));
  });

  document.querySelectorAll('[data-footer-cat]').forEach((btn) => {
    btn.addEventListener('click', () => {
      selectCategory(btn.dataset.footerCat);
      document.getElementById('catalogo').scrollIntoView({
        behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth'
      });
    });
  });

  document.querySelectorAll('[data-legal-doc]').forEach((btn) => {
    btn.addEventListener('click', () => openLegalModal(btn.dataset.legalDoc));
  });

  document.getElementById('reset-filters-btn').addEventListener('click', resetAllFilters);
  document.getElementById('clear-cart-btn').addEventListener('click', clearCartWithUndo);
  document.getElementById('undo-cart-btn').addEventListener('click', undoClearCart);

  document.getElementById('search-input').addEventListener('input', (e) => {
    state.search = e.target.value;
    applyCatalogView();
  });

  document.getElementById('sort-select').addEventListener('change', (e) => {
    state.sort = e.target.value;
    applyCatalogView();
  });

  document.getElementById('modal-close').addEventListener('click', closeAllOverlays);
  document.getElementById('legal-modal-close').addEventListener('click', closeAllOverlays);
  document.getElementById('cart-close').addEventListener('click', closeAllOverlays);
  document.getElementById('cart-toggle').addEventListener('click', openCartDrawer);
  document.getElementById('floating-cart-btn').addEventListener('click', openCartDrawer);

  ['product-modal', 'legal-modal', 'cart-drawer'].forEach((id) => {
    const backdrop = document.getElementById(id);
    backdrop.addEventListener('click', (e) => {
      if (e.target === backdrop) closeAllOverlays();
    });
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      closeAllOverlays();
      return;
    }
    trapOverlayFocus(e);
  });

  document.getElementById('whatsapp-checkout').addEventListener('click', handleWhatsAppCheckout);
});
