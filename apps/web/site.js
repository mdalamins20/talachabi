(function () {
  const html = document.documentElement;
  const savedTheme = localStorage.getItem('talachabi_web_theme') || 'dark';
  const savedLang = localStorage.getItem('talachabi_web_lang') || 'en';

  const REPO = 'mdalamins20/talachabi';
  const BRANCH = 'main';
  let latestManifest = null;

  html.setAttribute('data-theme', savedTheme);
  html.setAttribute('data-lang', savedLang);
  html.setAttribute('lang', savedLang);

  function getLang() {
    return html.getAttribute('data-lang') || 'en';
  }

  function detectVisitorPlatform() {
    const ua = (navigator.userAgent || '').toLowerCase();
    if (ua.includes('android')) return 'android';
    if (ua.includes('iphone') || ua.includes('ipad') || ua.includes('ipod')) return 'ios';
    if (ua.includes('windows')) return 'windows';
    if (ua.includes('mac os') || ua.includes('macintosh')) return 'macos';
    if (ua.includes('linux')) return 'linux';
    return 'android';
  }

  function syncButtons() {
    const langBtn = document.getElementById('lang-toggle');
    const themeBtn = document.getElementById('theme-toggle');
    const currentLang = getLang();
    const currentTheme = html.getAttribute('data-theme') || 'dark';

    if (langBtn) {
      langBtn.textContent = currentLang === 'en' ? 'বাংলা' : 'EN';
      langBtn.setAttribute(
        'aria-label',
        currentLang === 'en' ? 'Switch language to Bengali' : 'Switch language to English',
      );
    }
    if (themeBtn) {
      themeBtn.textContent = currentTheme === 'dark' ? '☀' : '☾';
      themeBtn.setAttribute(
        'aria-label',
        currentTheme === 'dark' ? 'Switch to light mode' : 'Switch to dark mode',
      );
    }
  }

  async function fetchLiveManifest() {
    const ts = Date.now();
    const endpoints = [
      `https://raw.githubusercontent.com/${REPO}/${BRANCH}/version.json?t=${ts}`,
      `https://cdn.jsdelivr.net/gh/${REPO}@${BRANCH}/version.json?t=${ts}`,
    ];
    for (const url of endpoints) {
      try {
        const ctrl = new AbortController();
        const timer = setTimeout(() => ctrl.abort(), 8000);
        const res = await fetch(url, { cache: 'no-store', signal: ctrl.signal });
        clearTimeout(timer);
        if (res.ok) {
          const data = await res.json();
          if (data && data.latest_version) return data;
        }
      } catch (_) {
        // Try fallback CDN endpoint.
      }
    }
    return null;
  }

  function formatDate(iso, isBn) {
    if (!iso) return isBn ? 'সর্বশেষ বিল্ড' : 'Latest build';
    try {
      const dt = new Date(iso);
      return dt.toLocaleDateString(isBn ? 'bn-BD' : 'en-US', {
        year: 'numeric',
        month: 'short',
        day: 'numeric',
      });
    } catch (_) {
      return iso.slice(0, 10);
    }
  }

  function makeTextEl(tag, className, text) {
    const el = document.createElement(tag);
    if (className) el.className = className;
    if (text != null) el.textContent = text;
    return el;
  }

  function renderReleaseUI(manifest) {
    const grid = document.getElementById('live-download-grid');
    if (!grid) return;

    const isBn = getLang() === 'bn';
    const visitorOs = detectVisitorPlatform();
    const versionBadge = document.getElementById('live-version-badge');
    const releaseDateEl = document.getElementById('live-release-date');
    const ghLink = document.getElementById('live-github-release-link');
    const changelogEl = document.getElementById('live-changelog-list');
    const whatsNewTag = document.getElementById('whats-new-tag');
    const heroBtn = document.getElementById('hero-download-btn');

    const ver = manifest?.latest_version || '1.0.0';
    const build = manifest?.latest_version_code || 8;
    const apks = manifest?.apks || {};
    const downloads = manifest?.downloads || {};
    const releaseUrl = manifest?.release_url || `https://github.com/${REPO}/releases`;

    if (versionBadge) versionBadge.textContent = `v${ver} · Build ${build}`;
    if (whatsNewTag) whatsNewTag.textContent = `v${ver}+${build}`;
    if (ghLink) ghLink.href = releaseUrl;
    if (releaseDateEl) {
      const dateStr = formatDate(manifest?.released_at, isBn);
      releaseDateEl.textContent = isBn ? `প্রকাশিত: ${dateStr}` : `Released: ${dateStr}`;
    }

    // Populate "What's New" safely using textContent
    if (changelogEl) {
      changelogEl.textContent = '';
      const notes = Array.isArray(manifest?.changelog) && manifest.changelog.length > 0
        ? manifest.changelog
        : [
            isBn
              ? '🔒 জিরো-নলেজ XChaCha20-Poly1305 + Argon2id নিরাপত্তা ও ক্রস-প্ল্যাটফর্ম সিংক'
              : '🔒 Zero-knowledge XChaCha20-Poly1305 + Argon2id encryption & cross-platform sync',
            isBn
              ? '✨ নতুন বিল্ড পাবলিশ হলেই সব রিলিজ নোট এখানে স্বয়ংক্রিয়ভাবে যুক্ত হবে'
              : '✨ Release notes appear here automatically whenever a new build ships on GitHub',
          ];
      notes.forEach((line) => {
        changelogEl.appendChild(makeTextEl('li', '', String(line)));
      });
    }

    // Build all 6 platform cards
    const androidPrimary = apks['arm64-v8a'] || apks['armeabi-v7a'] || apks['x86_64'] || null;
    const cards = [
      {
        id: 'android',
        title: 'Android',
        tag: isBn ? 'APK · অটো-আপডেট' : 'APK · Auto-Update',
        desc: isBn
          ? 'R8 হার্ডেনড স্প্লিট APK, বায়োমেট্রিক আনলক, সিস্টেম অটোফিল ও SHA-256 ইন-অ্যাপ অটো-আপডেটার।'
          : 'R8-hardened split APK with biometric unlock, native autofill, and SHA-256 in-app auto-updater.',
        artifact: androidPrimary,
        btnLabel: isBn ? 'Android ডাউনলোড (arm64-v8a)' : 'Download Android (arm64-v8a)',
        subLinks: [
          apks['armeabi-v7a'] && { label: `armeabi-v7a (${apks['armeabi-v7a'].size_mb} MB)`, url: apks['armeabi-v7a'].url },
          apks['x86_64'] && { label: `x86_64 (${apks['x86_64'].size_mb} MB)`, url: apks['x86_64'].url },
        ].filter(Boolean),
      },
      {
        id: 'windows',
        title: 'Windows (x64)',
        tag: 'ZIP · Desktop',
        desc: isBn
          ? 'Windows 10/11-এর জন্য নেটিভ ডেস্কটপ অ্যাপ—কিবোর্ড শর্টকাট, স্ক্রিন-ক্যাপচার সুরক্ষা ও Google Drive সিংক।'
          : 'Native Windows 10/11 desktop app with keyboard shortcuts, capture protection, and Drive sync.',
        artifact: downloads.windows || null,
        btnLabel: isBn ? 'Windows ডাউনলোড (.zip)' : 'Download Windows (.zip)',
      },
      {
        id: 'extension',
        title: 'Chrome · Edge · Brave',
        tag: 'MV3 · Extension',
        desc: isBn
          ? 'Manifest V3 এক্সটেনশন। আনজিপ করে chrome://extensions → Developer mode → Load unpacked দিয়ে যোগ করুন।'
          : 'Manifest V3 extension. Unzip and load via chrome://extensions → Developer mode → Load unpacked.',
        artifact: downloads.extension || null,
        btnLabel: isBn ? 'এক্সটেনশন ডাউনলোড (.zip)' : 'Download Extension (.zip)',
      },
      {
        id: 'linux',
        title: 'Linux (x64)',
        tag: 'tar.gz · GTK',
        desc: isBn
          ? 'Ubuntu, Debian, Fedora ও Arch Linux-এর জন্য পোর্টেবল GTK3 ডেস্কটপ বান্ডেল।'
          : 'Portable GTK3 desktop bundle for Ubuntu, Debian, Fedora, and Arch Linux.',
        artifact: downloads.linux || null,
        btnLabel: isBn ? 'Linux ডাউনলোড (.tar.gz)' : 'Download Linux (.tar.gz)',
      },
      {
        id: 'macos',
        title: 'macOS',
        tag: 'ZIP · App Bundle',
        desc: isBn
          ? 'Apple Silicon ও Intel Mac-এর জন্য নেটিভ macOS অ্যাপ বান্ডেল (.app)।'
          : 'Native macOS desktop app bundle (.app) for Apple Silicon and Intel Macs.',
        artifact: downloads.macos || null,
        btnLabel: isBn ? 'macOS ডাউনলোড (.zip)' : 'Download macOS (.zip)',
      },
      {
        id: 'ios',
        title: 'iOS',
        tag: isBn ? 'IPA · আনসাইনড' : 'IPA · Unsigned',
        desc: isBn
          ? 'AltStore, SideStore বা Sideloadly দিয়ে সাইডলোড করার জন্য ওপেন-সোর্স আনসাইনড IPA।'
          : 'Open-source unsigned IPA ready for sideloading with AltStore, SideStore, or Sideloadly.',
        artifact: downloads.ios || null,
        btnLabel: isBn ? 'iOS ডাউনলোড (.ipa)' : 'Download iOS (.ipa)',
      },
    ];

    // Update Hero primary button to visitor's OS if ready
    const recommendedCard = cards.find((c) => c.id === visitorOs) || cards[0];
    if (heroBtn && recommendedCard && recommendedCard.artifact && recommendedCard.artifact.url) {
      heroBtn.href = '#downloads';
      heroBtn.textContent = isBn
        ? `${recommendedCard.title} ডাউনলোড · v${ver}`
        : `Download for ${recommendedCard.title} · v${ver}`;
    }

    grid.textContent = '';
    cards.forEach((item) => {
      const isRec = item.id === visitorOs;
      const card = makeTextEl('article', `dl-card${isRec ? ' recommended' : ''}`);

      const head = makeTextEl('div', 'dl-head');
      head.appendChild(makeTextEl('span', 'dl-title', item.title));
      head.appendChild(
        makeTextEl(
          'span',
          'dl-tag mono',
          isRec ? (isBn ? 'আপনার ডিভাইস' : 'Recommended') : item.tag,
        ),
      );
      card.appendChild(head);

      card.appendChild(makeTextEl('p', 'dl-desc', item.desc));

      const meta = makeTextEl('div', 'dl-meta mono');
      if (item.artifact && item.artifact.url) {
        meta.appendChild(makeTextEl('span', '', `v${ver} (b${build})`));
        meta.appendChild(makeTextEl('span', '', `${item.artifact.size_mb || '?'} MB`));
      } else {
        meta.appendChild(makeTextEl('span', '', isBn ? 'বিল্ড প্রস্তুত হচ্ছে...' : 'Building on CI...'));
        meta.appendChild(makeTextEl('span', '', item.tag));
      }
      card.appendChild(meta);

      const actions = makeTextEl('div', 'dl-actions');
      const link = document.createElement('a');
      link.className = `dl-btn dl-primary${item.artifact && item.artifact.url ? '' : ' disabled'}`;
      link.href = item.artifact && item.artifact.url ? item.artifact.url : releaseUrl;
      link.textContent = item.artifact && item.artifact.url
        ? item.btnLabel
        : (isBn ? 'GitHub Releases-এ দেখুন' : 'Check GitHub Releases');
      if (!item.artifact || !item.artifact.url) {
        link.classList.remove('disabled');
        link.target = '_blank';
        link.rel = 'noopener noreferrer';
      }
      actions.appendChild(link);

      if (item.subLinks && item.subLinks.length > 0) {
        const subRow = makeTextEl('div', 'dl-sublinks');
        item.subLinks.forEach((sub) => {
          const subA = makeTextEl('a', 'dl-chip-link mono', sub.label);
          subA.href = sub.url;
          subRow.appendChild(subA);
        });
        actions.appendChild(subRow);
      }

      if (item.artifact && item.artifact.sha256) {
        const shaBtn = makeTextEl(
          'button',
          'sha-btn mono',
          `SHA-256: ${item.artifact.sha256.slice(0, 20)}... (${isBn ? 'কপি' : 'Copy'})`,
        );
        shaBtn.type = 'button';
        shaBtn.title = item.artifact.sha256;
        shaBtn.addEventListener('click', function () {
          if (navigator.clipboard && navigator.clipboard.writeText) {
            navigator.clipboard.writeText(item.artifact.sha256).then(() => {
              const prev = shaBtn.textContent;
              shaBtn.textContent = isBn ? '✓ SHA-256 কপি হয়েছে' : '✓ SHA-256 copied';
              setTimeout(() => {
                shaBtn.textContent = prev;
              }, 1800);
            });
          }
        });
        actions.appendChild(shaBtn);
      }

      card.appendChild(actions);
      grid.appendChild(card);
    });
  }

  document.addEventListener('DOMContentLoaded', function () {
    syncButtons();

    const langBtn = document.getElementById('lang-toggle');
    if (langBtn) {
      langBtn.addEventListener('click', function () {
        const next = getLang() === 'en' ? 'bn' : 'en';
        html.setAttribute('data-lang', next);
        html.setAttribute('lang', next);
        localStorage.setItem('talachabi_web_lang', next);
        syncButtons();
        renderReleaseUI(latestManifest);
      });
    }

    const themeBtn = document.getElementById('theme-toggle');
    if (themeBtn) {
      themeBtn.addEventListener('click', function () {
        const next = (html.getAttribute('data-theme') || 'dark') === 'dark' ? 'light' : 'dark';
        html.setAttribute('data-theme', next);
        localStorage.setItem('talachabi_web_theme', next);
        syncButtons();
      });
    }

    if (document.getElementById('live-download-grid')) {
      renderReleaseUI(null);
      fetchLiveManifest().then(function (data) {
        latestManifest = data;
        renderReleaseUI(data);
      });
    }
  });
})();
