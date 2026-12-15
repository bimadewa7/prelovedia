/**
 * ShopME Public Catalog & Product Detail Handler
 */

const Catalog = {
  products: [],
  categories: [],
  heroBanners: [],
  heroBannerIndex: 0,
  _heroCarouselTimer: null,
  _heroBannerPaused: false,
  _catCarouselTimer: null,
  _catCarouselPaused: false,
  _catCarouselTransitioning: false,
  activeCategory: 'Semua',
  exploreVendorFilter: null,
  exploreCategoryFilter: null,
  searchQuery: '',
  activeSort: 'newest',
  activeQuickFilter: null,
  displayLimit: 12,
  selectedVariant: null,
  favoriteIds: new Set(),
  _searchTimer: null,
  activeStoreId: null,
  activeStoreProfile: null,
  activeStoreReviews: [],
  storeCategoryFilter: 'Semua',
  storeSearchQuery: '',
  storeSortBy: 'newest',
  storePrevView: 'catalog',
  sitePages: null,
  cmsCategories: [],

  getDefaultCmsCategories() {
    return [
      { name: 'Pakaian', label: 'Pakaian Vintage', short_label: 'Pakaian', icon: 'shirt', show_quick_bar: true, show_home_card: true, show_explore: true, is_active: true, sort_order: 1 },
      { name: 'Sepatu', label: 'Sepatu & Boots', short_label: 'Sepatu', icon: 'shoe', show_quick_bar: true, show_home_card: true, show_explore: true, is_active: true, sort_order: 2 },
      { name: 'Tas & Aksesori', label: 'Tas & Aksesori', short_label: 'Tas', icon: 'bag', show_quick_bar: true, show_home_card: true, show_explore: true, is_active: true, sort_order: 3 },
      { name: 'Elektronik & Gadget', label: 'Audio & Kamera', short_label: 'Elektronik', icon: 'camera', show_quick_bar: true, show_home_card: true, show_explore: true, is_active: true, sort_order: 4 },
      { name: 'Hobi & Koleksi', label: 'Hobi & Koleksi', short_label: 'Hobi', icon: 'sparkle', show_quick_bar: false, show_home_card: true, show_explore: true, is_active: true, sort_order: 5 }
    ];
  },

  async loadCmsCategories(force = false) {
    if (!force && Array.isArray(this.cmsCategories) && this.cmsCategories.length > 0) {
      return this.cmsCategories;
    }
    try {
      const res = await App.api('api/banners.php?action=list_categories');
      if (res && res.success && Array.isArray(res.categories) && res.categories.length > 0) {
        this.cmsCategories = res.categories;
        return this.cmsCategories;
      }
    } catch (e) {
      // Gunakan default jika endpoint belum tersedia
    }
    this.cmsCategories = this.getDefaultCmsCategories();
    return this.cmsCategories;
  },

  getActiveCmsCategories() {
    const list = (Array.isArray(this.cmsCategories) && this.cmsCategories.length > 0)
      ? this.cmsCategories
      : this.getDefaultCmsCategories();
    return list
      .filter(c => c && c.name && c.is_active !== false)
      .sort((a, b) => (Number(a.sort_order) || 0) - (Number(b.sort_order) || 0));
  },

  renderHomeQuickCats() {
    const wrap = document.getElementById('home-section-quick-cats');
    const nav = document.querySelector('#home-section-quick-cats .home-quick-cats');
    if (!nav) return;

    const homeCfg = (this.sitePages && this.sitePages.home) || {};
    const customButtons = Array.isArray(homeCfg.quick_buttons) ? homeCfg.quick_buttons : null;
    const activeCat = this.activeCategory || 'Semua';

    if (customButtons !== null) {
      if (customButtons.length === 0) {
        nav.innerHTML = '';
        if (wrap) wrap.style.display = 'none';
        return;
      }
      if (wrap) wrap.style.display = homeCfg.show_quick_cats === false ? 'none' : '';
      nav.innerHTML = customButtons.map(b => {
        const act = String(b.action || 'explore');
        const isCatActive = act.startsWith('category:') && activeCat === act.slice(9).trim();
        const isPrimary = Boolean(b.is_primary) || isCatActive || (act === 'explore' && activeCat === 'Semua' && customButtons.every(x => !x.is_primary));
        return `<button type="button" class="home-quick-cat-btn ${isPrimary ? 'is-primary' : ''}" data-action="${App.escapeHtml(act)}" onclick="Catalog.handleQuickButtonAction(this.dataset.action)">${App.escapeHtml(b.label || 'Tombol')}</button>`;
      }).join('');
      return;
    }

    if (wrap) wrap.style.display = homeCfg.show_quick_cats === false ? 'none' : '';
    const quickCats = this.getActiveCmsCategories().filter(c => c.show_quick_bar !== false);
    nav.innerHTML = [
      `<button type="button" class="home-quick-cat-btn ${activeCat === 'Semua' ? 'is-primary' : ''}" onclick="Catalog.openExploreCategory(null)">Jelajahi Semua</button>`,
      ...quickCats.map(c => `
        <button type="button" class="home-quick-cat-btn ${activeCat === c.name ? 'is-primary' : ''}" data-cat="${App.escapeHtml(c.name)}" onclick="Catalog.openExploreCategory(this.dataset.cat)">${App.escapeHtml(c.short_label || c.label || c.name)}</button>
      `),
      `<button type="button" class="home-quick-cat-btn" onclick="App.navigate('deals')">Promo</button>`
    ].join('');
  },

  handleQuickButtonAction(targetAction) {
    const raw = String(targetAction || '').trim();
    if (!raw || raw === 'explore') {
      this.openExploreCategory(null);
      return;
    }
    if (raw.startsWith('category:')) {
      const cat = raw.slice(9).trim();
      this.openExploreCategory(cat && cat !== 'Semua' ? cat : null);
      return;
    }
    this.handleBannerAction(raw);
  },

  getDefaultSitePages() {
    return {
      announcement: {
        enabled: false,
        text: 'Gratis Ongkir Kurasi Mingguan & Perlindungan Rekening Escrow Aman',
        action: 'deals'
      },
      home: {
        show_quick_cats: true,
        show_hero: true,
        show_trending_stores: true,
        show_featured_products: true,
        trending_title: 'Toko Populer',
        featured_title: 'Produk Unggulan',
        catalog_title: 'Semua Pilihan Kurasi',
        quick_buttons: null
      },
      explore: {
        page_title: 'Jelajahi',
        show_editorial: true,
        show_categories: true,
        show_stores: true,
        categories_title: 'Telusuri Kategori',
        stores_title: 'Toko Pilihan'
      },
      deals: {
        section_title: 'Promo Kurasi Eksklusif',
        stock_badge: 'Stok Terbatas (1-3 Unit)'
      },
      footer: {
        brand_desc: 'Marketplace barang preloved UMKM terkurasi dengan kondisi transparan dan transaksi aman.',
        copyright_text: '© 2026 Prelovedia. Marketplace Preloved Terkurasi.'
      }
    };
  },

  async loadSitePages(force = false) {
    if (this.sitePages && !force) return this.sitePages;
    const defs = this.getDefaultSitePages();
    try {
      const res = await App.api('api/banners.php?action=get_pages');
      if (res && res.success && res.pages) {
        const p = res.pages;
        this.sitePages = {
          announcement: { ...defs.announcement, ...(p.announcement || {}) },
          home: { ...defs.home, ...(p.home || {}) },
          explore: { ...defs.explore, ...(p.explore || {}) },
          deals: { ...defs.deals, ...(p.deals || {}) },
          footer: { ...defs.footer, ...(p.footer || {}) }
        };
        return this.sitePages;
      }
    } catch (e) {
      // Gunakan default jika config belum tersedia
    }
    this.sitePages = defs;
    return this.sitePages;
  },

  applySitePages() {
    const pages = this.sitePages || this.getDefaultSitePages();
    const ann = pages.announcement || {};
    const home = pages.home || {};
    const footer = pages.footer || {};

    const annEl = document.getElementById('cms-announcement-bar');
    if (annEl) {
      if (ann.enabled && ann.text) {
        annEl.style.display = 'flex';
        const act = String(ann.action || '');
        annEl.innerHTML = `
          <button type="button" class="cms-announcement-inner" data-action="${App.escapeHtml(act)}" onclick="Catalog.handleBannerAction(this.dataset.action)">
            <span class="cms-announcement-dot" aria-hidden="true"></span>
            <span class="cms-announcement-text">${App.escapeHtml(ann.text)}</span>
            ${act ? `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="5" y1="12" x2="19" y2="12"></line><polyline points="12 5 19 12 12 19"></polyline></svg>` : ''}
          </button>
        `;
      } else {
        annEl.style.display = 'none';
        annEl.innerHTML = '';
      }
    }

    const toggleEl = (id, show) => {
      const el = document.getElementById(id);
      if (el) el.style.display = show === false ? 'none' : '';
    };
    const hasEmptyQuickBtns = Array.isArray(home.quick_buttons) && home.quick_buttons.length === 0;
    toggleEl('home-section-quick-cats', home.show_quick_cats !== false && !hasEmptyQuickBtns);
    toggleEl('home-section-hero', home.show_hero);
    toggleEl('home-section-trending', home.show_trending_stores);
    toggleEl('home-section-featured', home.show_featured_products);

    const trendTitle = document.getElementById('home-trending-title');
    if (trendTitle && home.trending_title) trendTitle.textContent = home.trending_title;

    const featTitle = document.getElementById('home-featured-title');
    if (featTitle && home.featured_title) featTitle.textContent = home.featured_title;

    const footDesc = document.getElementById('cms-footer-desc');
    if (footDesc && footer.brand_desc) footDesc.textContent = footer.brand_desc;

    const footCopy = document.getElementById('cms-footer-copy');
    if (footCopy && footer.copyright_text) footCopy.textContent = footer.copyright_text;
  },

  async init() {
    const hasWarmChrome = Boolean(
      this.products
      && this.products.length > 0
      && document.getElementById('curated-carousel-track')
      && document.getElementById('categories-carousel-track')
    );
    await this.loadCatalog({ preserveChrome: hasWarmChrome });
  },

  async loadCatalog(options = {}) {
    const { preserveChrome = false } = options;
    const track = document.getElementById('category-carousel-track');
    if (!track) return;

    // Render skeleton loading cards ONLY on initial cold load so switching tabs/categories never flashes
    if ((!this.products || this.products.length === 0) && (!track.children || track.children.length === 0)) {
      track.innerHTML = Array(6).fill(0).map(() => `
        <div class="category-carousel-item">
          <div class="product-card-skeleton" aria-hidden="true" style="height:320px; border-radius:16px;">
            <div class="skeleton-image skeleton-shimmer" style="border-radius:12px;"></div>
            <div class="skeleton-body">
              <div class="skeleton-line-title skeleton-shimmer"></div>
              <div class="skeleton-line skeleton-shimmer" style="width:40%;"></div>
              <div class="skeleton-line-price skeleton-shimmer"></div>
            </div>
          </div>
        </div>
      `).join('');
    }

    try {
      const params = new URLSearchParams();
      if (this.activeCategory !== 'Semua') params.append('category', this.activeCategory);
      if (this.activeSort) params.append('sort', this.activeSort);

      const needHeroBanner = !preserveChrome || !document.getElementById('curated-carousel-track');
      const [res, prefetchedBannerRes] = await Promise.all([
        App.api(`api/products.php?action=list&${params.toString()}`),
        needHeroBanner ? App.api('api/banners.php?action=list').catch(() => null) : Promise.resolve(null),
        this.loadSitePages(),
        this.loadCmsCategories()
      ]);
      this.applySitePages();
      this.renderHomeQuickCats();
      this.products = res.products || [];
      if (Array.isArray(res.vendors)) this.vendors = res.vendors;
      if (Array.isArray(res.favorite_ids)) {
        this.favoriteIds = new Set(res.favorite_ids.map(x => Number(x)).filter(Boolean));
      } else if (!App.currentUser) {
        this.favoriteIds = new Set();
      }
      this.trendingMode = res.trending_stores_mode || 'random';
      this.trendingLimit = parseInt(res.trending_stores_limit, 10) || 4;
      this.categories = res.categories || [];

      if (needHeroBanner) {
        await this.renderHeroBanner(prefetchedBannerRes);
      }
      if (!preserveChrome) {
        this.renderTrendingStores();
      }
      if (!preserveChrome || !document.getElementById('categories-carousel-track')) {
        this.renderCategoriesFeatureGrid();
      } else {
        this.syncCategoryCardActiveState(options);
      }
      this.renderCategoryCarousel();
    } catch (err) {
      track.innerHTML = `
        <div style="width:100%; text-align: center; padding: 48px; color: var(--color-danger);">
          Gagal memuat katalog: ${App.escapeHtml(err.message)}
        </div>
      `;
    }
  },

  isHeroMobileNative() {
    return typeof window !== 'undefined' && window.innerWidth <= 640;
  },

  async renderHeroBanner(prefetchedRes = null) {
    const bannerEl = document.querySelector('.curated-feature-banner');
    if (!bannerEl) return;

    try {
      const res = prefetchedRes || await App.api('api/banners.php?action=list');
      const rawBanners = (res && res.banners && res.banners.length > 0) ? res.banners : [
        {
          id: 1,
          title: 'Koleksi Preloved Pilihan',
          subtitle: 'Terawat, jujur sesuai kondisi.',
          image_url: 'assets/images/canon-camera.svg',
          cta_text: 'Belanja Sekarang',
          target_action: 'category:Pakaian',
          is_active: 1
        }
      ];

      this.heroBanners = rawBanners;
      if (this.heroBannerIndex >= rawBanners.length) {
        this.heroBannerIndex = 0;
      }
      const activeIdx = this.heroBannerIndex;

      bannerEl.style.background = '';
      bannerEl.setAttribute('aria-roledescription', 'carousel');
      bannerEl.setAttribute('aria-label', 'Banner koleksi unggulan');

      const buildControlsHtml = () => {
        if (rawBanners.length <= 1) return '';
        const isManualPaused = Boolean(this._heroUserPaused);
        return `
          <div class="curated-banner-controls" id="curated-banner-controls">
            <div class="curated-carousel-dots" role="tablist" aria-label="Pilih banner">
              ${rawBanners.map((b, idx) => `
                <button type="button" class="curated-dot ${idx === activeIdx ? 'active' : ''}" data-dot-idx="${idx}" onclick="Catalog.goToHeroBanner(${idx}); Catalog.restartHeroAutoplay();" title="${App.escapeHtml(b.title)}" aria-label="Tampilkan banner ${idx + 1}: ${App.escapeHtml(b.title)}" aria-current="${idx === activeIdx ? 'true' : 'false'}"></button>
              `).join('')}
            </div>
            <button type="button" class="curated-pause-btn" onclick="Catalog.toggleHeroAutoplay()" aria-label="${isManualPaused ? 'Putar slide otomatis' : 'Jeda slide otomatis'}" title="${isManualPaused ? 'Putar' : 'Jeda'}" aria-pressed="${isManualPaused ? 'true' : 'false'}">
              ${isManualPaused
                ? '<svg viewBox="0 0 24 24" width="12" height="12" fill="currentColor" aria-hidden="true"><polygon points="6 4 20 12 6 20 6 4"></polygon></svg>'
                : '<svg viewBox="0 0 24 24" width="12" height="12" fill="currentColor" aria-hidden="true"><rect x="6" y="4" width="4" height="16" rx="1"></rect><rect x="14" y="4" width="4" height="16" rx="1"></rect></svg>'
              }
            </button>
          </div>
        `;
      };

      const controlsHtml = buildControlsHtml();
      const hasClones = rawBanners.length > 1;
      const clonePad = hasClones ? 2 : 0;
      this._heroHasClones = hasClones;
      this._heroClonePad = clonePad;
      const totalReal = rawBanners.length;
      const atIdx = (i) => ((i % totalReal) + totalReal) % totalReal;
      const loopList = hasClones
        ? [
            { banner: rawBanners[atIdx(-2)], realIdx: atIdx(-2), isClone: true },
            { banner: rawBanners[atIdx(-1)], realIdx: atIdx(-1), isClone: true },
            ...rawBanners.map((b, i) => ({ banner: b, realIdx: i, isClone: false })),
            { banner: rawBanners[atIdx(0)], realIdx: atIdx(0), isClone: true },
            { banner: rawBanners[atIdx(1)], realIdx: atIdx(1), isClone: true }
          ]
        : rawBanners.map((b, i) => ({ banner: b, realIdx: i, isClone: false }));

      const activeDomIdx = activeIdx + clonePad;
      this._heroDomIndex = activeDomIdx;

      const slidesHtml = loopList.map((item, domIdx) => {
        const b = item.banner;
        const isActive = item.realIdx === activeIdx;
        const isMainDom = domIdx === activeDomIdx && !item.isClone;
        const subtitleHtml = (b.subtitle && String(b.subtitle).trim())
          ? `<p class="curated-banner-desc">${App.escapeHtml(b.subtitle)}</p>`
          : '';
        return `
          <div class="curated-banner-slide ${item.isClone ? 'is-clone ' : ''}${isActive ? 'is-active' : ''}" data-dom-idx="${domIdx}" data-real-idx="${item.realIdx}" aria-hidden="${!isMainDom}" onclick="Catalog.onHeroSlideClick(${domIdx}, event)">
            <img class="curated-banner-bg" src="${App.escapeHtml(b.image_url)}" alt="${App.escapeHtml(b.title)}" loading="eager" fetchpriority="${isMainDom ? 'high' : 'auto'}" decoding="async">
            <div class="curated-banner-overlay">
              <h2 class="curated-banner-title">${App.escapeHtml(b.title)}</h2>
              ${subtitleHtml}
              <div class="curated-banner-actions">
                <button type="button" class="curated-banner-btn" tabindex="${isMainDom ? '0' : '-1'}" data-action="${App.escapeHtml(b.target_action || '')}" onclick="event.stopPropagation(); Catalog.handleBannerAction(this.dataset.action)">
                  ${App.escapeHtml(b.cta_text || 'Belanja Sekarang')}
                </button>
              </div>
            </div>
          </div>
        `;
      }).join('');

      bannerEl.innerHTML = `
        <div class="curated-carousel-track" id="curated-carousel-track">
          ${slidesHtml}
        </div>
        ${controlsHtml}
      `;

      const trackEl = document.getElementById('curated-carousel-track');
      if (trackEl) {
        let scrollSyncRaf = null;
        let scrollIdleTimer = null;
        let isTeleporting = false;

        const checkCloneTeleport = () => {
          if (isTeleporting || !this.isHeroMobileNative() || !this._heroHasClones) return;
          const total = this.heroBanners ? this.heroBanners.length : 0;
          const pad = this._heroClonePad || 0;
          if (total <= 1 || pad === 0) return;
          const curDom = this._heroDomIndex;
          if (curDom >= pad && curDom < total + pad) return;
          const targetDom = this.heroBannerIndex + pad;

          const targetSlide = trackEl.querySelector(`.curated-banner-slide[data-dom-idx="${targetDom}"]`);
          if (!targetSlide) return;
          const targetLeft = Math.max(0, targetSlide.offsetLeft - (trackEl.clientWidth - targetSlide.offsetWidth) / 2);

          isTeleporting = true;
          this._heroDomIndex = targetDom;
          trackEl.style.scrollSnapType = 'none';
          trackEl.scrollLeft = targetLeft;
          const releaseSnap = () => {
            trackEl.style.scrollSnapType = '';
            isTeleporting = false;
          };
          if (typeof requestAnimationFrame === 'function') {
            requestAnimationFrame(() => requestAnimationFrame(releaseSnap));
          } else {
            releaseSnap();
          }
        };

        trackEl.addEventListener('touchstart', () => {
          if (this.isHeroMobileNative()) {
            this.lockHeroAutoplayTemporarily(7000);
          }
        }, { passive: true });

        trackEl.addEventListener('scrollend', () => {
          clearTimeout(scrollIdleTimer);
          checkCloneTeleport();
        }, { passive: true });

        trackEl.addEventListener('scroll', () => {
          if (isTeleporting || !this.isHeroMobileNative()) return;
          clearTimeout(scrollIdleTimer);
          scrollIdleTimer = setTimeout(checkCloneTeleport, 110);
          if (scrollSyncRaf) return;
          scrollSyncRaf = requestAnimationFrame(() => {
            scrollSyncRaf = null;
            const centerX = (trackEl.scrollLeft || 0) + (trackEl.clientWidth || 0) / 2;
            const allSlides = Array.from(trackEl.querySelectorAll('.curated-banner-slide'));
            let bestSlide = null;
            let bestDist = Infinity;
            allSlides.forEach(s => {
              const sCenter = s.offsetLeft + s.offsetWidth / 2;
              const dist = Math.abs(sCenter - centerX);
              if (dist < bestDist) {
                bestDist = dist;
                bestSlide = s;
              }
            });
            if (bestSlide) {
              const domIdx = parseInt(bestSlide.getAttribute('data-dom-idx'), 10);
              const realIdx = parseInt(bestSlide.getAttribute('data-real-idx'), 10);
              if (Number.isFinite(domIdx)) {
                this._heroDomIndex = domIdx;
              }
              if (Number.isFinite(realIdx) && realIdx !== this.heroBannerIndex) {
                this.heroBannerIndex = realIdx;
                allSlides.forEach(s => {
                  const sReal = parseInt(s.getAttribute('data-real-idx'), 10);
                  const sDom = parseInt(s.getAttribute('data-dom-idx'), 10);
                  const sClone = s.classList.contains('is-clone');
                  const active = sReal === realIdx;
                  s.classList.toggle('is-active', active);
                  s.setAttribute('aria-hidden', String(sClone || sDom !== domIdx));
                  const cta = s.querySelector('.curated-banner-btn');
                  if (cta) cta.setAttribute('tabindex', (!sClone && sDom === domIdx) ? '0' : '-1');
                });
                this.syncHeroDots(realIdx);
              }
            }
          });
        }, { passive: true });
      }

      this.applyHeroTrackPosition(activeDomIdx, { instant: true });

      if (!this._heroResizeBound && typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
        this._heroResizeBound = true;
        this._heroLastWinWidth = window.innerWidth;
        window.addEventListener('resize', () => {
          if (window.innerWidth === this._heroLastWinWidth) return;
          this._heroLastWinWidth = window.innerWidth;
          clearTimeout(this._heroResizeTimer);
          this._heroResizeTimer = setTimeout(() => {
            this._heroDragMetrics = null;
            if (this.heroBanners && this.heroBanners.length > 0) {
              this.applyHeroTrackPosition(this._heroDomIndex || 0, { instant: true });
            }
          }, 150);
        }, { passive: true });
      }

      if (!bannerEl.dataset.carouselBound) {
        bannerEl.dataset.carouselBound = 'true';
        bannerEl.addEventListener('mouseenter', () => {
          this._heroBannerPaused = true;
        });
        bannerEl.addEventListener('mouseleave', () => {
          this._heroBannerPaused = false;
        });
        bannerEl.addEventListener('focusin', () => {
          this._heroBannerPaused = true;
        });
        bannerEl.addEventListener('focusout', () => {
          this._heroBannerPaused = false;
        });

        this.bindSwipeGesture(bannerEl, {
          ignoreSelector: '.curated-banner-controls, .curated-banner-btn',
          onStart: () => {
            if (this.isHeroMobileNative()) return;
            this.clearHeroWrapPending();
            this._heroBannerPaused = true;
            this.lockHeroAutoplayTemporarily(7000);
          },
          onMove: (dx) => {
            if (this.isHeroMobileNative()) return;
            if (this.heroBanners.length <= 1) return;
            this.lockHeroAutoplayTemporarily(7000);
            const track = document.getElementById('curated-carousel-track');
            if (track && !track.dataset.draggingHero) {
              track.dataset.draggingHero = '1';
              track.style.transition = 'none';
            }
            this.applyHeroTrackPosition(this._heroDomIndex, { dragOffset: dx * 0.65 });
          },
          onEnd: (dx, cancelled) => {
            if (this.isHeroMobileNative()) return;
            this._heroBannerPaused = false;
            const track = document.getElementById('curated-carousel-track');
            if (track) {
              delete track.dataset.draggingHero;
              track.style.transition = '';
            }
            if (!cancelled && this.heroBanners.length > 1 && Math.abs(dx) > 38) {
              if (dx < 0) this.nextHeroBanner();
              else this.prevHeroBanner();
            } else {
              this.applyHeroTrackPosition(this._heroDomIndex, { instant: false });
            }
            this.lockHeroAutoplayTemporarily(7000);
          }
        });
      }

      this.startHeroAutoplay();
    } catch (e) {
      // Keep fallback
    }
  },

  bindSwipeGesture(el, { ignoreSelector = '', mouseOnly = false, onStart, onMove, onEnd } = {}) {
    if (!el || el.dataset.swipeBound) return;
    el.dataset.swipeBound = 'true';

    let active = false;
    let startX = 0;
    let startY = 0;
    let lastDx = 0;
    let isHorizontal = null;
    let suppressNextClick = false;
    let rafPending = false;
    let moveRafId = null;
    let latestMoveEvent = null;

    el.addEventListener('dragstart', (e) => e.preventDefault());

    el.addEventListener('click', (e) => {
      if (suppressNextClick) {
        e.preventDefault();
        e.stopPropagation();
        suppressNextClick = false;
      }
    }, true);

    const flushMove = () => {
      rafPending = false;
      moveRafId = null;
      if (!active || !isHorizontal) return;
      if (onMove) onMove(lastDx, latestMoveEvent);
    };

    const handleMove = (e) => {
      if (!active) return;
      const dx = e.clientX - startX;
      const dy = e.clientY - startY;

      if (isHorizontal === null && (Math.abs(dx) > 6 || Math.abs(dy) > 6)) {
        isHorizontal = Math.abs(dx) >= Math.abs(dy);
        if (!isHorizontal) {
          active = false;
          if (moveRafId && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(moveRafId);
          rafPending = false;
          moveRafId = null;
          window.removeEventListener('pointermove', handleMove);
          window.removeEventListener('pointerup', handleUp);
          window.removeEventListener('pointercancel', handleUp);
          if (onEnd) onEnd(0, true);
          return;
        }
        el.classList.add('is-dragging');
      }

      if (isHorizontal) {
        lastDx = dx;
        latestMoveEvent = e;
        if (!rafPending && typeof requestAnimationFrame === 'function') {
          rafPending = true;
          moveRafId = requestAnimationFrame(flushMove);
        } else if (typeof requestAnimationFrame !== 'function') {
          if (onMove) onMove(dx, e);
        }
      }
    };

    const handleUp = () => {
      if (!active) return;
      active = false;
      if (moveRafId && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(moveRafId);
      rafPending = false;
      moveRafId = null;
      window.removeEventListener('pointermove', handleMove);
      window.removeEventListener('pointerup', handleUp);
      window.removeEventListener('pointercancel', handleUp);
      el.classList.remove('is-dragging');
      if (Math.abs(lastDx) > 8) {
        suppressNextClick = true;
        setTimeout(() => { suppressNextClick = false; }, 120);
      }
      if (onEnd) onEnd(lastDx, false);
    };

    el.addEventListener('pointerdown', (e) => {
      if (e.button && e.button !== 0) return;
      if (mouseOnly && e.pointerType !== 'mouse') return;
      if (ignoreSelector && e.target.closest && e.target.closest(ignoreSelector)) return;
      active = true;
      startX = e.clientX;
      startY = e.clientY;
      lastDx = 0;
      isHorizontal = null;
      rafPending = false;
      latestMoveEvent = null;
      window.addEventListener('pointermove', handleMove, { passive: true });
      window.addEventListener('pointerup', handleUp, { passive: true });
      window.addEventListener('pointercancel', handleUp, { passive: true });
      if (onStart) onStart(e);
    }, { passive: true });
  },

  getHeroTrackTransform(domIdx, dragOffset = 0) {
    if (dragOffset !== 0) {
      return `translate3d(calc(-${domIdx * 100}% + ${Math.round(dragOffset)}px), 0, 0)`;
    }
    return `translate3d(-${domIdx * 100}%, 0, 0)`;
  },

  clearHeroWrapPending() {
    if (this._heroWrapTimer) {
      clearTimeout(this._heroWrapTimer);
      this._heroWrapTimer = null;
    }
    if (this._heroWrapEndHandler) {
      const track = document.getElementById('curated-carousel-track');
      if (track) track.removeEventListener('transitionend', this._heroWrapEndHandler);
      this._heroWrapEndHandler = null;
    }
    const pad = this._heroClonePad || 0;
    if (this._heroHasClones && !this.isHeroMobileNative() && this._heroDomIndex !== this.heroBannerIndex + pad) {
      this._heroDomIndex = this.heroBannerIndex + pad;
      this.applyHeroTrackPosition(this._heroDomIndex, { instant: true });
    }
  },

  applyHeroTrackPosition(domIdx, { instant = false, dragOffset = 0 } = {}) {
    const track = document.getElementById('curated-carousel-track');
    if (!track) return;

    const total = this.heroBanners ? this.heroBanners.length : 0;
    const pad = this._heroClonePad || 0;
    const realTarget = total > 0 ? (((domIdx - pad) % total + total) % total) : 0;

    if (this.isHeroMobileNative()) {
      track.style.transform = '';
      const targetSlide = track.querySelector(`.curated-banner-slide[data-dom-idx="${domIdx}"]`);
      if (targetSlide) {
        const targetLeft = Math.max(0, targetSlide.offsetLeft - (track.clientWidth - targetSlide.offsetWidth) / 2);
        if (Math.abs((track.scrollLeft || 0) - targetLeft) > 2) {
          if (instant) {
            track.style.scrollSnapType = 'none';
            track.scrollLeft = targetLeft;
            if (typeof requestAnimationFrame === 'function') {
              requestAnimationFrame(() => requestAnimationFrame(() => { track.style.scrollSnapType = ''; }));
            } else {
              track.style.scrollSnapType = '';
            }
          } else {
            track.scrollTo({ left: targetLeft, behavior: 'smooth' });
          }
        }
      }
      if (dragOffset === 0) {
        track.querySelectorAll('.curated-banner-slide').forEach((slide, idx) => {
          const slideReal = parseInt(slide.getAttribute('data-real-idx'), 10);
          const sClone = slide.classList.contains('is-clone');
          const isActive = idx === domIdx || slideReal === realTarget;
          slide.classList.toggle('is-active', isActive);
          slide.setAttribute('aria-hidden', String(sClone || idx !== domIdx));
          const cta = slide.querySelector('.curated-banner-btn');
          if (cta) cta.setAttribute('tabindex', (!sClone && idx === domIdx) ? '0' : '-1');
        });
      }
      return;
    }

    if (instant) {
      track.classList.add('is-instant');
    }
    track.style.transform = this.getHeroTrackTransform(domIdx, dragOffset);

    if (dragOffset === 0) {
      track.querySelectorAll('.curated-banner-slide').forEach((slide, idx) => {
        const slideReal = parseInt(slide.getAttribute('data-real-idx'), 10);
        const sClone = slide.classList.contains('is-clone');
        const isActive = idx === domIdx || slideReal === realTarget;
        slide.classList.toggle('is-active', isActive);
        slide.setAttribute('aria-hidden', String(sClone || idx !== domIdx));
        const cta = slide.querySelector('.curated-banner-btn');
        if (cta) cta.setAttribute('tabindex', (!sClone && idx === domIdx) ? '0' : '-1');
      });
    }

    if (instant) {
      if (typeof requestAnimationFrame === 'function') {
        requestAnimationFrame(() => requestAnimationFrame(() => track.classList.remove('is-instant')));
      } else {
        track.classList.remove('is-instant');
      }
    }
  },

  onHeroSlideClick(domIdx, event) {
    if (event && event.target && event.target.closest && event.target.closest('button, a')) return;
    if (domIdx === this._heroDomIndex) return;
    if (domIdx < this._heroDomIndex) {
      this.prevHeroBanner();
      this.restartHeroAutoplay();
    } else {
      this.nextHeroBanner();
      this.restartHeroAutoplay();
    }
  },

  syncHeroDots(realIdx) {
    document.querySelectorAll('.curated-carousel-dots .curated-dot').forEach((dot) => {
      const idx = parseInt(dot.getAttribute('data-dot-idx'), 10);
      const isActive = idx === realIdx;
      dot.classList.toggle('active', isActive);
      dot.setAttribute('aria-current', String(isActive));
    });
  },

  goToHeroBanner(targetIdx) {
    const total = this.heroBanners ? this.heroBanners.length : 0;
    if (total === 0) return;
    if (this._heroWrapTimer) {
      clearTimeout(this._heroWrapTimer);
      this._heroWrapTimer = null;
    }
    if (this._heroWrapEndHandler) {
      const track = document.getElementById('curated-carousel-track');
      if (track) track.removeEventListener('transitionend', this._heroWrapEndHandler);
      this._heroWrapEndHandler = null;
    }
    const nextIdx = ((targetIdx % total) + total) % total;
    this.heroBannerIndex = nextIdx;
    const pad = this._heroClonePad || 0;
    const domIdx = nextIdx + pad;
    this._heroDomIndex = domIdx;

    this.applyHeroTrackPosition(domIdx, { instant: false });
    this.syncHeroDots(nextIdx);
  },

  stepHeroBanner(delta) {
    const total = this.heroBanners ? this.heroBanners.length : 0;
    if (total <= 1) return;

    if (!this._heroHasClones) {
      this.goToHeroBanner(this.heroBannerIndex + delta);
      return;
    }

    const pad = this._heroClonePad || 0;

    if (this.isHeroMobileNative()) {
      if (this._heroDomIndex < pad || this._heroDomIndex >= total + pad) {
        this._heroDomIndex = this.heroBannerIndex + pad;
        this.applyHeroTrackPosition(this._heroDomIndex, { instant: true });
      }
      const nextDom = this._heroDomIndex + delta;
      const nextReal = ((this.heroBannerIndex + delta) % total + total) % total;
      this._heroDomIndex = nextDom;
      this.heroBannerIndex = nextReal;
      this.applyHeroTrackPosition(nextDom, { instant: false });
      this.syncHeroDots(nextReal);
      return;
    }

    this.clearHeroWrapPending();

    const nextDom = this._heroDomIndex + delta;
    const nextReal = ((this.heroBannerIndex + delta) % total + total) % total;
    this._heroDomIndex = nextDom;
    this.heroBannerIndex = nextReal;

    this.applyHeroTrackPosition(nextDom, { instant: false });
    this.syncHeroDots(nextReal);

    if (nextDom < pad || nextDom >= total + pad) {
      const snapDom = nextReal + pad;
      const track = document.getElementById('curated-carousel-track');
      const finishSnap = () => {
        if (this._heroWrapTimer) {
          clearTimeout(this._heroWrapTimer);
          this._heroWrapTimer = null;
        }
        if (this._heroWrapEndHandler && track) {
          track.removeEventListener('transitionend', this._heroWrapEndHandler);
        }
        this._heroWrapEndHandler = null;
        this._heroDomIndex = snapDom;
        this.applyHeroTrackPosition(snapDom, { instant: true });
      };
      if (track) {
        this._heroWrapEndHandler = (ev) => {
          if (ev.target === track && ev.propertyName === 'transform') {
            finishSnap();
          }
        };
        track.addEventListener('transitionend', this._heroWrapEndHandler);
      }
      this._heroWrapTimer = setTimeout(finishSnap, 560);
    }
  },

  toggleHeroAutoplay() {
    this._heroUserPaused = !this._heroUserPaused;
    const isPaused = Boolean(this._heroUserPaused);
    if (isPaused) {
      this.stopHeroAutoplay();
    } else {
      this.startHeroAutoplay();
    }
    const iconSvg = isPaused
      ? '<svg viewBox="0 0 24 24" width="12" height="12" fill="currentColor" aria-hidden="true"><polygon points="6 4 20 12 6 20 6 4"></polygon></svg>'
      : '<svg viewBox="0 0 24 24" width="12" height="12" fill="currentColor" aria-hidden="true"><rect x="6" y="4" width="4" height="16" rx="1"></rect><rect x="14" y="4" width="4" height="16" rx="1"></rect></svg>';
    document.querySelectorAll('.curated-pause-btn').forEach(btn => {
      btn.innerHTML = iconSvg;
      btn.setAttribute('aria-pressed', String(isPaused));
      btn.setAttribute('aria-label', isPaused ? 'Putar slide otomatis' : 'Jeda slide otomatis');
      btn.setAttribute('title', isPaused ? 'Putar' : 'Jeda');
    });
  },

  nextHeroBanner() {
    this.stepHeroBanner(1);
  },

  prevHeroBanner() {
    this.stepHeroBanner(-1);
  },

  lockHeroAutoplayTemporarily(ms = 7000) {
    this._heroManualLockUntil = Date.now() + ms;
    this.stopHeroAutoplay();
    if (this._heroLockTimer) {
      clearTimeout(this._heroLockTimer);
      this._heroLockTimer = null;
    }
    if (this._heroUserPaused) return;
    this._heroLockTimer = setTimeout(() => {
      this._heroLockTimer = null;
      if (!this._heroUserPaused && !this._heroBannerPaused) {
        this.startHeroAutoplay();
      }
    }, ms);
  },

  startHeroAutoplay() {
    this.stopHeroAutoplay();
    if (this._heroUserPaused) return;
    if (this._heroManualLockUntil && Date.now() < this._heroManualLockUntil) return;
    if (!this.heroBanners || this.heroBanners.length <= 1) return;
    if (typeof window !== 'undefined' && typeof window.matchMedia === 'function' && window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      return;
    }

    this._heroCarouselTimer = setInterval(() => {
      if (this._heroBannerPaused || this._heroUserPaused) return;
      if (this._heroManualLockUntil && Date.now() < this._heroManualLockUntil) return;
      if (window.App && App.activeView !== 'catalog') return;
      if (document.hidden) return;
      this.nextHeroBanner();
    }, 5000);
  },

  stopHeroAutoplay() {
    if (this._heroCarouselTimer) {
      clearInterval(this._heroCarouselTimer);
      this._heroCarouselTimer = null;
    }
  },

  restartHeroAutoplay() {
    this.lockHeroAutoplayTemporarily(7000);
  },

  async switchHeroBanner(bannerId) {
    if (!this.heroBanners || this.heroBanners.length === 0) {
      await this.renderHeroBanner();
    }
    const idx = this.heroBanners.findIndex(b => b.id === bannerId);
    this.goToHeroBanner(idx >= 0 ? idx : 0);
    this.restartHeroAutoplay();
  },

  handleBannerAction(targetAction) {
    const raw = String(targetAction || '').trim();
    if (!raw) {
      document.getElementById('category-carousel-section')?.scrollIntoView({ behavior: 'smooth' });
      return;
    }
    if (raw === 'deals') {
      App.navigate('deals');
      return;
    }
    if (raw === 'explore') {
      App.navigate('explore');
      return;
    }
    if (raw === 'catalog') {
      App.navigate('catalog');
      return;
    }
    if (raw === 'favorites') {
      App.navigate('favorites');
      return;
    }
    if (raw === 'orders') {
      App.navigate('orders');
      return;
    }
    if (raw === 'filter:like_new') {
      if (window.App && App.activeView !== 'catalog') {
        App.navigate('catalog');
      }
      this.toggleQuickFilter('like_new', null);
      document.getElementById('category-carousel-section')?.scrollIntoView({ behavior: 'smooth' });
      return;
    }
    if (raw.startsWith('search:')) {
      const kw = raw.slice(7).trim();
      if (kw) {
        this.quickSearch(kw);
        return;
      }
      App.navigate('explore');
      return;
    }
    if (raw.startsWith('store:')) {
      const storeId = parseInt(raw.slice(6), 10);
      if (storeId > 0) {
        this.openStorePage(storeId);
        return;
      }
    }
    if (raw.startsWith('category:')) {
      const cat = raw.replace('category:', '').trim();
      if (window.App && App.activeView !== 'catalog') {
        App.navigate('catalog');
      }
      this.setCategory(cat || 'Semua');
      document.getElementById('category-carousel-section')?.scrollIntoView({ behavior: 'smooth' });
      return;
    }
    document.getElementById('category-carousel-section')?.scrollIntoView({ behavior: 'smooth' });
  },

  resolveProductImage(db, prod) {
    if (!prod) return 'assets/images/leather-bag.svg';
    if (prod.primary_image) return prod.primary_image;
    const fromCatalog = this.products.find(cp => cp.id === prod.id);
    if (fromCatalog && fromCatalog.primary_image) return fromCatalog.primary_image;
    return 'assets/images/leather-bag.svg';
  },

  setupInfiniteHorizontalLoop(scrollEl, originalCount, opts = {}) {
    if (!scrollEl || originalCount < 2) return;
    const trackEl = opts.trackEl || scrollEl;
    const itemSelector = opts.itemSelector || ':scope > *';

    const measureAndInit = () => {
      const items = trackEl.querySelectorAll(itemSelector);
      if (items.length < originalCount * 3) return;
      const setWidth = items[originalCount].offsetLeft - items[0].offsetLeft;
      if (setWidth <= 0) return;

      scrollEl._loopSetWidth = setWidth;
      scrollEl._isJumpingLoop = true;
      const prevBehavior = scrollEl.style.scrollBehavior;
      scrollEl.style.scrollBehavior = 'auto';
      scrollEl.scrollLeft = setWidth;
      scrollEl.style.scrollBehavior = prevBehavior || '';
      requestAnimationFrame(() => {
        scrollEl._isJumpingLoop = false;
      });
    };

    requestAnimationFrame(() => requestAnimationFrame(measureAndInit));

    if (!scrollEl._loopScrollBound) {
      scrollEl._loopScrollBound = true;
      let settleTimer = null;

      const normalizeLoop = (tight = false) => {
        const w = scrollEl._loopSetWidth;
        if (!w || scrollEl._isJumpingLoop) return;
        const low = tight ? w * 0.5 : w * 0.22;
        const high = tight ? w * 1.5 : w * 1.78;
        let nextLeft = null;

        if (scrollEl.scrollLeft <= low) {
          nextLeft = scrollEl.scrollLeft + w;
        } else if (scrollEl.scrollLeft >= high) {
          nextLeft = scrollEl.scrollLeft - w;
        }

        if (nextLeft !== null) {
          scrollEl._isJumpingLoop = true;
          const prevBehavior = scrollEl.style.scrollBehavior;
          scrollEl.style.scrollBehavior = 'auto';
          scrollEl.scrollLeft = nextLeft;
          scrollEl.style.scrollBehavior = prevBehavior || '';
          requestAnimationFrame(() => {
            scrollEl._isJumpingLoop = false;
          });
        }
      };

      scrollEl.addEventListener('scroll', () => {
        if (scrollEl._isJumpingLoop) return;
        normalizeLoop(false);
        clearTimeout(settleTimer);
        settleTimer = setTimeout(() => normalizeLoop(true), 130);
      }, { passive: true });
    }
  },

  renderTrendingStores() {
    const gridEl = document.querySelector('.trending-stores-grid');
    if (!gridEl) return;

    const db = null;
    const rawVendors = Array.isArray(this.vendors) ? this.vendors : [];
    if (!rawVendors.length) return;

    const mode = this.trendingMode || 'random';
    const limit = Math.max(1, parseInt(this.trendingLimit, 10) || 4);
    let vendorsList = [];

    if (mode === 'manual') {
      const pinned = rawVendors
        .filter(v => v.is_featured === true || v.is_featured === 1)
        .sort((a, b) => (parseInt(a.featured_order, 10) || 0) - (parseInt(b.featured_order, 10) || 0) || (a.id - b.id));
      vendorsList = (pinned.length > 0 ? pinned : rawVendors).slice(0, limit);
    } else {
      const shuffled = [...rawVendors];
      for (let i = shuffled.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1));
        [shuffled[i], shuffled[j]] = [shuffled[j], shuffled[i]];
      }
      vendorsList = shuffled.slice(0, limit);
    }

    const resolveImage = (prod) => {
      if (prod && prod.primary_image) return prod.primary_image;
      if (db && typeof this.resolveProductImage === 'function') return this.resolveProductImage(db, prod);
      return 'assets/images/denim-jacket.svg';
    };

    const storeCards = vendorsList.map((v, idx) => {
      const liveVendorProds = (this.products || []).filter(p => p.vendor_id == v.id && p.is_active !== false);
      const fallbackPreviews = Array.isArray(v.preview_products) ? v.preview_products : [];
      const vendorProds = liveVendorProds.length ? liveVendorProds : fallbackPreviews;
      const topTwo = (fallbackPreviews.length ? fallbackPreviews : vendorProds).slice(0, 2);
      const customCover = (v.cover_image_url || '').trim();
      const coverImage = customCover || resolveImage(topTwo[0] || vendorProds[0]);

      return `
        <div class="trending-store-card reveal-stagger" tabindex="0" role="button" style="--stagger-i:${idx}; background:#0F172A;" data-vendor-id="${v.id}" data-store-name="${App.escapeHtml(v.store_name)}" onclick="Catalog.openStorePage(Number(this.dataset.vendorId))" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();Catalog.openStorePage(Number(this.dataset.vendorId));}">
          <img class="trending-store-bg" src="${App.escapeHtml(coverImage)}" alt="${App.escapeHtml(v.store_name)}" loading="lazy" decoding="async">
          <div class="trending-store-overlay">
            <div class="trending-store-info">
              <div class="trending-store-name" style="text-shadow:0 2px 8px rgba(0,0,0,0.45);">${App.escapeHtml(v.store_name)}</div>
              <div class="trending-store-previews">
                ${topTwo.map(tp => `
                  <div class="mini-preview-card" onclick="event.stopPropagation(); Catalog.openDetail(${tp.id});">
                    <img class="mini-preview-img" src="${App.escapeHtml(resolveImage(tp))}" alt="${App.escapeHtml(tp.name)}" loading="lazy" decoding="async">
                    <span class="mini-preview-pill">${App.formatRupiah(tp.price)}</span>
                  </div>
                `).join('')}
              </div>
            </div>
          </div>
        </div>
      `;
    });

    const activeAll = (this.products || []).filter(p => p.is_active !== false);
    const isPhotoImg = (img) => Boolean(img) && !/\.svg(\?|$)/i.test(String(img));
    const isLikeNewCond = (cond) => {
      const c = String(cond || '').toLowerCase();
      return c.includes('seperti baru') || c.includes('mint') || c.includes('95') || c.includes('98');
    };
    const likeNewPhoto = activeAll.filter(p => isPhotoImg(p.primary_image) && isLikeNewCond(p.condition_desc));
    const anyPhoto = activeAll.filter(p => isPhotoImg(p.primary_image));
    const likeNewPool = likeNewPhoto.length ? likeNewPhoto : (anyPhoto.length ? anyPhoto : activeAll);
    const likeNewTopTwo = likeNewPool.slice(0, 2);
    const likeNewCover = likeNewTopTwo[0] ? resolveImage(likeNewTopTwo[0]) : 'assets/images/banner-editorial.svg';

    storeCards.push(`
      <div class="trending-store-card reveal-stagger" tabindex="0" role="button" style="--stagger-i:${vendorsList.length}; background:#0F172A;" onclick="Catalog.toggleQuickFilter('like_new', null);" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();Catalog.toggleQuickFilter('like_new',null);}">
        <img class="trending-store-bg" src="${App.escapeHtml(likeNewCover)}" alt="Kurasi Kondisi Seperti Baru" loading="lazy" decoding="async">
        <div class="trending-store-overlay">
          <div class="trending-store-info">
            <div class="trending-store-name" style="text-shadow:0 2px 8px rgba(0,0,0,0.45);">Kondisi Seperti Baru</div>
            <div class="trending-store-previews">
              ${likeNewTopTwo.length > 0 ? likeNewTopTwo.map(tp => `
                <div class="mini-preview-card" onclick="event.stopPropagation(); Catalog.openDetail(${tp.id});">
                  <img class="mini-preview-img" src="${App.escapeHtml(resolveImage(tp))}" alt="${App.escapeHtml(tp.name)}" loading="lazy" decoding="async">
                  <span class="mini-preview-pill">${App.formatRupiah(tp.price)}</span>
                </div>
              `).join('') : `
                <div class="mini-preview-card">
                  <img class="mini-preview-img" src="assets/images/banner-editorial.svg" alt="Kurasi Pilihan" loading="lazy" decoding="async">
                  <span class="mini-preview-pill">Terkurasi</span>
                </div>
              `}
            </div>
          </div>
        </div>
      </div>
    `);

    gridEl.innerHTML = storeCards.join('');

    let dragStartScrollLeft = 0;
    this.bindSwipeGesture(gridEl, {
      mouseOnly: true,
      ignoreSelector: 'button, a',
      onStart: () => {
        dragStartScrollLeft = gridEl.scrollLeft || 0;
      },
      onMove: (dx) => {
        gridEl.scrollLeft = dragStartScrollLeft - dx;
      }
    });

    this.syncTrendingStoresNav();
    if (!this._trendingResizeBound && typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
      this._trendingResizeBound = true;
      this._trendingLastWinWidth = window.innerWidth;
      window.addEventListener('resize', () => {
        if (window.innerWidth === this._trendingLastWinWidth) return;
        this._trendingLastWinWidth = window.innerWidth;
        clearTimeout(this._trendingResizeTimer);
        this._trendingResizeTimer = setTimeout(() => this.syncTrendingStoresNav(), 150);
      }, { passive: true });
    }
  },

  syncTrendingStoresNav() {
    const gridEl = document.querySelector('.trending-stores-grid');
    const arrows = document.getElementById('trending-stores-arrows');
    if (!gridEl || !arrows) return;
    const hasOverflow = gridEl.scrollWidth > gridEl.clientWidth + 6;
    arrows.style.display = hasOverflow ? 'flex' : 'none';
  },

  scrollTrendingStores(direction = 1) {
    const gridEl = document.querySelector('.trending-stores-grid');
    if (!gridEl) return;
    const card = gridEl.querySelector('.trending-store-card');
    const step = card ? (card.getBoundingClientRect().width + 18) : 280;
    const maxScroll = Math.max(0, gridEl.scrollWidth - gridEl.clientWidth);
    if (direction > 0 && gridEl.scrollLeft >= maxScroll - 8) {
      gridEl.scrollTo({ left: 0, behavior: 'smooth' });
      return;
    }
    if (direction < 0 && gridEl.scrollLeft <= 8) {
      gridEl.scrollTo({ left: maxScroll, behavior: 'smooth' });
      return;
    }
    if (typeof gridEl.scrollBy === 'function') {
      gridEl.scrollBy({ left: direction * step, behavior: 'smooth' });
    } else {
      gridEl.scrollLeft = (gridEl.scrollLeft || 0) + direction * step;
    }
  },

  filterByVendor(vendorId) {
    return this.openStorePage(vendorId);
  },

  getCategoryIconSvg(iconOrCatName) {
    switch (iconOrCatName) {
      case 'shirt':
      case 'Pakaian':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.38 3.46L16 2a4 4 0 0 1-8 0L3.62 3.46a2 2 0 0 0-1.34 2.23l.58 3.47a1 1 0 0 0 .99.84H6v10c0 1.1.9 2 2 2h8a2 2 0 0 0 2-2V10h2.15a1 1 0 0 0 .99-.84l.58-3.47a2 2 0 0 0-1.34-2.23z"></path></svg>`;
      case 'bag':
      case 'Tas & Aksesori':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 2L3 6v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6l-3-4z"></path><line x1="3" y1="6" x2="21" y2="6"></line><path d="M16 10a4 4 0 0 1-8 0"></path></svg>`;
      case 'camera':
      case 'Elektronik & Gadget':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M23 19a2 2 0 0 1-2 2H3a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4l2-3h6l2 3h4a2 2 0 0 1 2 2z"></path><circle cx="12" cy="13" r="4"></circle></svg>`;
      case 'shoe':
      case 'Sepatu':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 17h16a1.5 1.5 0 0 0 1.5-1.5c0-1.6-1.2-2.6-3.1-3.1l-3.9-1.1L11.5 7A2 2 0 0 0 9.8 6H7a1 1 0 0 0-1 1v3.5c0 1.1-.8 2-2 2.2V17z"></path><line x1="3" y1="20" x2="21" y2="20"></line></svg>`;
      case 'sparkle':
      case 'Hobi & Koleksi':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="9"></circle><circle cx="12" cy="12" r="3"></circle><path d="M12 3v3"></path><path d="M18.36 5.64l-2.12 2.12"></path></svg>`;
      case 'watch':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="6"></circle><polyline points="12 9 12 12 14 13"></polyline><path d="M9 6.7V3a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v3.7"></path><path d="M15 17.3V21a1 1 0 0 1-1 1h-4a1 1 0 0 1-1-1v-3.7"></path></svg>`;
      case 'home':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 9.5L12 3l9 6.5V20a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V9.5z"></path><path d="M9 21V12h6v9"></path></svg>`;
      case 'book':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20"></path><path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z"></path></svg>`;
      case 'music':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 18V5l12-2v13"></path><circle cx="6" cy="18" r="3"></circle><circle cx="18" cy="16" r="3"></circle></svg>`;
      case 'gift':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="20 12 20 22 4 22 4 12"></polyline><rect x="2" y="7" width="20" height="5" rx="1"></rect><line x1="12" y1="22" x2="12" y2="7"></line><path d="M12 7H7.5a2.5 2.5 0 0 1 0-5C11 2 12 7 12 7z"></path><path d="M12 7h4.5a2.5 2.5 0 0 0 0-5C13 2 12 7 12 7z"></path></svg>`;
      case 'star':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>`;
      case 'tag':
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.59 13.41l-7.17 7.17a2 2 0 0 1-2.83 0L2 12V2h10l8.59 8.59a2 2 0 0 1 0 2.82z"></path><line x1="7" y1="7" x2="7.01" y2="7"></line></svg>`;
      default:
        return `<svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="3" width="7" height="7" rx="1.5"></rect><rect x="14" y="3" width="7" height="7" rx="1.5"></rect><rect x="14" y="14" width="7" height="7" rx="1.5"></rect><rect x="3" y="14" width="7" height="7" rx="1.5"></rect></svg>`;
    }
  },

  renderCategoriesFeatureGrid() {
    let section = document.getElementById('categories-feature-section');
    if (!section) {
      const anchor = document.querySelector('.trending-stores-section');
      if (!anchor) return;
      section = document.createElement('div');
      section.id = 'categories-feature-section';
      section.className = 'categories-feature-section';
      anchor.parentNode.insertBefore(section, anchor.nextSibling);
    }

    const activeHomeCats = this.getActiveCmsCategories().filter(c => c.show_home_card !== false);
    const cards = [
      { name: 'Semua', label: 'Semua Pilihan', icon: 'grid' },
      ...activeHomeCats.map(c => ({
        name: c.name,
        label: c.label || c.name,
        icon: c.icon || c.name
      }))
    ];

    this._categoryCardList = cards;
    this._catMobileMode = typeof window !== 'undefined' && window.innerWidth <= 639;

    section.innerHTML = `
      <div class="categories-section-header">
        <button type="button" class="categories-unified-trigger" onclick="App.navigate('explore');" title="Lihat Semua Kategori" aria-label="Kategori Pilihan, Lihat Semua">
          <span class="section-headline" style="margin:0;">Kategori Pilihan</span>
          <span class="categories-unified-cta" aria-hidden="true">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><polyline points="9 18 15 12 9 6"></polyline></svg>
          </span>
        </button>
      </div>
      <div class="categories-carousel-viewport" id="categories-carousel-viewport">
        <div class="categories-carousel-track" id="categories-carousel-track">
          ${cards.map((c, idx) => {
            const isActive = (this.activeCategory || 'Semua') === c.name;
            return `
              <button type="button" class="category-feature-card ${isActive ? 'is-active' : ''}" data-cat-name="${App.escapeHtml(c.name)}" data-cat-idx="${idx}" onclick="Catalog.selectCategoryFromCard(this.dataset.catName)" aria-pressed="${isActive ? 'true' : 'false'}">
                <div class="category-feature-content">
                  <span class="category-feature-title">${App.escapeHtml(c.label)}</span>
                </div>
                <div class="category-feature-icon-box" aria-hidden="true">
                  ${this.getCategoryIconSvg(c.icon || c.name)}
                </div>
              </button>
            `;
          }).join('')}
        </div>
      </div>
    `;

    const viewport = document.getElementById('categories-carousel-viewport');
    const initIdx = Math.max(0, cards.findIndex(c => c.name === (this.activeCategory || 'Semua')));
    this._catFloatPos = initIdx;
    this.renderCategoryCarouselAt(this._catFloatPos);

    if (!this._catResizeBound && typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
      this._catResizeBound = true;
      this._catLastWinWidth = window.innerWidth;
      window.addEventListener('resize', () => {
        if (window.innerWidth === this._catLastWinWidth) return;
        this._catLastWinWidth = window.innerWidth;
        clearTimeout(this._catResizeTimer);
        this._catResizeTimer = setTimeout(() => {
          this.renderCategoryCarouselAt(this._catFloatPos || 0);
        }, 150);
      }, { passive: true });
    }
    if (viewport && !viewport.dataset.carouselBound) {
      viewport.dataset.carouselBound = 'true';
      viewport.addEventListener('mouseenter', () => {
        this._catCarouselPaused = true;
      });
      viewport.addEventListener('mouseleave', () => {
        this._catCarouselPaused = false;
      });
      viewport.addEventListener('focusin', () => {
        this._catCarouselPaused = true;
      });
      viewport.addEventListener('focusout', () => {
        this._catCarouselPaused = false;
      });

      let dragStartPos = 0;
      let prevDx = 0;
      let prevTs = 0;
      let velocityPxPerMs = 0;

      this.bindSwipeGesture(viewport, {
        onStart: () => {
          this._catCarouselPaused = true;
          if (this._catAnimRaf) {
            cancelAnimationFrame(this._catAnimRaf);
            this._catAnimRaf = null;
          }
          dragStartPos = Number.isFinite(this._catFloatPos) ? this._catFloatPos : 0;
          prevDx = 0;
          prevTs = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
          velocityPxPerMs = 0;
          viewport.classList.add('is-dragging');
        },
        onMove: (dx) => {
          const metrics = this.getCategoryCarouselMetrics();
          const pos1 = (metrics && metrics.pos1) ? metrics.pos1 : 200;
          const nowTs = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
          const dt = Math.max(1, nowTs - prevTs);
          velocityPxPerMs = (dx - prevDx) / dt;
          prevDx = dx;
          prevTs = nowTs;
          this._catFloatPos = dragStartPos - (dx / pos1);
          this.renderCategoryCarouselAt(this._catFloatPos);
        },
        onEnd: (dx, cancelled) => {
          this._catCarouselPaused = false;
          viewport.classList.remove('is-dragging');
          const metrics = this.getCategoryCarouselMetrics();
          const total = metrics ? metrics.total : 6;
          const pos1 = (metrics && metrics.pos1) ? metrics.pos1 : 200;
          if (cancelled || !metrics || !total) {
            this.animateCategoryCarouselTo(Math.round(dragStartPos), 260);
            return;
          }
          const projected = this._catFloatPos - ((velocityPxPerMs * 110) / pos1);
          let targetPos = Math.round(projected);
          if (Math.abs(dx) > 26 && targetPos === Math.round(dragStartPos)) {
            targetPos += (dx < 0 ? 1 : -1);
          }
          this.animateCategoryCarouselTo(targetPos, 340);
          const wrappedIdx = ((targetPos % total) + total) % total;
          const nextCat = metrics.cardEls[wrappedIdx]?.getAttribute('data-cat-name') || 'Semua';
          if (nextCat !== (this.activeCategory || 'Semua')) {
            this.setCategory(nextCat, { keepScroll: true, skipCarouselSnap: true });
          }
        }
      });
    }

    this.stopCategoryCarouselAutoplay();
  },

  getCategoryCarouselMetrics() {
    const viewport = document.getElementById('categories-carousel-viewport');
    const track = document.getElementById('categories-carousel-track');
    if (!track) return null;
    const cardEls = Array.from(track.querySelectorAll('.category-feature-card'));
    const total = cardEls.length;
    if (!total) return null;

    const vw = (viewport && viewport.clientWidth) ? viewport.clientWidth : (typeof window !== 'undefined' ? window.innerWidth : 1024);
    const isMobile = typeof window !== 'undefined' && window.innerWidth <= 639;
    const cardW = (cardEls[0] && cardEls[0].offsetWidth) ? cardEls[0].offsetWidth : (isMobile ? Math.min(268, Math.max(200, vw - 104)) : 252);

    const pos2 = isMobile
      ? Math.round((cardW * 0.96 + 12) * 1.95)
      : Math.max(260, Math.round(Math.min(cardW * 1.88, (vw - cardW * 0.86) / 2 - 10)));
    const pos1 = isMobile
      ? Math.round(cardW * 0.96 + 12)
      : Math.round(pos2 * 0.53);
    const pos3 = isMobile
      ? Math.round(pos1 * 2.5)
      : Math.round(pos2 + cardW * 0.65);

    this._catPos1 = pos1;
    return { viewport, track, cardEls, total, vw, isMobile, cardW, pos1, pos2, pos3 };
  },

  renderCategoryCarouselAt(pos, precomputedMetrics = null) {
    const metrics = precomputedMetrics || this.getCategoryCarouselMetrics();
    if (!metrics) return;
    const { cardEls, total, isMobile, pos1, pos2, pos3 } = metrics;
    const half = total / 2;

    const interp = (absD, stops) => {
      if (absD <= stops[0][0]) return stops[0][1];
      for (let i = 1; i < stops.length; i++) {
        if (absD <= stops[i][0]) {
          const [d0, v0] = stops[i - 1];
          const [d1, v1] = stops[i];
          const t = (absD - d0) / Math.max(0.0001, d1 - d0);
          return v0 + (v1 - v0) * t;
        }
      }
      return stops[stops.length - 1][1];
    };

    cardEls.forEach((card, idx) => {
      let d = (((idx - pos) % total) + total + half) % total - half;
      const sign = d >= 0 ? 1 : -1;
      const absD = Math.abs(d);

      const x = sign * interp(absD, [[0, 0], [1, pos1], [2, pos2], [3, pos3]]);
      const scale = isMobile
        ? interp(absD, [[0, 1], [1, 0.92], [2, 0.84], [3, 0.74]])
        : interp(absD, [[0, 1.08], [1, 0.94], [2, 0.85], [3, 0.74]]);
      const opacity = isMobile
        ? interp(absD, [[0, 1], [1, 0.58], [1.75, 0], [3, 0]])
        : interp(absD, [[0, 1], [1, 0.72], [2, 0.45], [2.65, 0], [3, 0]]);
      const z = Math.max(1, Math.round(100 - absD * 25));
      const pointer = opacity < 0.08 ? 'none' : 'auto';
      const isCenter = absD < 0.5;

      card.classList.toggle('is-active', isCenter);
      card.setAttribute('aria-pressed', String(isCenter));
      card.style.setProperty('--cat-x', `${Math.round(x)}px`);
      card.style.setProperty('--cat-scale', scale.toFixed(4));
      card.style.setProperty('--cat-opacity', opacity.toFixed(3));
      card.style.setProperty('--cat-z', String(z));
      card.style.setProperty('--cat-pointer', pointer);
      card.dataset.catDelta = String(d);
    });
  },

  animateCategoryCarouselTo(targetPos, duration = 340) {
    if (this._catAnimRaf) {
      cancelAnimationFrame(this._catAnimRaf);
      this._catAnimRaf = null;
    }
    const cachedMetrics = this.getCategoryCarouselMetrics();
    const startPos = Number.isFinite(this._catFloatPos) ? this._catFloatPos : 0;
    const diff = targetPos - startPos;
    if (Math.abs(diff) < 0.001 || typeof requestAnimationFrame !== 'function') {
      this._catFloatPos = targetPos;
      this.renderCategoryCarouselAt(targetPos, cachedMetrics);
      return;
    }
    const startTs = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
    const step = (nowTs) => {
      const elapsed = Math.max(0, (nowTs || Date.now()) - startTs);
      const t = Math.min(1, elapsed / duration);
      const eased = 1 - Math.pow(1 - t, 3);
      this._catFloatPos = startPos + diff * eased;
      this.renderCategoryCarouselAt(this._catFloatPos, cachedMetrics);
      if (t < 1) {
        this._catAnimRaf = requestAnimationFrame(step);
      } else {
        this._catFloatPos = targetPos;
        this._catAnimRaf = null;
        this.renderCategoryCarouselAt(targetPos, cachedMetrics);
      }
    };
    this._catAnimRaf = requestAnimationFrame(step);
  },

  layoutCategoryFadingCarousel() {
    this.renderCategoryCarouselAt(Number.isFinite(this._catFloatPos) ? this._catFloatPos : 0);
  },

  scrollToCategoriesShowcase() {
    const section = document.getElementById('categories-feature-section');
    if (!section) return;
    const header = document.querySelector('.shop-top-header');
    const headerHeight = header && header.getBoundingClientRect ? header.getBoundingClientRect().height : 74;
    if (typeof window.scrollTo === 'function' && section.getBoundingClientRect) {
      const targetTop = Math.max(0, window.scrollY + section.getBoundingClientRect().top - headerHeight - 14);
      window.scrollTo({ top: targetTop, behavior: 'smooth' });
    } else if (typeof section.scrollIntoView === 'function') {
      section.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
  },

  selectCategoryFromCard(catName) {
    const metrics = this.getCategoryCarouselMetrics();
    if (metrics) {
      const targetIdx = metrics.cardEls.findIndex(el => el.getAttribute('data-cat-name') === catName);
      if (targetIdx >= 0) {
        const curRounded = Math.round(Number.isFinite(this._catFloatPos) ? this._catFloatPos : 0);
        const total = metrics.total;
        const delta = (((targetIdx - curRounded) % total) + total + Math.floor(total / 2)) % total - Math.floor(total / 2);
        this.animateCategoryCarouselTo(curRounded + delta, 340);
      }
    }
    const current = this.activeCategory || 'Semua';
    if (current === catName) return;
    this.setCategory(catName, { keepScroll: true, skipCarouselSnap: true });
    this.scrollToCategoriesShowcase();
  },

  syncCategoryCardActiveState(opts = {}) {
    if (opts.skipCarouselSnap || this._catAnimRaf) return;
    const metrics = this.getCategoryCarouselMetrics();
    if (!metrics) return;
    const current = this.activeCategory || 'Semua';
    const targetIdx = metrics.cardEls.findIndex(el => el.getAttribute('data-cat-name') === current);
    if (targetIdx >= 0) {
      const curRounded = Math.round(Number.isFinite(this._catFloatPos) ? this._catFloatPos : 0);
      const total = metrics.total;
      const delta = (((targetIdx - curRounded) % total) + total + Math.floor(total / 2)) % total - Math.floor(total / 2);
      if (delta !== 0) {
        this.animateCategoryCarouselTo(curRounded + delta, 320);
      } else {
        this.renderCategoryCarouselAt(curRounded);
      }
    }
  },

  rotateCategoryCarousel(direction = 1) {
    const metrics = this.getCategoryCarouselMetrics();
    if (!metrics || metrics.total <= 1) return;
    const curRounded = Math.round(Number.isFinite(this._catFloatPos) ? this._catFloatPos : 0);
    const targetPos = curRounded + (direction >= 0 ? 1 : -1);
    this.animateCategoryCarouselTo(targetPos, 340);
    const wrappedIdx = ((targetPos % metrics.total) + metrics.total) % metrics.total;
    const nextCat = metrics.cardEls[wrappedIdx]?.getAttribute('data-cat-name') || 'Semua';
    this.setCategory(nextCat, { keepScroll: true, skipCarouselSnap: true });
  },

  startCategoryCarouselAutoplay() {
    this.stopCategoryCarouselAutoplay();
  },

  stopCategoryCarouselAutoplay() {
    if (this._catCarouselTimer) {
      clearInterval(this._catCarouselTimer);
      this._catCarouselTimer = null;
    }
  },

  restartCategoryCarouselAutoplay() {
    this.stopCategoryCarouselAutoplay();
  },

  rotateProductCarousel(direction = 1) {
    const track = document.getElementById('category-carousel-track');
    if (!track || typeof track.scrollBy !== 'function') return;
    const gap = (typeof window !== 'undefined' && window.innerWidth <= 640) ? 10 : 14;
    const step = (track.clientWidth || 600) + gap;
    const maxScroll = Math.max(0, track.scrollWidth - track.clientWidth);
    if (direction > 0 && track.scrollLeft >= maxScroll - 8) {
      track.scrollTo({ left: 0, behavior: 'smooth' });
      return;
    }
    if (direction < 0 && track.scrollLeft <= 8) {
      track.scrollTo({ left: maxScroll, behavior: 'smooth' });
      return;
    }
    track.scrollBy({ left: direction * step, behavior: 'smooth' });
  },

  renderStoryChips() {
    const bar = document.querySelector('.story-chips-bar');
    if (!bar) return;

    const chips = [
      { name: 'Semua', label: 'Semua', icon: 'AL', bg: '#EFF6FF', action: "Catalog.setCategory('Semua')" },
      { name: 'Diskon', label: 'Holiday Sale', icon: '%', bg: '#FEE2E2', action: "Catalog.toggleQuickFilter('discount', this)" },
      { name: 'Pakaian', label: 'Pakaian Vintage', icon: 'PK', bg: '#DBEAFE', action: "Catalog.setCategory('Pakaian')" },
      { name: 'Tas & Aksesori', label: 'Tas & Aksesori', icon: 'TA', bg: '#EFF6FF', action: "Catalog.setCategory('Tas & Aksesori')" },
      { name: 'Elektronik & Gadget', label: 'Audio & Kamera', icon: 'EL', bg: '#DBEAFE', action: "Catalog.setCategory('Elektronik & Gadget')" },
      { name: 'Sepatu', label: 'Sepatu & Boots', icon: 'SP', bg: '#EFF6FF', action: "Catalog.setCategory('Sepatu')" },
      { name: 'Hobi & Koleksi', label: 'Hobi & Koleksi', icon: 'HB', bg: '#DBEAFE', action: "Catalog.setCategory('Hobi & Koleksi')" }
    ];

    bar.innerHTML = chips.map(c => {
      const isActive = (c.name === 'Diskon' && this.activeQuickFilter === 'discount') || (c.name === this.activeCategory && !this.activeQuickFilter);
      return `
        <button type="button" class="story-chip ${isActive ? 'active' : ''}" onclick="${c.action}">
          <span class="story-chip-thumb" style="background:${c.bg}; font-size:10px; font-weight:700; color:var(--color-ink-brand, #1E3A8A);">${c.icon}</span>
          <span>${App.escapeHtml(c.label)}</span>
        </button>
      `;
    }).join('') + `
      <button type="button" class="story-chip" onclick="App.navigate('explore');" title="Jelajahi Semua Kategori">
        <span class="story-chip-thumb" style="background:#EFF6FF; color:var(--color-primary, #2563EB);">
          <svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="3" width="7" height="7"></rect><rect x="14" y="3" width="7" height="7"></rect><rect x="14" y="14" width="7" height="7"></rect><rect x="3" y="14" width="7" height="7"></rect></svg>
        </span>
        <span>Explore</span>
      </button>
    `;
  },

  renderCategoryCarousel() {
    const section = document.getElementById('category-carousel-section');
    const titleEl = document.getElementById('category-carousel-art-title');
    const track = document.getElementById('category-carousel-track');
    if (!section || !titleEl || !track) return;

    const currentCat = this.activeCategory || 'Semua';
    const defaultHomeCatalogTitle = (this.sitePages && this.sitePages.home && this.sitePages.home.catalog_title) || 'Semua Pilihan Kurasi';
    const catLabel = currentCat === 'Semua' ? defaultHomeCatalogTitle : currentCat;
    titleEl.innerHTML = `<span style="display:inline-flex; align-items:center; gap:10px; justify-content:center;"><img src="assets/images/favicon.svg" alt="" width="30" height="30" style="flex-shrink:0;"><span>${App.escapeHtml(catLabel)}</span></span>`;

    // Filter products for this carousel track
    let trackProducts = [...this.products];
    if (currentCat !== 'Semua') {
      trackProducts = trackProducts.filter(p => p.category === currentCat);
    }
    if (this.activeQuickFilter === 'rating_4') {
      trackProducts = trackProducts.filter(p => (p.avg_rating || 0) >= 4.0);
    } else if (this.activeQuickFilter === 'like_new') {
      trackProducts = trackProducts.filter(p => {
        const c = (p.condition_desc || '').toLowerCase();
        return c.includes('seperti baru') || c.includes('mulus') || c.includes('sangat baik');
      });
    } else if (this.activeQuickFilter === 'discount') {
      trackProducts = trackProducts.filter(p => (p.discount_percent || 0) >= 15 || p.original_price > p.price);
    } else if (this.activeQuickFilter === 'ready') {
      trackProducts = trackProducts.filter(p => (p.stock_quantity || 0) > 0);
    }

    const countEl = document.getElementById('catalog-product-count');
    if (countEl) {
      const activeParts = [];
      if (currentCat !== 'Semua') activeParts.push(`Kategori: ${currentCat}`);
      if (this.activeQuickFilter) activeParts.push(`Filter: ${this.activeQuickFilter}`);
      if (this.searchQuery) activeParts.push(`Kata kunci: "${this.searchQuery}"`);
      if (activeParts.length > 0) {
        countEl.innerHTML = `${trackProducts.length} barang ditemukan (${App.escapeHtml(activeParts.join(' • '))}) <button type="button" class="quick-filter-chip" style="margin-left:6px; padding:2px 9px; font-size:11px;" onclick="Catalog.resetAllFilters()">Reset Filter</button>`;
      } else {
        countEl.textContent = `${trackProducts.length} barang ditemukan`;
      }
    }

    if (trackProducts.length === 0) {
      track.innerHTML = `
        <div class="empty-state" style="width:100%; text-align:center; padding:32px 16px;">
          <h3 class="empty-state-title">Belum ada barang yang cocok</h3>
          <p class="empty-state-desc">Coba sesuaikan kata kunci pencarian atau ganti kategori.</p>
        </div>
      `;
      return;
    }

    const productCards = trackProducts.map((p, idx) => `
      <div class="category-carousel-item reveal-stagger" style="--stagger-i:${Math.min(idx, 10)};">
        ${this.renderProductCardHtml(p)}
      </div>
    `);

    track.innerHTML = productCards.join('');

    let dragStartScrollLeft = 0;
    this.bindSwipeGesture(track, {
      mouseOnly: true,
      ignoreSelector: 'button, a',
      onStart: () => {
        dragStartScrollLeft = track.scrollLeft || 0;
      },
      onMove: (dx) => {
        track.scrollLeft = dragStartScrollLeft - dx;
      }
    });
  },

  resetAllFilters() {
    this.activeCategory = 'Semua';
    this.activeQuickFilter = null;
    this.searchQuery = '';
    this.exploreVendorFilter = null;
    this.exploreCategoryFilter = null;
    this.displayLimit = 12;
    this.syncSearchInputs('');
    document.querySelectorAll('.quick-filter-chip').forEach(el => el.classList.remove('active'));
    this.loadCatalog({ preserveChrome: false });
  },

  renderCategories() {
    this.renderCategoryCarousel();
  },

  setCategory(cat, opts = {}) {
    this.activeCategory = cat;
    this.displayLimit = 12;
    this.loadCatalog({ preserveChrome: Boolean(opts.keepScroll) || true, skipCarouselSnap: Boolean(opts.skipCarouselSnap) });
  },

  setSort(sortValue) {
    this.activeSort = sortValue;
    this.displayLimit = 12;
    this.loadCatalog({ preserveChrome: true });
  },

  toggleQuickFilter(filterKey, btnEl) {
    if (this.activeQuickFilter === filterKey) {
      this.activeQuickFilter = null;
    } else {
      this.activeQuickFilter = filterKey;
    }

    document.querySelectorAll('.quick-filter-chip').forEach(el => {
      el.classList.toggle('active', el.dataset.filter === this.activeQuickFilter);
    });

    this.renderCategoryCarousel();
  },

  syncSearchInputs(query) {
    const cleanQuery = query || '';
    const ids = ['hero-search-input', 'nav-search-input', 'nav-search-input-mobile', 'floating-search-input'];
    ids.forEach(id => {
      const el = document.getElementById(id);
      if (el && document.activeElement !== el && el.value !== cleanQuery) {
        el.value = cleanQuery;
      }
    });

    const showClear = cleanQuery.trim().length > 0;
    ['nav-search-clear', 'floating-search-clear'].forEach(id => {
      const btn = document.getElementById(id);
      if (btn) btn.style.display = showClear ? 'inline-flex' : 'none';
    });
  },

  async runSearchNow(query, options = {}) {
    const trimmed = (query || '').trim();
    this.searchQuery = trimmed;
    if (trimmed) {
      this.exploreVendorFilter = null;
      this.exploreCategoryFilter = null;
    }

    const viewExplore = document.getElementById('view-explore');
    const isExploreVisible = viewExplore && viewExplore.style.display !== 'none';

    if (trimmed && !isExploreVisible && typeof App !== 'undefined' && typeof App.navigate === 'function') {
      const wasTypingTopNav = document.activeElement && document.activeElement.id === 'nav-search-input';
      App.navigate('explore');
      if (wasTypingTopNav && (typeof window === 'undefined' || window.innerWidth >= 900)) {
        const floatInp = document.getElementById('floating-search-input');
        if (floatInp) {
          floatInp.value = query;
          floatInp.focus();
          try { floatInp.setSelectionRange(floatInp.value.length, floatInp.value.length); } catch (e) {}
        }
      }
      return;
    }

    if (isExploreVisible) {
      await this.renderExploreView();
    } else if (options.refreshCatalog !== false) {
      await this.loadCatalog({ preserveChrome: true });
    }
  },

  quickSearch(term) {
    const clean = term || '';
    this.syncSearchInputs(clean);
    this.submitSearch(clean);
  },

  submitSearch(query) {
    const cleanQuery = query || '';
    this.syncSearchInputs(cleanQuery);
    if (this._searchTimer) clearTimeout(this._searchTimer);
    return this.runSearchNow(cleanQuery, { refreshCatalog: false });
  },

  clearSearch() {
    if (this._searchTimer) clearTimeout(this._searchTimer);
    this.exploreVendorFilter = null;
    this.exploreCategoryFilter = null;
    this.syncSearchInputs('');
    return this.runSearchNow('', { refreshCatalog: false });
  },

  // Sync input only while typing; actual search runs on submitSearch (button/Enter)
  search(query) {
    const cleanQuery = query || '';
    this.syncSearchInputs(cleanQuery);
  },

    getConditionBadge(conditionDesc) {
    const raw = (conditionDesc || 'Preloved').trim();
    const shortText = raw.split('(')[0].trim() || 'Preloved';
    const c = raw.toLowerCase();

    let tagClass = 'tag-fair';
    if (c.includes('seperti baru') || c.includes('mulus') || c.includes('sangat baik')) {
      tagClass = 'tag-excellent';
    } else if (c.includes('akurasi') || c.includes('vintage') || c.includes('klasik')) {
      tagClass = 'tag-vintage';
    } else if (c.includes('baik') || c.includes('normal') || c.includes('berfungsi')) {
      tagClass = 'tag-good';
    }

    return `<span class="product-condition-tag ${tagClass}">${App.escapeHtml(shortText)}</span>`;
  },

  renderProductCardHtml(p) {
    const price = App.formatRupiah(p.price);
    const hasDiscount = Boolean((p.discount_percent && p.discount_percent >= 5) || (p.original_price && p.original_price > p.price));
    const strikePrice = hasDiscount ? App.formatRupiah(p.original_price) : '';
    const discountPercent = hasDiscount ? (p.discount_percent || Math.round((1 - p.price / p.original_price) * 100)) : 0;
    const isAdminOnly = Boolean(App.currentUser && App.currentUser.role === 'admin');
    const isOutOfStock = (parseInt(p.stock_quantity, 10) || 0) <= 0;
    const isFav = this.favoriteIds.has(Number(p.id));
    const safeImg = App.sanitizeUrl(p.primary_image, { allowDataImage: true }) || 'assets/images/denim-jacket.svg';

    return `
      <article class="product-card" tabindex="0" role="button" onclick="Catalog.openDetail(${p.id})" onkeydown="if(event.target===this&&(event.key==='Enter'||event.key===' ')){event.preventDefault();Catalog.openDetail(${p.id});}">
        <div class="product-image-wrap">
          <img class="product-image" src="${App.escapeHtml(safeImg)}" alt="${App.escapeHtml(p.name)}" loading="lazy" decoding="async">
          ${hasDiscount ? `<span class="product-discount-pill">-${discountPercent}%</span>` : this.getConditionBadge(p.condition_desc)}
          ${isOutOfStock ? '<span class="product-discount-pill" style="top:auto; bottom:8px; left:8px; background:#0F172A; color:#FFFFFF; border-color:#334155;">Terjual</span>' : ''}
          ${!isAdminOnly ? `
            <button type="button" class="btn-favorite-card ${isFav ? 'active' : ''}" data-product-id="${p.id}" data-product-name="${App.escapeHtml(p.name)}" onclick="event.stopPropagation(); Catalog.toggleFavorite(${p.id}, this);" title="${isFav ? 'Hapus dari favorit' : 'Simpan ke favorit'}" aria-label="${isFav ? 'Hapus' : 'Simpan'} ${App.escapeHtml(p.name)} ${isFav ? 'dari' : 'ke'} favorit">
              <svg viewBox="0 0 24 24" width="16" height="16" fill="${isFav ? '#B91C1C' : 'none'}" stroke="${isFav ? '#B91C1C' : 'currentColor'}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"></path></svg>
            </button>
          ` : ''}
        </div>
        <div class="product-card-body">
          <div class="product-card-store">${App.escapeHtml(p.store_name)}</div>
          <h3 class="product-name" title="${App.escapeHtml(p.name)}">${App.escapeHtml(p.name)}</h3>
          <div class="product-price-section">
            <span class="product-price">${price}</span>
            ${hasDiscount ? `<span class="product-price-strike">${strikePrice}</span>` : ''}
          </div>
        </div>
      </article>
    `;
  },

  renderProducts() {
    const grid = document.getElementById('catalog-product-grid');
    const countEl = document.getElementById('catalog-product-count');
    const paginationContainer = document.getElementById('catalog-pagination-container');
    if (!grid) return;

    // Apply quick filter on top of current list
    let currentList = [...this.products];
    if (this.activeQuickFilter === 'rating_4') {
      currentList = currentList.filter(p => (p.avg_rating || 0) >= 4.0);
    } else if (this.activeQuickFilter === 'like_new') {
      currentList = currentList.filter(p => {
        const c = (p.condition_desc || '').toLowerCase();
        return c.includes('seperti baru') || c.includes('mulus') || c.includes('sangat baik');
      });
    } else if (this.activeQuickFilter === 'discount') {
      currentList = currentList.filter(p => (p.discount_percent || 0) >= 15);
    } else if (this.activeQuickFilter === 'ready') {
      currentList = currentList.filter(p => (p.stock_quantity || 0) > 0);
    }

    if (countEl) {
      countEl.textContent = `${currentList.length} barang ditemukan`;
    }

    if (currentList.length === 0) {
      grid.innerHTML = `
        <div class="empty-state" style="grid-column: 1 / -1;">
          <h3 class="empty-state-title">Belum ada barang yang cocok</h3>
          <p class="empty-state-desc">Coba sesuaikan kata kunci pencarian atau hilangkan filter cepat yang sedang aktif.</p>
        </div>
      `;
      if (paginationContainer) paginationContainer.innerHTML = '';
      return;
    }

    // Slice products according to displayLimit
    const visibleProducts = currentList.slice(0, this.displayLimit);
    grid.innerHTML = visibleProducts.map(p => this.renderProductCardHtml(p)).join('');

    // Render pagination / load more button
    if (paginationContainer) {
      if (currentList.length > visibleProducts.length) {
        const remaining = currentList.length - visibleProducts.length;
        paginationContainer.innerHTML = `
          <div class="catalog-pagination-info">Menampilkan <strong>${visibleProducts.length}</strong> dari <strong>${currentList.length}</strong> barang</div>
          <button type="button" class="btn btn-secondary btn-md" onclick="Catalog.loadMore()" style="min-width: 220px;">
            + Muat Lebih Banyak (${remaining} tersisa)
          </button>
        `;
      } else {
        paginationContainer.innerHTML = `
          <div class="catalog-pagination-info">Menampilkan seluruh <strong>${currentList.length}</strong> barang yang tersedia</div>
        `;
      }
    }
  },

  loadMore() {
    this.displayLimit += 12;
    this.renderProducts();
  },

  async openDetail(productId) {
    const reqSeq = (this._detailReqSeq = (this._detailReqSeq || 0) + 1);
    const modal = document.getElementById('modal-product-detail');
    const titleEl = document.getElementById('detail-title');
    const bodyEl = document.getElementById('detail-body');
    if (!modal || !titleEl || !bodyEl) return;

    const cached = [...(this.products || []), ...(this.featuredProducts || [])]
      .find(item => Number(item.id) === Number(productId)) || null;

    if (cached) {
      const cachedImg = App.sanitizeUrl(cached.primary_image, { allowDataImage: true }) || 'assets/images/denim-jacket.svg';
      titleEl.textContent = cached.name || 'Detail Produk';
      bodyEl.innerHTML = `
        <div class="detail-layout">
          <div>
            <div class="gallery-main">
              <img id="detail-main-img" src="${App.escapeHtml(cachedImg)}" alt="${App.escapeHtml(cached.name || '')}">
            </div>
          </div>
          <div>
            <div style="font-size:12px; color:var(--color-muted); text-transform:uppercase; font-weight:700;">${App.escapeHtml(cached.category || '')}</div>
            <h2 class="detail-product-title">${App.escapeHtml(cached.name || '')}</h2>
            <div id="detail-price-display" class="detail-price-display">${App.formatRupiah(cached.price || 0)}</div>
            <div class="detail-condition-box" style="margin-bottom:14px;">
              <strong>Kondisi Barang:</strong> ${App.escapeHtml(cached.condition_desc || 'Memuat detail...')}
            </div>
            <div style="display:flex; flex-direction:column; gap:10px; margin:16px 0;">
              <div class="skeleton-shimmer" style="height:14px; width:45%;"></div>
              <div class="skeleton-shimmer" style="height:14px; width:92%;"></div>
              <div class="skeleton-shimmer" style="height:14px; width:78%;"></div>
              <div class="skeleton-shimmer" style="height:44px; width:100%; border-radius:10px; margin-top:8px;"></div>
            </div>
          </div>
        </div>
      `;
    } else {
      titleEl.textContent = 'Memuat Produk...';
      bodyEl.innerHTML = `
        <div class="detail-layout">
          <div>
            <div class="gallery-main skeleton-shimmer"></div>
          </div>
          <div style="display:flex; flex-direction:column; gap:12px; padding-top:6px;">
            <div class="skeleton-shimmer" style="height:14px; width:35%;"></div>
            <div class="skeleton-shimmer" style="height:26px; width:85%;"></div>
            <div class="skeleton-shimmer" style="height:28px; width:50%;"></div>
            <div class="skeleton-shimmer" style="height:64px; width:100%; border-radius:10px;"></div>
            <div class="skeleton-shimmer" style="height:44px; width:100%; border-radius:10px;"></div>
          </div>
        </div>
      `;
    }

    if (!modal.classList.contains('active')) {
      App.showModal('modal-product-detail');
    }

    try {
      const res = await App.api(`api/products.php?action=detail&id=${productId}`);
      if (reqSeq !== this._detailReqSeq) return;
      if (!modal.classList.contains('active')) return;
      const p = res.product;
      App.currentProduct = p;

      const hasVars = p.has_variants && Array.isArray(p.variants) && p.variants.length > 0;
      if (hasVars) {
        // Default ke varian pertama yang memiliki stok > 0
        this.selectedVariant = p.variants.find(v => v.stock > 0) || null;
      } else {
        this.selectedVariant = null;
      }

      titleEl.textContent = p.name;

      const mainImg = (p.images && p.images[0]?.image_path) || 'assets/images/denim-jacket.svg';
      const thumbsHtml = p.images.map((img, idx) => {
        const safeImg = App.sanitizeUrl(img.image_path, { allowDataImage: true }) || 'assets/images/denim-jacket.svg';
        return `<img class="gallery-thumb ${idx === 0 ? 'active' : ''}" src="${App.escapeHtml(safeImg)}" data-img-src="${App.escapeHtml(safeImg)}" alt="Thumbnail" onclick="Catalog.switchDetailImage(this.dataset.imgSrc, this)">`;
      }).join('');

      let waChatBtn = '';
      if (p.whatsapp_number) {
        const cleanWa = App.normalizePhone(p.whatsapp_number);
        const waMsg = encodeURIComponent(`Halo ${p.store_name}, saya tertarik dengan barang preloved "${p.name}" di Prelovedia.`);
        if (cleanWa) {
          waChatBtn = `
            <a href="https://wa.me/${cleanWa}?text=${waMsg}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm detail-wa-btn" title="Chat Toko via WhatsApp" aria-label="Chat Toko via WhatsApp">
              <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"></path></svg>
              <span>Chat</span>
            </a>
          `;
        }
      }
      const vendorMatch = Array.isArray(this.vendors)
        ? this.vendors.find(v => Number(v.id) === Number(p.vendor_id))
        : null;
      const storeCity = p.store_city || (vendorMatch && vendorMatch.city) || 'Indonesia';
      const storeRatingText = (vendorMatch && Number(vendorMatch.review_count) > 0 && Number(vendorMatch.avg_rating) > 0)
        ? `${Number(vendorMatch.avg_rating).toFixed(1)} (${vendorMatch.review_count})`
        : 'Terverifikasi';

      // Review list
      const totalProdReviews = Number(p.review_count || (p.reviews ? p.reviews.length : 0) || 0);
      const prodAvgRating = Number(p.avg_rating || 0);
      let reviewsHtml = '<p style="font-size:13px; color:var(--color-muted);">Belum ada ulasan untuk barang ini.</p>';
      if (p.reviews && p.reviews.length > 0) {
        reviewsHtml = p.reviews.map(r => `
          <div style="padding: 10px 0; border-bottom: 1px solid var(--color-border); font-size:13px;">
            <div style="display:flex; justify-content:space-between; margin-bottom:4px;">
              <span style="font-weight:600;">${App.escapeHtml(r.buyer_name)}</span>
              <span style="color:var(--color-warning); display:inline-flex; align-items:center; gap:3px;">
                <svg viewBox="0 0 24 24" width="12" height="12" fill="currentColor" stroke="currentColor" stroke-width="1" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>
                <span>${r.rating}/5</span>
              </span>
            </div>
            <div style="color:var(--color-ink);">${App.escapeHtml(r.comment)}</div>
            ${r.vendor_reply ? `
              <div class="review-vendor-reply">
                <div class="review-vendor-reply-head">Balasan Penjual</div>
                <div>${App.escapeHtml(r.vendor_reply)}</div>
              </div>
            ` : ''}
            <div style="font-size:11px; color:var(--color-muted); margin-top:4px;">${App.formatDate(r.created_at)}</div>
          </div>
        `).join('');
      }

      const activePrice = this.getVariantPrice(p, this.selectedVariant);
      const activeStock = hasVars
        ? (this.selectedVariant ? this.selectedVariant.stock : 0)
        : (p.stock_quantity || 0);
      const isProductOutOfStock = activeStock <= 0;

      // Variants Selector Section
      let variantsHtml = '';
      if (hasVars) {
        const variantLabel = this.selectedVariant 
          ? App.escapeHtml(this.selectedVariant.name) 
          : '<span style="color:var(--color-danger, #B91C1C);">(Semua Varian Habis)</span>';

        variantsHtml = `
          <div class="detail-variants-wrap" style="margin: 16px 0; padding: 12px 14px; background: var(--color-surface); border: 1px solid var(--color-border); border-radius: 8px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:10px;">
              <span style="font-size:13px; font-weight:700; color:var(--color-ink);">
                ${App.escapeHtml(p.variant_name || 'Pilihan Varian')}: <span id="detail-selected-variant-label" style="color:${this.selectedVariant ? 'var(--color-primary, #2563EB)' : 'var(--color-danger, #B91C1C)'}; font-weight:700;">${variantLabel}</span>
              </span>
              <span style="font-size:11px; color:var(--color-muted);">${p.variants.length} opsi</span>
            </div>
            <div class="variant-chips-grid" style="display:flex; flex-wrap:wrap; gap:8px;">
              ${p.variants.map((v, vIdx) => {
                const isSelected = this.selectedVariant && (this.selectedVariant.name === v.name || this.selectedVariant.id == v.id);
                const isOutOfStock = v.stock <= 0;
                const vFinalPrice = v.price !== undefined ? parseFloat(v.price) : (p.price + (parseFloat(v.price_diff) || 0));
                const diffNum = vFinalPrice - p.price;
                const diffText = diffNum > 0 
                  ? `(+${App.formatRupiah(diffNum)})` 
                  : (diffNum < 0 ? `(${App.formatRupiah(diffNum)})` : '');

                return `
                  <button type="button" 
                    class="variant-chip-btn ${isSelected ? 'active' : ''} ${isOutOfStock ? 'disabled' : ''}" 
                    data-variant-idx="${vIdx}"
                    ${isOutOfStock ? 'disabled="disabled" aria-disabled="true" tabindex="-1" title="Stok varian habis (0 unit)"' : `onclick="Catalog.selectVariant(${vIdx})"`}>
                    <span class="variant-chip-name">${App.escapeHtml(v.name)}</span>
                    ${diffText ? `<span class="variant-chip-diff">${diffText}</span>` : ''}
                    ${isOutOfStock ? `<span class="variant-chip-badge-out">Habis</span>` : `<span class="variant-chip-badge-stock">${v.stock} unit</span>`}
                  </button>
                `;
              }).join('')}
            </div>
          </div>
        `;
      }

      bodyEl.innerHTML = `
        <div class="detail-layout">
          <div>
            <div class="gallery-main">
              <img id="detail-main-img" src="${App.escapeHtml(mainImg)}" alt="${App.escapeHtml(p.name)}">
            </div>
            <div class="gallery-thumbs">${thumbsHtml}</div>
          </div>
          <div>
            <div style="font-size:12px; color:var(--color-muted); text-transform:uppercase; font-weight:700;">${App.escapeHtml(p.category)}</div>
            <h2 class="detail-product-title">${App.escapeHtml(p.name)}</h2>
            <div id="detail-price-display" class="detail-price-display">
              ${App.formatRupiah(activePrice)}
            </div>
            <div style="display:flex; align-items:center; gap:8px; margin-bottom:14px; font-size:13px; flex-wrap:wrap;">
              ${(() => {
                const origP = parseFloat(p.original_price) || 0;
                const dynPct = (origP > activePrice && origP > 0) ? Math.round((1 - activePrice / origP) * 100) : 0;
                return `
                  <span id="detail-discount-wrap" style="display:${dynPct > 0 ? 'inline-flex' : 'none'}; align-items:center; gap:8px;">
                    <span id="detail-original-price" style="color:var(--color-muted); text-decoration:line-through;">${origP > 0 ? App.formatRupiah(origP) : ''}</span>
                    <span id="detail-discount-badge" style="background:var(--color-danger-bg, #FFE4E6); color:var(--color-danger, #BE123C); font-weight:700; font-size:11px; padding:2px 7px; border-radius:6px;">-${dynPct}%</span>
                  </span>
                `;
              })()}
              <span style="color:var(--color-muted, #4B5563);">Terjual ${parseInt(p.sold_count, 10) || 0}</span>
              ${(totalProdReviews > 0 && prodAvgRating > 0) ? `
                <span style="background:var(--color-warning-bg, #FEF3C7); color:var(--color-warning-ink, #92400E); font-weight:700; font-size:11px; padding:2px 8px; border-radius:6px; display:inline-flex; align-items:center; gap:4px;">
                  <svg viewBox="0 0 24 24" width="11" height="11" fill="currentColor" stroke="currentColor" stroke-width="1" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>
                  <span>${prodAvgRating.toFixed(1)} (${totalProdReviews} ulasan)</span>
                </span>
              ` : ''}
              <span style="background:var(--color-success-bg, #ECFDF5); color:var(--color-success, #047857); font-weight:700; font-size:11px; padding:2px 7px; border-radius:6px; display:inline-flex; align-items:center; gap:4px;">
                <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="1" y="3" width="15" height="13"></rect><polygon points="16 8 20 8 23 11 23 16 16 16 16 8"></polygon><circle cx="5.5" cy="18.5" r="2.5"></circle><circle cx="18.5" cy="18.5" r="2.5"></circle></svg>
                <span>Bebas Ongkir</span>
              </span>
            </div>
            
            <div class="detail-condition-box">
              <strong>Kondisi Barang:</strong> ${App.escapeHtml(p.condition_desc)}
            </div>

            ${variantsHtml}

            <div style="margin: 16px 0;">
              <h4 style="font-size:14px; margin-bottom:6px;">Deskripsi:</h4>
              <p style="font-size:14px; color:var(--color-ink, #1F2937); line-height:1.6; white-space:pre-line;">${App.escapeHtml(p.description)}</p>
            </div>

            ${(App.currentUser && App.currentUser.role === 'admin') ? `
              <div style="margin-bottom:20px; padding:12px 14px; border-radius:12px; background:var(--color-primary-soft, #EFF6FF); border:1px solid var(--color-primary-line, #BFDBFE); font-size:13px; color:var(--color-ink-brand, #1E3A8A); font-weight:600;">
                Mode Peninjauan Admin: Akun Admin Platform tidak dapat melakukan pemesanan atau menyimpan favorit.
              </div>
            ` : (App.currentUser && App.currentUser.role === 'vendor' && App.currentUser.vendor_id && Number(App.currentUser.vendor_id) === Number(p.vendor_id)) ? `
              <div style="margin-bottom:20px; padding:12px 14px; border-radius:12px; background:var(--color-warning-bg, #FEF3C7); border:1px solid var(--color-warning-line, #FDE68A); font-size:13px; color:var(--color-warning-ink, #92400E); font-weight:600; display:flex; justify-content:space-between; align-items:center; gap:10px; flex-wrap:wrap;">
                <span>Produk Toko Anda: Anda tidak dapat membeli barang dari toko Anda sendiri.</span>
                <a href="vendor.html" class="btn btn-secondary btn-sm">Kelola di CMS Penjual &rarr;</a>
              </div>
            ` : `
              <div style="display:flex; align-items:center; gap:12px; margin-bottom:18px; flex-wrap:wrap;">
                <span style="font-size:13px; font-weight:700; color:var(--color-ink);">Jumlah Pesanan:</span>
                <div style="display:inline-flex; align-items:center; border:1px solid var(--color-border); border-radius:6px; overflow:hidden; background:var(--color-surface);">
                  <button type="button" class="btn btn-sm" id="detail-qty-minus" style="border:none; border-radius:0; padding:6px 14px; background:var(--color-paper); font-weight:700; font-size:14px; cursor:pointer;" ${isProductOutOfStock ? 'disabled' : ''} onclick="Catalog.changeDetailQty(-1)">&minus;</button>
                  <input type="number" id="detail-qty-input" value="${isProductOutOfStock ? 0 : 1}" min="${isProductOutOfStock ? 0 : 1}" max="${activeStock}" style="width:50px; text-align:center; border:none; font-weight:700; background:transparent;" ${isProductOutOfStock ? 'disabled' : ''} onchange="Catalog.validateDetailQty(this, ${activeStock})">
                  <button type="button" class="btn btn-sm" id="detail-qty-plus" style="border:none; border-radius:0; padding:6px 14px; background:var(--color-paper); font-weight:700; font-size:14px; cursor:pointer;" ${isProductOutOfStock ? 'disabled' : ''} onclick="Catalog.changeDetailQty(1, ${activeStock})">&plus;</button>
                </div>
                <span style="font-size:12px; color:var(--color-muted);">Tersedia: <strong id="detail-stock-count" style="color:${isProductOutOfStock ? 'var(--color-danger, #BE123C)' : 'var(--color-success, #047857)'};">${activeStock} unit${isProductOutOfStock ? ' (Habis)' : ''}</strong></span>
              </div>

              <div class="detail-sticky-actions">
                <button id="detail-btn-cart" class="btn btn-secondary btn-lg" style="flex:1; min-width:140px; display:inline-flex; align-items:center; justify-content:center; gap:6px; ${isProductOutOfStock ? 'opacity:0.6; cursor:not-allowed;' : ''}" ${isProductOutOfStock ? 'disabled' : ''} onclick="Catalog.addToCartFromDetail()">
                  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="21" r="1"></circle><circle cx="20" cy="21" r="1"></circle><path d="M1 1h4l2.68 13.39a2 2 0 0 0 2 1.61h9.72a2 2 0 0 0 2-1.61L23 6H6"></path></svg>
                  <span>${isProductOutOfStock ? 'Stok Habis' : '+ Keranjang'}</span>
                </button>
                <button id="detail-btn-buy" class="btn btn-primary btn-lg" style="flex:1.6; min-width:155px; ${isProductOutOfStock ? 'opacity:0.6; cursor:not-allowed;' : ''}" ${isProductOutOfStock ? 'disabled' : ''} onclick="Catalog.buyNow()">
                  ${isProductOutOfStock ? 'Stok Habis' : 'Beli Sekarang &rarr;'}
                </button>
                <button type="button" id="detail-btn-favorite" class="btn btn-secondary btn-lg ${this.favoriteIds.has(Number(p.id)) ? 'active' : ''}" data-product-id="${p.id}" data-product-name="${App.escapeHtml(p.name)}" onclick="Catalog.toggleFavorite(${p.id}, this)" title="${this.favoriteIds.has(Number(p.id)) ? 'Hapus dari favorit' : 'Simpan ke favorit'}" aria-label="${this.favoriteIds.has(Number(p.id)) ? 'Hapus dari favorit' : 'Simpan ke favorit'}" style="display:inline-flex; align-items:center; justify-content:center; padding:10px 14px; flex-shrink:0;">
                  <svg viewBox="0 0 24 24" width="18" height="18" fill="${this.favoriteIds.has(Number(p.id)) ? '#B91C1C' : 'none'}" stroke="${this.favoriteIds.has(Number(p.id)) ? '#B91C1C' : 'currentColor'}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"></path></svg>
                </button>
              </div>
            `}

            <div class="detail-store-card">
              <button type="button" class="detail-store-trigger" onclick="Catalog.openStorePage(${Number(p.vendor_id)})" title="Lihat halaman toko ${App.escapeHtml(p.store_name)}">
                <div class="detail-store-name-row">
                  <span>${App.escapeHtml(p.store_name)}</span>
                  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="9 18 15 12 9 6"></polyline></svg>
                </div>
                <div class="detail-store-meta-row">
                  <span>${App.escapeHtml(storeCity)}</span>
                  <span aria-hidden="true">&bull;</span>
                  <span class="detail-store-rating">
                    <svg viewBox="0 0 24 24" width="13" height="13" fill="currentColor" stroke="currentColor" stroke-width="1" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>
                    <span>${App.escapeHtml(storeRatingText)}</span>
                  </span>
                </div>
              </button>
              ${waChatBtn ? `<div class="detail-store-actions">${waChatBtn}</div>` : ''}
            </div>

            <div style="margin-top:24px;">
              <h4 style="font-size:14px; margin-bottom:8px;">Ulasan Pembeli Terverifikasi (${totalProdReviews})</h4>
              <div>${reviewsHtml}</div>
            </div>
          </div>
        </div>
      `;

      if (!modal.classList.contains('active')) {
        App.showModal('modal-product-detail');
      }
    } catch (err) {
      if (reqSeq !== this._detailReqSeq) return;
      App.closeModal('modal-product-detail');
      App.toast('Gagal memuat detail produk: ' + err.message, 'error');
    }
  },

  getVariantPrice(product, variant) {
    if (!product) return 0;
    if (variant) {
      return variant.price !== undefined
        ? parseFloat(variant.price)
        : (parseFloat(product.price) + (parseFloat(variant.price_diff) || 0));
    }
    return parseFloat(product.price) || 0;
  },

  getActiveMaxStock() {
    const p = App.currentProduct;
    if (!p) return 99;
    const hasVars = p.has_variants && Array.isArray(p.variants) && p.variants.length > 0;
    if (hasVars) {
      return this.selectedVariant ? Math.max(0, parseInt(this.selectedVariant.stock, 10) || 0) : 0;
    }
    return Math.max(0, parseInt(p.stock_quantity, 10) || 0);
  },

  selectVariant(vIdx) {
    if (!App.currentProduct || !App.currentProduct.variants) return;
    const v = App.currentProduct.variants[vIdx];
    if (!v || v.stock <= 0) {
      App.toast('Varian ini sudah habis dan tidak dapat dipilih.', 'warning');
      return;
    }
    this.selectedVariant = v;

    // Update active visual button
    document.querySelectorAll('.variant-chip-btn').forEach(btn => {
      const idx = parseInt(btn.getAttribute('data-variant-idx'));
      btn.classList.toggle('active', idx === vIdx);
    });

    // Update text label
    const labelEl = document.getElementById('detail-selected-variant-label');
    if (labelEl) {
      labelEl.textContent = v.name;
      labelEl.style.color = 'var(--color-primary, #2563EB)';
    }

    // Update dynamic price & dynamic discount percentage
    const finalPrice = this.getVariantPrice(App.currentProduct, v);
    const priceEl = document.getElementById('detail-price-display');
    if (priceEl) priceEl.textContent = App.formatRupiah(finalPrice);
    const discWrap = document.getElementById('detail-discount-wrap');
    const origEl = document.getElementById('detail-original-price');
    const badgeEl = document.getElementById('detail-discount-badge');
    if (discWrap) {
      const origP = parseFloat(App.currentProduct.original_price) || 0;
      const dynPct = (origP > finalPrice && origP > 0) ? Math.round((1 - finalPrice / origP) * 100) : 0;
      discWrap.style.display = dynPct > 0 ? 'inline-flex' : 'none';
      if (origEl && dynPct > 0) origEl.textContent = App.formatRupiah(origP);
      if (badgeEl && dynPct > 0) badgeEl.textContent = `-${dynPct}%`;
    }

    // Update stock counter & max limits
    const stockEl = document.getElementById('detail-stock-count');
    if (stockEl) {
      stockEl.textContent = `${v.stock} unit`;
      stockEl.style.color = 'var(--color-primary, #2563EB)';
    }

    const qtyInput = document.getElementById('detail-qty-input');
    const minusBtn = document.getElementById('detail-qty-minus');
    const plusBtn = document.getElementById('detail-qty-plus');
    if (qtyInput) {
      qtyInput.disabled = false;
      qtyInput.min = 1;
      qtyInput.max = v.stock;
      if (parseInt(qtyInput.value) < 1 || parseInt(qtyInput.value) > v.stock) {
        qtyInput.value = 1;
      }
    }
    if (minusBtn) minusBtn.disabled = false;
    if (plusBtn) plusBtn.disabled = false;

    // Aktifkan tombol keranjang & beli
    const cartBtn = document.getElementById('detail-btn-cart');
    const buyBtn = document.getElementById('detail-btn-buy');
    if (cartBtn) {
      cartBtn.disabled = false;
      cartBtn.style.opacity = '1';
      cartBtn.style.cursor = 'pointer';
      const span = cartBtn.querySelector('span');
      if (span) span.textContent = '+ Keranjang';
    }
    if (buyBtn) {
      buyBtn.disabled = false;
      buyBtn.style.opacity = '1';
      buyBtn.style.cursor = 'pointer';
      buyBtn.innerHTML = 'Beli Sekarang &rarr;';
    }
  },

  changeDetailQty(delta) {
    const input = document.getElementById('detail-qty-input');
    if (!input) return;
    const maxStock = this.getActiveMaxStock();
    let val = (parseInt(input.value, 10) || 1) + delta;
    if (val < 1) val = 1;
    if (val > maxStock) {
      val = maxStock;
      App.toast(`Maksimal pesanan sesuai sisa stok (${maxStock} unit).`, 'warning');
    }
    input.value = val;
  },

  validateDetailQty(input) {
    const maxStock = this.getActiveMaxStock();
    let val = parseInt(input.value, 10) || 1;
    if (val < 1) val = 1;
    if (val > maxStock) {
      val = maxStock;
      App.toast(`Maksimal pesanan sesuai sisa stok (${maxStock} unit).`, 'warning');
    }
    input.value = val;
  },

  switchDetailImage(path, thumbEl) {
    const mainImg = document.getElementById('detail-main-img');
    if (mainImg && mainImg.getAttribute('src') !== path) {
      mainImg.classList.add('is-switching');
      setTimeout(() => {
        mainImg.src = path;
        const reveal = () => mainImg.classList.remove('is-switching');
        if (mainImg.complete) {
          setTimeout(reveal, 20);
        } else {
          mainImg.onload = reveal;
          mainImg.onerror = reveal;
        }
      }, 90);
    }
    document.querySelectorAll('.gallery-thumb').forEach(el => el.classList.remove('active'));
    if (thumbEl) thumbEl.classList.add('active');
  },

  quickAddToCart(productId) {
    if (!App.currentUser) {
      App.toast('Silakan masuk (login) terlebih dahulu untuk menambahkan barang ke keranjang.', 'warning');
      const curTarget = 'index.html' + (window.location.hash || '#catalog');
      window.location.href = 'login.html?returnTo=' + encodeURIComponent(curTarget);
      return;
    }
    if (App.currentUser.role === 'admin') {
      App.toast('Akun Admin Platform tidak dapat melakukan pemesanan.', 'warning');
      return;
    }
    const p = this.products.find(item => item.id === productId);
    if (!p) return;
    if (App.currentUser.role === 'vendor' && App.currentUser.vendor_id && Number(App.currentUser.vendor_id) === Number(p.vendor_id)) {
      App.toast('Anda tidak dapat membeli produk dari toko Anda sendiri.', 'warning');
      return;
    }
    if (p.stock_quantity <= 0) {
      App.toast('Maaf, stok produk ini sedang habis.', 'warning');
      return;
    }
    // Jika produk memiliki varian, buka detail produk agar pembeli memilih varian yang diinginkan
    if (p.has_variants && Array.isArray(p.variants) && p.variants.length > 0) {
      this.openDetail(productId);
      App.toast(`Produk ini memiliki pilihan ${p.variant_name || 'varian'}. Silakan pilih varian yang diinginkan.`, 'info');
      return;
    }
    App.addToCart(p, 1);
  },

  addToCartFromDetail() {
    if (!App.currentUser) {
      App.toast('Silakan masuk (login) terlebih dahulu untuk menambahkan barang ke keranjang.', 'warning');
      const curTarget = 'index.html' + (window.location.hash || '#catalog');
      window.location.href = 'login.html?returnTo=' + encodeURIComponent(curTarget);
      return;
    }
    if (App.currentUser.role === 'admin') {
      App.toast('Akun Admin Platform tidak dapat melakukan pemesanan.', 'warning');
      return;
    }
    const p = App.currentProduct;
    if (!p) return;
    if (App.currentUser.role === 'vendor' && App.currentUser.vendor_id && Number(App.currentUser.vendor_id) === Number(p.vendor_id)) {
      App.toast('Anda tidak dapat membeli produk dari toko Anda sendiri.', 'warning');
      return;
    }

    if (p.has_variants && Array.isArray(p.variants) && p.variants.length > 0) {
      if (!this.selectedVariant) {
        App.toast(`Silakan pilih salah satu ${p.variant_name || 'varian'} terlebih dahulu.`, 'warning');
        return;
      }
      if (this.selectedVariant.stock <= 0) {
        App.toast('Maaf, stok varian ini sedang habis.', 'warning');
        return;
      }
    } else {
      if (p.stock_quantity <= 0) {
        App.toast('Maaf, stok produk ini sedang habis.', 'warning');
        return;
      }
    }

    const qtyInput = document.getElementById('detail-qty-input');
    const qty = parseInt(qtyInput ? qtyInput.value : 1) || 1;

    const finalPrice = (this.selectedVariant && p.has_variants)
      ? this.getVariantPrice(p, this.selectedVariant)
      : p.price;
    const finalStock = (this.selectedVariant && p.has_variants)
      ? this.selectedVariant.stock
      : p.stock_quantity;

    const options = {
      selected_variant: this.selectedVariant ? this.selectedVariant.name : null,
      selected_variant_id: this.selectedVariant ? this.selectedVariant.id : null,
      variant_name: p.variant_name || 'Varian',
      price: finalPrice,
      stock: finalStock
    };

    App.addToCart(p, qty, options);
  },

  async buyNow() {
    if (!App.currentUser) {
      App.toast('Silakan masuk (login) terlebih dahulu untuk melanjutkan pembelian.', 'warning');
      window.location.href = 'login.html?returnTo=' + encodeURIComponent('index.html#checkout');
      return;
    }
    if (App.currentUser.role === 'admin') {
      App.toast('Akun Admin Platform tidak dapat melakukan pemesanan.', 'warning');
      return;
    }
    const p = App.currentProduct;
    if (!p) return;
    if (App.currentUser.role === 'vendor' && App.currentUser.vendor_id && Number(App.currentUser.vendor_id) === Number(p.vendor_id)) {
      App.toast('Anda tidak dapat membeli produk dari toko Anda sendiri.', 'warning');
      return;
    }

    if (p.has_variants && Array.isArray(p.variants) && p.variants.length > 0) {
      if (!this.selectedVariant) {
        App.toast(`Silakan pilih salah satu ${p.variant_name || 'varian'} terlebih dahulu.`, 'warning');
        return;
      }
      if (this.selectedVariant.stock <= 0) {
        App.toast('Maaf, stok varian ini sedang habis.', 'warning');
        return;
      }
    } else {
      if (p.stock_quantity <= 0) {
        App.toast('Maaf, stok produk ini sedang habis.', 'warning');
        return;
      }
    }

    const qtyInput = document.getElementById('detail-qty-input');
    const qty = parseInt(qtyInput ? qtyInput.value : 1) || 1;

    const finalPrice = (this.selectedVariant && p.has_variants)
      ? this.getVariantPrice(p, this.selectedVariant)
      : p.price;
    const finalStock = (this.selectedVariant && p.has_variants)
      ? this.selectedVariant.stock
      : p.stock_quantity;

    const options = {
      selected_variant: this.selectedVariant ? this.selectedVariant.name : null,
      selected_variant_id: this.selectedVariant ? this.selectedVariant.id : null,
      variant_name: p.variant_name || 'Varian',
      price: finalPrice,
      stock: finalStock,
      select_only_this: true
    };

    const added = await App.addToCart(p, qty, options);
    if (added) {
      App.closeModal('modal-product-detail');
      App.navigate('checkout');
    }
  },

  async toggleFavorite(productId, btnEl) {
    if (!App.currentUser) {
      App.toast('Silakan masuk terlebih dahulu untuk menyimpan barang ke favorit.', 'warning');
      window.location.href = 'login.html?returnTo=' + encodeURIComponent('index.html#favorites');
      return;
    }
    if (App.currentUser.role === 'admin') {
      App.toast('Akun Admin Platform tidak dapat menyimpan barang favorit.', 'warning');
      return;
    }

    try {
      const res = await App.api('api/favorites.php?action=toggle', 'POST', { product_id: productId });
      App.toast(res.message, 'success');
      const pidNum = Number(productId);
      if (res.is_favorite) this.favoriteIds.add(pidNum);
      else this.favoriteIds.delete(pidNum);

      const applyHeartStyle = (el) => {
        if (!el) return;
        const isNowFav = Boolean(res.is_favorite);
        el.classList.toggle('active', isNowFav);
        const pName = el.getAttribute('data-product-name') || '';
        const titleText = isNowFav ? 'Hapus dari favorit' : 'Simpan ke favorit';
        const ariaText = pName
          ? `${isNowFav ? 'Hapus' : 'Simpan'} ${pName} ${isNowFav ? 'dari' : 'ke'} favorit`
          : titleText;
        el.title = titleText;
        el.setAttribute('aria-label', ariaText);
        const svg = el.querySelector('svg');
        if (svg) {
          svg.setAttribute('fill', isNowFav ? '#B91C1C' : 'none');
          svg.setAttribute('stroke', isNowFav ? '#B91C1C' : 'currentColor');
        }
      };

      applyHeartStyle(btnEl);
      document.querySelectorAll(`.btn-favorite-card[data-product-id="${pidNum}"]`).forEach(applyHeartStyle);
      if (App.currentProduct && Number(App.currentProduct.id) === pidNum) {
        applyHeartStyle(document.getElementById('detail-btn-favorite'));
      }
      if (App.activeView === 'favorites') {
        await this.loadFavorites();
      }
    } catch (err) {
      App.toast(err.message, 'error');
    }
  },

  async loadFavorites() {
    const container = document.getElementById('favorites-grid');
    if (!container) return;

    if (!App.currentUser) {
      container.innerHTML = App.renderLoginPromptCard({
        title: 'Login Diperlukan untuk Favorit',
        returnHash: 'index.html#favorites'
      });
      return;
    }

    if (App.currentUser.role === 'admin') {
      container.innerHTML = `
        <div class="empty-state">
          <h3 class="empty-state-title">Fitur Favorit Khusus Pelanggan</h3>
          <p class="empty-state-desc">Akun Admin Platform dikhususkan untuk pengelolaan operasional sistem, bukan untuk daftar belanja.</p>
          <a href="admin.html" class="btn btn-primary" style="padding:10px 24px;">Buka CMS Admin &rarr;</a>
        </div>
      `;
      return;
    }

    if (!container.innerHTML || !container.innerHTML.trim()) {
      container.innerHTML = '<div style="grid-column:1 / -1; text-align:center; padding:48px;">Memuat favorit...</div>';
    }

    try {
      const res = await App.api('api/favorites.php?action=list');
      const favs = res.favorites || [];

      if (favs.length === 0) {
        container.innerHTML = `
          <div class="empty-state">
            <div class="empty-state-icon-badge" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"></path></svg>
            </div>
            <h3 class="empty-state-title">Daftar Favorit Masih Kosong</h3>
            <p class="empty-state-desc">Jelajahi katalog dan klik ikon hati untuk menyimpan barang preloved yang Anda minati.</p>
            <button class="btn btn-primary" style="padding:10px 24px;" onclick="App.navigate('catalog')">Jelajahi Katalog &rarr;</button>
          </div>
        `;
        return;
      }

      container.innerHTML = favs.map((p, idx) => {
        const price = App.formatRupiah(p.price);
        return `
          <article class="product-card reveal-stagger" style="--stagger-i:${Math.min(idx, 10)};" onclick="Catalog.openDetail(${p.id})">
            <div class="product-image-wrap">
              <img class="product-image" src="${App.escapeHtml(p.primary_image)}" alt="${App.escapeHtml(p.name)}" loading="lazy">
              ${this.getConditionBadge(p.condition_desc)}
              <button type="button" class="btn-favorite-card active" onclick="event.stopPropagation(); Catalog.toggleFavorite(${p.id}, this);" title="Hapus dari favorit" aria-label="Hapus ${App.escapeHtml(p.name)} dari favorit">
                <svg viewBox="0 0 24 24" width="16" height="16" fill="#B91C1C" stroke="#B91C1C" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"></path></svg>
              </button>
            </div>
            <div class="product-card-body">
              <h3 class="product-name" title="${App.escapeHtml(p.name)}">${App.escapeHtml(p.name)}</h3>
              <div class="product-price-section">
                <div class="product-price">${price}</div>
              </div>
              <div class="product-meta-location" title="${App.escapeHtml(p.store_name)}">
                <svg viewBox="0 0 24 24" width="11" height="11" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 10c0 7-9 13-9 13s-9-6-9-13a9 9 0 0 1 18 0z"></path><circle cx="12" cy="10" r="3"></circle></svg>
                <span class="store-name-text">${App.escapeHtml(p.store_name)}</span>
              </div>
              <div class="product-card-action-wrap">
                <button type="button" class="btn-cart-compact" onclick="event.stopPropagation(); Catalog.quickAddToCart(${p.id});" aria-label="Tambah ${App.escapeHtml(p.name)} ke keranjang">
                  <svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="9" cy="21" r="1"></circle><circle cx="20" cy="21" r="1"></circle><path d="M1 1h4l2.68 13.39a2 2 0 0 0 2 1.61h9.72a2 2 0 0 0 2-1.61L23 6H6"></path></svg>
                  <span>+ Keranjang</span>
                </button>
              </div>
            </div>
          </article>
        `;
      }).join('');

    } catch (err) {
      container.innerHTML = `<div style="color:var(--color-danger); text-align:center;">Gagal memuat favorit: ${App.escapeHtml(err.message)}</div>`;
    }
  },

  selectExploreStore(vendorId) {
    return this.openStorePage(vendorId);
  },

  clearExploreStoreFilter() {
    this.exploreVendorFilter = null;
    return window.App && App.withViewTransition
      ? App.withViewTransition(() => this.renderExploreView())
      : this.renderExploreView();
  },

  openExploreCategory(catName) {
    this.exploreCategoryFilter = catName || null;
    this.exploreVendorFilter = null;
    this.searchQuery = '';
    this.syncSearchInputs('');
    if (window.App && typeof App.navigate === 'function') {
      App.navigate('explore');
    } else {
      this.renderExploreView();
    }
  },

  selectExploreCategory(catName) {
    this.exploreCategoryFilter = catName || null;
    this.exploreVendorFilter = null;
    this.searchQuery = '';
    this.syncSearchInputs('');
    if (typeof window.scrollTo === 'function') {
      window.scrollTo({ top: 0, behavior: 'smooth' });
    }
    return window.App && App.withViewTransition
      ? App.withViewTransition(() => this.renderExploreView())
      : this.renderExploreView();
  },

  clearExploreCategoryFilter() {
    this.exploreCategoryFilter = null;
    return window.App && App.withViewTransition
      ? App.withViewTransition(() => this.renderExploreView())
      : this.renderExploreView();
  },

  renderExploreStoreCardHtml(v, db, allProds) {
    const storeProds = allProds.filter(p => parseInt(p.vendor_id, 10) === parseInt(v.id, 10));
    const coverImg = this.resolveProductImage(db, storeProds[0]);
    const reviewCount = Number(v.review_count || 0);
    const avgRating = Number(v.avg_rating || 0);
    const ratingLabel = (reviewCount > 0 && avgRating > 0) ? `${avgRating.toFixed(1)} ★` : 'Terverifikasi';
    const cityMap = { 1: 'Bandung', 2: 'Jakarta', 3: 'Surabaya' };
    const storeCity = v.city || cityMap[v.id] || 'Indonesia';

    return `
      <button type="button" class="explore-store-card" data-vendor-id="${v.id}" data-store-name="${App.escapeHtml(v.store_name)}" onclick="Catalog.openStorePage(Number(this.dataset.vendorId))">
        <div style="min-width:0; flex:1;">
          <span class="explore-store-meta">${storeProds.length} barang &bull; ${ratingLabel}</span>
          <div class="explore-store-title">${App.escapeHtml(v.store_name)}</div>
          <div class="explore-store-sub">${App.escapeHtml(storeCity)}</div>
        </div>
        <img class="explore-store-avatar" src="${App.escapeHtml(coverImg)}" alt="${App.escapeHtml(v.store_name)}" loading="lazy">
      </button>
    `;
  },

  scrollExploreStores(direction = 1) {
    const track = document.getElementById('explore-stores-track');
    if (!track) return;
    const card = track.querySelector('.explore-store-card');
    const step = card ? (card.getBoundingClientRect().width + 14) : 260;
    if (typeof track.scrollBy === 'function') {
      track.scrollBy({ left: direction * step, behavior: 'smooth' });
    } else {
      track.scrollLeft = (track.scrollLeft || 0) + direction * step;
    }
  },

  async renderExploreView() {
    const container = document.getElementById('explore-view-container');
    if (!container) return;

    if (window.App && typeof App.setFloatingOmniboxVisible === 'function') {
      App.setFloatingOmniboxVisible(true);
    } else {
      const btmOmnibox = document.getElementById('floating-bottom-omnibox-wrap');
      if (btmOmnibox) btmOmnibox.style.display = 'flex';
    }

    if (!container.innerHTML || !container.innerHTML.trim()) {
      container.innerHTML = '<div style="text-align:center; padding:48px;">Memuat eksplorasi kategori &amp; toko...</div>';
    }

    try {
      const [res, exploreBanRes, pagesCfg] = await Promise.all([
        App.api('api/products.php?action=list'),
        App.api('api/banners.php?action=list_explore').catch(() => null),
        this.loadSitePages(),
        this.loadCmsCategories()
      ]);
      this.applySitePages();
      this.renderHomeQuickCats();
      const expCfg = (pagesCfg && pagesCfg.explore) || this.getDefaultSitePages().explore;
      const allProds = res.products || [];
      const defaultExploreCards = [
        { slot: 1, badge: 'Pilihan Kurator', title: 'Gaya Kasual Vintage Pilihan', subtitle: 'Kurasi jaket denim & kemeja linen terawat.', image_url: 'assets/images/denim-jacket.svg', target_category: 'Pakaian' },
        { slot: 2, badge: 'Pilihan Kurator', title: 'Kamera & Audio Analog Klasik', subtitle: 'Kamera Canonet QL17 & Walkman klasik.', image_url: 'assets/images/canon-camera.svg', target_category: 'Elektronik & Gadget' },
        { slot: 3, badge: 'Sorotan Koleksi', title: 'Kulit Patina & Jam Mekanik', subtitle: 'Tas kulit asli & jam tangan Seiko otomatis.', image_url: 'assets/images/vintage-watch.svg', target_category: 'Tas & Aksesori' }
      ];
      const exploreCards = (exploreBanRes && exploreBanRes.success && Array.isArray(exploreBanRes.cards) && exploreBanRes.cards.length > 0)
        ? exploreBanRes.cards
        : defaultExploreCards;
      if (!this.products || this.products.length === 0) {
        this.products = allProds;
      }

      if (Array.isArray(res.vendors)) {
        this.vendors = res.vendors;
      }
      const db = null;
      const activeVendors = Array.isArray(res.vendors) ? res.vendors : [];

      const pByCat = {};
      allProds.forEach(p => {
        if (!pByCat[p.category]) pByCat[p.category] = [];
        pByCat[p.category].push(p);
      });

      const exploreCmsCats = this.getActiveCmsCategories().filter(c => c.show_explore !== false);
      const categoriesList = exploreCmsCats.map(c => c.name);
      const catPalette = [
        'linear-gradient(135deg, #1E3A8A 0%, #2563EB 100%)',
        'linear-gradient(135deg, #78350F 0%, #92400E 100%)',
        'linear-gradient(135deg, #0F172A 0%, #334155 100%)',
        'linear-gradient(135deg, #115E59 0%, #0F766E 100%)',
        'linear-gradient(135deg, #4C1D95 0%, #4338CA 100%)',
        'linear-gradient(135deg, #831843 0%, #BE185D 100%)'
      ];
      const catColors = {
        'Pakaian': catPalette[0],
        'Tas & Aksesori': catPalette[1],
        'Elektronik & Gadget': catPalette[2],
        'Sepatu': catPalette[3],
        'Hobi & Koleksi': catPalette[4]
      };

      // 1. Optional Explore Search / Store / Category Focused Band
      let searchBandHtml = '';
      const q = (this.searchQuery || '').trim();
      if (q) {
        const ql = q.toLowerCase();
        const matchedStores = activeVendors.filter(v =>
          ((v.store_name || '') + ' ' + (v.description || '')).toLowerCase().includes(ql)
        );
        const matchedProducts = allProds.filter(p => {
          const hay = [
            p.name || '',
            p.description || '',
            p.condition_desc || '',
            p.category || '',
            p.store_name || ''
          ].join(' ').toLowerCase();
          return hay.includes(ql);
        });

        searchBandHtml = `
          <div id="explore-search-results" class="explore-search-band">
            <div style="display:flex; flex-wrap:wrap; justify-content:space-between; align-items:center; gap:12px; margin-bottom:18px;">
              <div>
                <div style="font-size:12px; font-weight:700; text-transform:uppercase; color:var(--color-primary, #2563EB); letter-spacing:0.04em;">Hasil Pencarian di Jelajahi</div>
                <h2 style="font-family:var(--font-display); font-size:22px; color:var(--color-ink-brand, #1E3A8A); margin:4px 0 2px;">"${App.escapeHtml(q)}"</h2>
                <div style="font-size:13px; color:var(--color-muted, #4B5563);">${matchedProducts.length} produk &bull; ${matchedStores.length} toko ditemukan</div>
              </div>
              <button type="button" class="btn btn-secondary btn-sm" onclick="Catalog.clearSearch()">Hapus Pencarian &times;</button>
            </div>
            ${matchedStores.length > 0 ? `
              <div style="margin-bottom:20px;">
                <div style="font-size:13px; font-weight:700; color:var(--color-ink-brand, #1E3A8A); margin-bottom:10px;">Toko yang Cocok</div>
                <div class="explore-stores-carousel">
                  ${matchedStores.map(v => this.renderExploreStoreCardHtml(v, db, allProds)).join('')}
                </div>
              </div>
            ` : ''}
            ${matchedProducts.length > 0 ? `
              <div class="product-grid">
                ${matchedProducts.map(p => this.renderProductCardHtml(p)).join('')}
              </div>
            ` : (matchedStores.length === 0 ? `
              <div class="empty-state empty-state-mascot-card" style="margin:12px auto;">
                <div class="empty-state-mascot-wrap">
                  <img class="empty-state-mascot" src="assets/images/mascot-search-empty.jpg" alt="Pencarian tidak ditemukan">
                </div>
                <h3 class="empty-state-title" style="margin-bottom:18px;">Tidak ada hasil untuk "${App.escapeHtml(q)}"</h3>
                <button type="button" class="btn btn-primary" style="padding:10px 24px;" onclick="Catalog.clearSearch()">Tampilkan Semua Jelajahi</button>
              </div>
            ` : '')}
          </div>
        `;
      } else if (this.exploreVendorFilter) {
        const selectedStore = activeVendors.find(v => parseInt(v.id, 10) === this.exploreVendorFilter.id);
        const storeProds = allProds.filter(p => parseInt(p.vendor_id, 10) === this.exploreVendorFilter.id);
        searchBandHtml = `
          <div id="explore-store-showcase" class="explore-search-band">
            <div style="display:flex; flex-wrap:wrap; justify-content:space-between; align-items:center; gap:12px; margin-bottom:18px;">
              <div>
                <div style="font-size:12px; font-weight:700; text-transform:uppercase; color:var(--color-primary, #2563EB); letter-spacing:0.04em;">Etalase Toko</div>
                <h2 style="font-family:var(--font-display); font-size:24px; color:var(--color-ink-brand, #1E3A8A); margin:4px 0 2px;">${App.escapeHtml(this.exploreVendorFilter.name)}</h2>
                <div style="font-size:13px; color:var(--color-muted, #4B5563);">${storeProds.length} barang aktif${selectedStore && selectedStore.description ? ' &bull; ' + App.escapeHtml(selectedStore.description) : ''}</div>
              </div>
              <button type="button" class="btn btn-secondary btn-sm" onclick="Catalog.clearExploreStoreFilter()">Kembali ke Semua Jelajahi &times;</button>
            </div>
            ${storeProds.length > 0 ? `
              <div class="product-grid">
                ${storeProds.map(p => this.renderProductCardHtml(p)).join('')}
              </div>
            ` : `
              <div class="empty-state" style="margin:12px auto;">
                <h3 class="empty-state-title">Belum ada barang aktif di toko ini</h3>
                <button type="button" class="btn btn-primary btn-sm" onclick="Catalog.clearExploreStoreFilter()">Lihat Toko Lainnya</button>
              </div>
            `}
          </div>
        `;
      } else if (this.exploreCategoryFilter) {
        const catProds = pByCat[this.exploreCategoryFilter] || [];
        searchBandHtml = `
          <div id="explore-category-showcase" class="explore-search-band">
            <div style="display:flex; flex-wrap:wrap; justify-content:space-between; align-items:center; gap:12px; margin-bottom:18px;">
              <div>
                <div style="font-size:12px; font-weight:700; text-transform:uppercase; color:var(--color-primary, #2563EB); letter-spacing:0.04em;">Kategori Kurasi</div>
                <h2 style="font-family:var(--font-display); font-size:24px; color:var(--color-ink-brand, #1E3A8A); margin:4px 0 2px;">${App.escapeHtml(this.exploreCategoryFilter)}</h2>
                <div style="font-size:13px; color:var(--color-muted, #4B5563);">${catProds.length} barang preloved lolos kurasi</div>
              </div>
              <button type="button" class="btn btn-secondary btn-sm" onclick="Catalog.clearExploreCategoryFilter()">Kembali ke Semua Jelajahi &times;</button>
            </div>
            ${catProds.length > 0 ? `
              <div class="product-grid">
                ${catProds.map(p => this.renderProductCardHtml(p)).join('')}
              </div>
            ` : `
              <div class="empty-state" style="margin:12px auto;">
                <h3 class="empty-state-title">Belum ada barang di kategori ini</h3>
                <button type="button" class="btn btn-primary btn-sm" onclick="Catalog.clearExploreCategoryFilter()">Telusuri Kategori Lain</button>
              </div>
            `}
          </div>
        `;
      }

      const isFocusedMode = Boolean(searchBandHtml);
      const discoveryHtml = isFocusedMode ? '' : `
        ${expCfg.show_editorial !== false ? `
          <!-- Editorial Spotlight Banners (Managed via Admin CMS) -->
          <div class="explore-editorial-grid">
            ${exploreCards.map((card, idx) => {
              const safeImg = App.sanitizeUrl(card.image_url, { allowDataImage: true }) || (defaultExploreCards[idx]?.image_url || 'assets/images/banner-editorial.svg');
              const targetCat = card.target_category || 'Pakaian';
              let clickAttr = "Catalog.selectExploreCategory(this.dataset.cat);";
              if (targetCat === 'Semua') {
                clickAttr = "Catalog.clearExploreCategoryFilter();";
              } else if (targetCat.startsWith('store:') || targetCat === 'deals') {
                clickAttr = "Catalog.handleBannerAction(this.dataset.cat);";
              }
              return `
                <div class="explore-editorial-card" data-cat="${App.escapeHtml(targetCat)}" onclick="${clickAttr}">
                  <img class="explore-editorial-bg" src="${App.escapeHtml(safeImg)}" alt="${App.escapeHtml(card.title || 'Banner Kurasi')}" loading="lazy" decoding="async">
                  <div class="explore-editorial-overlay">
                    <div class="explore-editorial-bottom">
                      <div>
                        <h3 style="font-size:18px; font-weight:700; color:#FFFFFF; margin-bottom:4px;">${App.escapeHtml(card.title || 'Pilihan Kurasi')}</h3>
                        <div style="font-size:12px; color:rgba(255,255,255,0.85);">${App.escapeHtml(card.subtitle || '')}</div>
                      </div>
                      <div class="explore-arrow-circle">&rarr;</div>
                    </div>
                  </div>
                </div>
              `;
            }).join('')}
          </div>
        ` : ''}

        ${expCfg.show_categories !== false ? `
          <!-- Section: Browse Categories (5 Product Categories + Toko Pilihan Card) -->
          <div style="margin-bottom:36px;">
            <h2 class="section-headline">${App.escapeHtml(expCfg.categories_title || 'Telusuri Kategori')}</h2>
            <div class="browse-categories-grid">
              ${categoriesList.map((cat, idx) => {
                const catProds = pByCat[cat] || [];
                const p1 = catProds[0];
                const p2 = catProds[1];
                const bgGradient = catColors[cat] || catPalette[idx % catPalette.length];
                return `
                  <div class="browse-cat-card" style="background:${bgGradient};" data-cat="${App.escapeHtml(cat)}" onclick="Catalog.selectExploreCategory(this.dataset.cat);">
                    <div class="browse-cat-title">${App.escapeHtml(cat)}</div>
                    <div class="browse-cat-swatches">
                      <img class="browse-cat-swatch-img" src="${App.escapeHtml(App.sanitizeUrl(p1 && p1.primary_image) || 'assets/images/leather-bag.svg')}" alt="Item" loading="lazy" decoding="async">
                      <img class="browse-cat-swatch-img" src="${App.escapeHtml(App.sanitizeUrl(p2 && p2.primary_image) || App.sanitizeUrl(p1 && p1.primary_image) || 'assets/images/denim-jacket.svg')}" alt="Item" loading="lazy" decoding="async">
                    </div>
                  </div>
                `;
              }).join('')}
              <div class="browse-cat-card" style="background:linear-gradient(135deg, #1E293B 0%, #1E3A8A 100%);" onclick="document.getElementById('explore-stores-section')?.scrollIntoView({behavior:'smooth'});">
                <div class="browse-cat-title">${App.escapeHtml(expCfg.stores_title || 'Toko Pilihan')} (${activeVendors.length})</div>
                <div class="browse-cat-swatches">
                  <img class="browse-cat-swatch-img" src="${App.escapeHtml(App.sanitizeUrl(allProds[0] && allProds[0].primary_image) || 'assets/images/denim-jacket.svg')}" alt="Toko 1" loading="lazy" decoding="async">
                  <img class="browse-cat-swatch-img" src="${App.escapeHtml(App.sanitizeUrl(allProds[6] && allProds[6].primary_image) || App.sanitizeUrl(allProds[1] && allProds[1].primary_image) || 'assets/images/leather-bag.svg')}" alt="Toko 2" loading="lazy" decoding="async">
                </div>
              </div>
            </div>
          </div>
        ` : ''}

        ${expCfg.show_stores !== false ? `
          <!-- Section: Toko-Toko Terpercaya (Simple Swipe Carousel) -->
          <div id="explore-stores-section" class="explore-stores-section">
            <div style="display:flex; justify-content:space-between; align-items:center; gap:12px; margin-bottom:14px;">
              <h2 class="section-headline" style="margin:0;">${App.escapeHtml(expCfg.stores_title || 'Toko Pilihan')} &rsaquo;</h2>
            </div>
            <div id="explore-stores-track" class="explore-stores-carousel">
              ${activeVendors.map(v => this.renderExploreStoreCardHtml(v, db, allProds)).join('')}
            </div>
          </div>
        ` : ''}

        <!-- Section: Multi-Category Horizontal Product Carousels -->
        ${categoriesList.map(cat => {
          const catProds = pByCat[cat] || [];
          if (catProds.length === 0) return '';
          return `
            <div class="category-carousel-section">
              <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:14px;">
                <h3 class="section-headline" style="margin:0; cursor:pointer;" data-cat="${App.escapeHtml(cat)}" onclick="Catalog.selectExploreCategory(this.dataset.cat);">
                  Terpopuler di ${App.escapeHtml(cat)} &rsaquo;
                </h3>
                <button type="button" class="btn btn-secondary btn-sm" data-cat="${App.escapeHtml(cat)}" onclick="Catalog.selectExploreCategory(this.dataset.cat);">
                  Lihat Semua &rarr;
                </button>
              </div>
              <div class="category-carousel-track">
                ${catProds.slice(0, 12).map(p => `
                  <div class="category-carousel-item">
                    ${this.renderProductCardHtml(p)}
                  </div>
                `).join('')}
              </div>
            </div>
          `;
        }).join('')}
      `;

      container.innerHTML = `
        <div style="margin-bottom:18px;">
          <h1 style="font-family:var(--font-display); font-size:clamp(24px, 5vw, 38px); font-weight:800; color:var(--color-ink-brand, #1E3A8A); letter-spacing:-0.04em;">${App.escapeHtml(expCfg.page_title || 'Jelajahi')}</h1>
        </div>

        ${searchBandHtml}
        ${discoveryHtml}
      `;

      const storesTrack = document.getElementById('explore-stores-track');
      if (storesTrack) {
        let dragStartX = 0;
        this.bindSwipeGesture(storesTrack, {
          mouseOnly: true,
          onStart: () => {
            dragStartX = storesTrack.scrollLeft || 0;
          },
          onMove: (dx) => {
            storesTrack.scrollLeft = dragStartX - dx;
          }
        });
      }

    } catch (e) {
      container.innerHTML = `<div style="color:var(--color-danger); text-align:center;">Gagal memuat halaman explore: ${App.escapeHtml(e.message)}</div>`;
    }
  },

  async renderDealsView() {
    const container = document.getElementById('deals-view-container');
    if (!container) return;

    if (window.App && typeof App.setFloatingOmniboxVisible === 'function') {
      App.setFloatingOmniboxVisible(true);
    } else {
      const btmOmnibox = document.getElementById('floating-bottom-omnibox-wrap');
      if (btmOmnibox) btmOmnibox.style.display = 'flex';
    }

    if (!container.innerHTML || !container.innerHTML.trim()) {
      container.innerHTML = '<div style="text-align:center; padding:48px;">Memuat penawaran diskon...</div>';
    }

    try {
      const [listRes, pagesCfg] = await Promise.all([
        (!this.products || this.products.length === 0) ? App.api('api/products.php?action=list') : Promise.resolve(null),
        this.loadSitePages()
      ]);
      if (listRes) {
        this.products = listRes.products || [];
      }
      this.applySitePages();
      const dealsCfg = (pagesCfg && pagesCfg.deals) || this.getDefaultSitePages().deals;

      // Fetch deals banner
      let currentBan = {
        title: 'Diskon Pilihan s/d 25%',
        subtitle: 'Harga spesial stok terbatas.',
        image_url: 'assets/images/vintage-watch.svg',
        cta_text: 'Lihat Promo',
        target_action: 'deals'
      };

      try {
        const banRes = await App.api('api/banners.php?action=list&placement=deals');
        if (banRes && banRes.banners && banRes.banners.length > 0) {
          const found = banRes.banners.find(b => b.placement === 'deals') || banRes.banners[0];
          if (found) currentBan = found;
        }
      } catch (e) {}

      const discounted = this.products
        .filter(p => (p.discount_percent || 0) > 0 || (p.original_price && p.original_price > p.price))
        .sort((a, b) => ((b.original_price || b.price) - b.price) - ((a.original_price || a.price) - a.price));

      const maxSaving = discounted.reduce((acc, p) => Math.max(acc, (p.original_price || p.price) - p.price), 0);
      const maxDiscountPct = discounted.reduce((acc, p) => {
        const pct = Number(p.discount_percent) || ((p.original_price && p.original_price > p.price) ? Math.round((1 - p.price / p.original_price) * 100) : 0);
        return Math.max(acc, pct);
      }, 0);
      const dealsBannerTitle = (currentBan.title && maxDiscountPct > 0)
        ? String(currentBan.title).replace(/s\/d\s*\d+%/i, `s/d ${maxDiscountPct}%`)
        : currentBan.title;

      container.innerHTML = `
        <!-- Deals Curved Hero Feature Banner (Configured via CMS Admin) -->
        <div class="curated-feature-banner deals-hero-banner">
          <img class="curated-banner-bg" src="${App.escapeHtml(currentBan.image_url)}" alt="${App.escapeHtml(dealsBannerTitle)}" loading="lazy">
          <div class="curated-banner-overlay deals-banner-overlay">
            <h1 class="curated-banner-title deals-banner-title">${App.escapeHtml(dealsBannerTitle)}</h1>
            ${currentBan.subtitle ? `<p class="curated-banner-desc" style="margin-bottom:0;">${App.escapeHtml(currentBan.subtitle)}</p>` : ''}
          </div>
        </div>

        <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:20px; flex-wrap:wrap; gap:12px;">
          <div>
            <h2 class="section-headline" style="margin:0; font-size:22px;">${App.escapeHtml(dealsCfg.section_title || 'Promo Kurasi Eksklusif')}</h2>
            <span style="font-size:13px; color:var(--color-muted, #4B5563);">${discounted.length} barang pilihan sedang turun harga${maxSaving > 0 ? ` &bull; Hemat hingga ${App.formatRupiah(maxSaving)}` : ''}</span>
          </div>
          <span style="background:var(--color-danger-bg, #FFE4E6); color:var(--color-danger, #BE123C); font-size:12px; font-weight:700; padding:6px 14px; border-radius:999px;">${App.escapeHtml(dealsCfg.stock_badge || 'Stok Terbatas (1-3 Unit)')}</span>
        </div>

        ${discounted.length > 0 ? `
          <div class="product-grid">
            ${discounted.map(p => this.renderProductCardHtml(p)).join('')}
          </div>
        ` : `
          <div class="empty-state" style="margin:24px auto;">
            <h3 class="empty-state-title">Belum Ada Promo Aktif Saat Ini</h3>
            <p class="empty-state-desc">Penjual sedang menyiapkan koleksi turun harga terbaru. Cek seluruh katalog kurasi untuk menemukan barang unik.</p>
            <button type="button" class="btn btn-primary" onclick="App.navigate('catalog')">Jelajahi Semua Produk &rarr;</button>
          </div>
        `}
      `;
    } catch (e) {
      container.innerHTML = `<div style="color:var(--color-danger); text-align:center;">Gagal memuat halaman deals: ${App.escapeHtml(e.message)}</div>`;
    }
  },

  async openStorePage(vendorId, options = {}) {
    const id = parseInt(vendorId, 10);
    if (!id || id <= 0) {
      if (window.App) App.navigate('explore');
      return;
    }

    if (!options.fromNavigate) {
      if (window.App && App.activeView && App.activeView !== 'store') {
        this.storePrevView = App.activeView;
      }
      if (window.App && typeof App.closeModal === 'function') {
        App.closeModal('modal-product-detail');
      }
      this.storeCategoryFilter = 'Semua';
      this.storeSearchQuery = '';
      this.storeSortBy = 'newest';
      App.navigate('store', { vendorId: id });
      return;
    }

    const container = document.getElementById('store-view-container');
    this.activeStoreId = id;
    this.activeStoreReviews = [];

    if (!Array.isArray(this.products) || this.products.length === 0 || !Array.isArray(this.vendors) || this.vendors.length === 0) {
      if (container) {
        container.innerHTML = `
          <div style="padding:48px 0; text-align:center; color:var(--color-muted);">Memuat halaman toko...</div>
        `;
      }
      try {
        const listRes = await App.api('api/products.php?action=list');
        if (listRes && Array.isArray(listRes.products)) this.products = listRes.products;
        if (listRes && Array.isArray(listRes.vendors)) this.vendors = listRes.vendors;
        if (listRes && Array.isArray(listRes.favorite_ids)) {
          this.favoriteIds = new Set(listRes.favorite_ids.map(x => Number(x)).filter(Boolean));
        }
      } catch (e) {
        // Lanjutkan dengan data profil RPC toko jika list gagal
      }
    }

    const seededVendor = Array.isArray(this.vendors)
      ? this.vendors.find(v => Number(v.id) === id)
      : null;
    this.activeStoreProfile = seededVendor ? { ...seededVendor } : null;
    this.renderStoreView();

    try {
      const storeRes = await App.api(`api/products.php?action=store&vendor_id=${id}`);
      if (this.activeStoreId !== id) return;
      if (storeRes && storeRes.success && storeRes.vendor) {
        this.activeStoreProfile = storeRes.vendor;
        this.activeStoreReviews = Array.isArray(storeRes.reviews) ? storeRes.reviews : [];
        this.renderStoreView();
      } else if (!this.activeStoreProfile && container) {
        container.innerHTML = `
          <div class="store-page-topbar">
            <button type="button" class="store-page-back-btn" onclick="Catalog.goBackFromStore()">&larr; Kembali</button>
          </div>
          <div class="empty-state" style="margin:24px auto;">
            <h3 class="empty-state-title">Toko tidak ditemukan</h3>
            <p class="empty-state-desc">${App.escapeHtml((storeRes && storeRes.error) || 'Toko sudah tidak aktif atau tidak tersedia.')}</p>
            <button type="button" class="btn btn-primary btn-sm" onclick="App.navigate('explore')">Jelajahi Toko Lain</button>
          </div>
        `;
      }
    } catch (err) {
      if (!this.activeStoreProfile && container) {
        container.innerHTML = `
          <div class="store-page-topbar">
            <button type="button" class="store-page-back-btn" onclick="Catalog.goBackFromStore()">&larr; Kembali</button>
          </div>
          <div style="color:var(--color-danger); text-align:center; padding:32px;">Gagal memuat halaman toko: ${App.escapeHtml(err.message)}</div>
        `;
      }
    }
  },

  setStoreCategory(cat) {
    this.storeCategoryFilter = cat || 'Semua';
    this.renderStoreView();
  },

  setStoreSearch(val) {
    this.storeSearchQuery = val || '';
    const wrap = document.getElementById('store-products-wrap');
    if (wrap && this.activeStoreProfile) {
      wrap.innerHTML = this.buildStoreProductsHtml(Number(this.activeStoreProfile.id));
      return;
    }
    this.renderStoreView();
  },

  buildStoreProductsHtml(vendorId) {
    const allStoreProds = (this.products || []).filter(p => Number(p.vendor_id) === vendorId && p.is_active !== false);
    let filteredProds = [...allStoreProds];
    if (this.storeCategoryFilter && this.storeCategoryFilter !== 'Semua') {
      filteredProds = filteredProds.filter(p => p.category === this.storeCategoryFilter);
    }
    const q = (this.storeSearchQuery || '').trim().toLowerCase();
    if (q) {
      filteredProds = filteredProds.filter(p =>
        [p.name || '', p.description || '', p.condition_desc || '', p.category || '']
          .join(' ')
          .toLowerCase()
          .includes(q)
      );
    }
    if (this.storeSortBy === 'price_asc') {
      filteredProds.sort((a, b) => Number(a.price || 0) - Number(b.price || 0));
    } else if (this.storeSortBy === 'price_desc') {
      filteredProds.sort((a, b) => Number(b.price || 0) - Number(a.price || 0));
    } else {
      filteredProds.sort((a, b) => Number(b.id || 0) - Number(a.id || 0));
    }

    if (filteredProds.length > 0) {
      return `
        <div class="product-grid">
          ${filteredProds.map(p => this.renderProductCardHtml(p)).join('')}
        </div>
      `;
    }

    return `
      <div class="empty-state" style="margin:24px auto;">
        <h3 class="empty-state-title">Belum ada barang yang cocok</h3>
        <p class="empty-state-desc">Coba ubah kata kunci pencarian atau pilih kategori lain di toko ini.</p>
        ${(this.storeCategoryFilter !== 'Semua' || q) ? `
          <button type="button" class="btn btn-secondary btn-sm" onclick="Catalog.storeCategoryFilter='Semua'; Catalog.storeSearchQuery=''; Catalog.renderStoreView();">Reset Filter</button>
        ` : ''}
      </div>
    `;
  },

  setStoreSort(val) {
    this.storeSortBy = val || 'newest';
    this.renderStoreView();
  },

  copyStoreLink(vendorId) {
    const shareUrl = `${window.location.origin}${window.location.pathname}#store/${Number(vendorId)}`;
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      navigator.clipboard.writeText(shareUrl)
        .then(() => App.toast('Link toko berhasil disalin.', 'success'))
        .catch(() => App.toast('Salin link dari address bar browser.', 'info'));
    } else {
      App.toast(`Link toko: ${shareUrl}`, 'info');
    }
  },

  goBackFromStore() {
    if (window.history && window.history.length > 1) {
      window.history.back();
      return;
    }
    App.navigate(this.storePrevView || 'catalog');
  },

  renderStoreView() {
    const container = document.getElementById('store-view-container');
    if (!container) return;

    const v = this.activeStoreProfile;
    if (!v) {
      container.innerHTML = `
        <div class="store-page-topbar">
          <button type="button" class="store-page-back-btn" onclick="Catalog.goBackFromStore()">&larr; Kembali</button>
        </div>
        <div style="padding:48px 0; text-align:center; color:var(--color-muted);">Memuat profil toko...</div>
      `;
      return;
    }

    const vendorId = Number(v.id);
    const allStoreProds = (this.products || []).filter(p => Number(p.vendor_id) === vendorId && p.is_active !== false);
    const categoriesSet = new Set(allStoreProds.map(p => p.category).filter(Boolean));
    const storeCategories = ['Semua', ...Array.from(categoriesSet)];
    if (!storeCategories.includes(this.storeCategoryFilter)) {
      this.storeCategoryFilter = 'Semua';
    }
    const productsHtml = this.buildStoreProductsHtml(vendorId);

    const firstProdImg = allStoreProds[0] ? this.resolveProductImage(null, allStoreProds[0]) : 'assets/images/denim-jacket.svg';
    const rawCover = (v.cover_image_url && String(v.cover_image_url).trim()) || firstProdImg;
    const avatarUrl = App.sanitizeUrl(rawCover, { allowDataImage: true }) || 'assets/images/denim-jacket.svg';

    const reviewCount = Number(v.review_count || 0);
    const avgRating = Number(v.avg_rating || 0);
    const ratingSummary = (reviewCount > 0 && avgRating > 0)
      ? `${avgRating.toFixed(1)} (${reviewCount} ulasan)`
      : 'Belum ada ulasan';
    const activeCount = Number(v.product_count !== undefined ? v.product_count : allStoreProds.length);
    const soldCount = Number(v.sold_count || 0);
    const storeCity = v.city || 'Indonesia';
    const storeSpecialty = v.specialty || 'Toko Kurasi';
    const storeDesc = (v.description && String(v.description).trim())
      ? v.description
      : 'Toko UMKM preloved terkurasi dengan kondisi jujur dan perlindungan Escrow Prelovedia.';

    let waBtnHtml = '';
    if (v.whatsapp_number) {
      const cleanWa = App.normalizePhone(v.whatsapp_number);
      if (cleanWa) {
        const waMsg = encodeURIComponent(`Halo ${v.store_name}, saya mengunjungi halaman toko Anda di Prelovedia.`);
        waBtnHtml = `
          <a href="https://wa.me/${cleanWa}?text=${waMsg}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm detail-wa-btn" title="Chat Toko via WhatsApp" aria-label="Chat Toko via WhatsApp">
            <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"></path></svg>
            <span>Chat</span>
          </a>
        `;
      }
    }

    const reviews = Array.isArray(this.activeStoreReviews) ? this.activeStoreReviews : [];

    container.innerHTML = `
      <div class="store-page-topbar">
        <button type="button" class="store-page-back-btn" onclick="Catalog.goBackFromStore()">
          <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="19" y1="12" x2="5" y2="12"></line><polyline points="12 19 5 12 12 5"></polyline></svg>
          <span>Kembali</span>
        </button>
      </div>

      <section class="store-page-hero" aria-label="Profil Toko ${App.escapeHtml(v.store_name)}">
        <div class="store-page-hero-top">
          <img class="store-page-avatar" src="${App.escapeHtml(avatarUrl)}" alt="${App.escapeHtml(v.store_name)}">
          <div class="store-page-head-info">
            <div class="store-page-title-row">
              <h1 class="store-page-name">${App.escapeHtml(v.store_name)}</h1>
              <span class="store-page-verified">
                <svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="20 6 9 17 4 12"></polyline></svg>
                <span>Terverifikasi</span>
              </span>
            </div>
            <div class="store-page-submeta">
              <span>${App.escapeHtml(storeCity)}</span>
              <span aria-hidden="true">&bull;</span>
              <span>${App.escapeHtml(storeSpecialty)}</span>
            </div>
            <p class="store-page-desc">${App.escapeHtml(storeDesc)}</p>
          </div>
          <div class="store-page-actions">
            ${waBtnHtml}
            <button type="button" class="btn btn-secondary btn-sm store-share-btn" onclick="Catalog.copyStoreLink(${vendorId})">
              <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"></path><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"></path></svg>
              <span>Salin Link</span>
            </button>
          </div>
        </div>

        <div class="store-page-stats">
          <div class="store-stat-chip">
            <span class="store-stat-label">Rating Toko</span>
            <span class="store-stat-value">
              <svg viewBox="0 0 24 24" width="14" height="14" fill="var(--color-warning, #D97706)" stroke="var(--color-warning, #D97706)" stroke-width="1" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>
              <span>${App.escapeHtml(ratingSummary)}</span>
            </span>
          </div>
          <div class="store-stat-chip">
            <span class="store-stat-label">Produk Aktif</span>
            <span class="store-stat-value">${activeCount} barang</span>
          </div>
          <div class="store-stat-chip">
            <span class="store-stat-label">Terjual</span>
            <span class="store-stat-value">${soldCount} terjual</span>
          </div>
        </div>
      </section>

      <div class="store-page-controls">
        <div class="store-page-cat-pills" role="tablist" aria-label="Kategori toko">
          ${storeCategories.map(cat => `
            <button type="button" class="store-cat-pill ${this.storeCategoryFilter === cat ? 'active' : ''}" data-cat="${App.escapeHtml(cat)}" onclick="Catalog.setStoreCategory(this.dataset.cat)">
              ${App.escapeHtml(cat)}
            </button>
          `).join('')}
        </div>
        <div class="store-page-filter-inputs">
          <input type="search" id="store-search-input" name="store_search" class="store-search-input" value="${App.escapeHtml(this.storeSearchQuery || '')}" placeholder="Cari barang di toko ini..." oninput="Catalog.setStoreSearch(this.value)" aria-label="Cari barang di toko ini">
          <select id="store-sort-select" name="store_sort" class="store-sort-select" onchange="Catalog.setStoreSort(this.value)" aria-label="Urutkan barang toko">
            <option value="newest" ${this.storeSortBy === 'newest' ? 'selected' : ''}>Terbaru</option>
            <option value="price_asc" ${this.storeSortBy === 'price_asc' ? 'selected' : ''}>Harga Terendah</option>
            <option value="price_desc" ${this.storeSortBy === 'price_desc' ? 'selected' : ''}>Harga Tertinggi</option>
          </select>
        </div>
      </div>

      <div id="store-products-wrap">
        ${productsHtml}
      </div>

      <section class="store-page-reviews">
        <h2 class="section-headline" style="font-size:20px; margin-bottom:14px;">Ulasan Pembeli Toko (${Number(v.review_count || reviews.length)})</h2>
        ${reviews.length > 0 ? `
          <div class="store-reviews-grid">
            ${reviews.map(r => `
              <article class="store-review-card">
                <div class="store-review-head">
                  <strong style="font-size:13px;">${App.escapeHtml(r.buyer_name || 'Pembeli Terverifikasi')}</strong>
                  <span class="store-review-stars">
                    <svg viewBox="0 0 24 24" width="13" height="13" fill="currentColor" stroke="currentColor" stroke-width="1" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>
                    <span>${Number(r.rating || 5)}/5</span>
                  </span>
                </div>
                <button type="button" class="store-review-product-link" onclick="Catalog.openDetail(${Number(r.product_id)})">${App.escapeHtml(r.product_name || 'Produk Preloved')}</button>
                <p class="store-review-comment">${App.escapeHtml(r.comment || '')}</p>
                ${r.vendor_reply ? `
                  <div class="review-vendor-reply">
                    <div class="review-vendor-reply-head">Balasan Penjual</div>
                    <div>${App.escapeHtml(r.vendor_reply)}</div>
                  </div>
                ` : ''}
                <div class="store-review-date">${App.formatDate(r.created_at)}</div>
              </article>
            `).join('')}
          </div>
        ` : `
          <p style="font-size:13px; color:var(--color-muted);">Belum ada ulasan pembeli untuk toko ini.</p>
        `}
      </section>
    `;
  }
};

window.Catalog = Catalog;
