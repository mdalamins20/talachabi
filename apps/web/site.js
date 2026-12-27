(function () {
  const html = document.documentElement;
  const savedTheme = localStorage.getItem('talachabi_web_theme') || 'dark';
  const savedLang = localStorage.getItem('talachabi_web_lang') || 'en';

  const REPO = 'mdalamins20/talachabi';
  const BRANCH = 'main';
  // If published on the official Chrome Web Store later, set the store listing URL here
  // to switch the "Add to Chrome" button automatically to one-click Chrome Web Store install.
  const CHROME_WEB_STORE_URL = '';

  let latestManifest = null;
  let toastTimer = null;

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

  function showToast(message) {
    const toast = document.getElementById('tc-download-toast');
    if (!toast) return;
    toast.textContent = message;
    toast.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      toast.hidden = true;
    }, 4500);
  }

  function isSafeDownloadUrl(rawUrl) {
    if (!rawUrl || typeof rawUrl !== 'string') return false;
    try {
      const parsed = new URL(rawUrl);
      return (
        parsed.protocol === 'https:' &&
        (parsed.hostname === 'github.com' ||
          parsed.hostname === 'objects.githubusercontent.com' ||
          parsed.hostname === 'release-assets.githubusercontent.com')
      );
    } catch (_) {
      return false;
    }
  }

  function triggerDirectDownload(url, filename) {
    if (!isSafeDownloadUrl(url)) return;
    const isBn = getLang() === 'bn';
    const a = document.createElement('a');
    a.href = url;
    if (filename) a.download = filename;
    a.rel = 'noopener noreferrer';
    a.style.display = 'none';
    document.body.appendChild(a);
    a.click();
    a.remove();
    showToast(
      isBn
        ? `⬇ সরাসরি ডাউনলোড শুরু হয়েছে: ${filename || 'Talachabi'}`
        : `⬇ Direct download started: ${filename || 'Talachabi'}`,
    );
  }

  function openChromeInstallModal(zipUrl, filename) {
    const modal = document.getElementById('chrome-install-modal');
    const redownload = document.getElementById('chrome-modal-redownload');
    if (redownload && isSafeDownloadUrl(zipUrl)) {
      redownload.href = zipUrl;
      if (filename) redownload.setAttribute('download', filename);
    }
    if (modal) modal.hidden = false;
  }

  function closeChromeInstallModal() {
    const modal = document.getElementById('chrome-install-modal');
    if (modal) modal.hidden = true;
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

  function parseGitHubReleaseToManifest(rel) {
    if (!rel || !rel.tag_name) return null;
    const tag = String(rel.tag_name).replace(/^v/i, '');
    const parts = tag.split('+');
    const latestVersion = parts[0] || tag;
    const latestCode = Number(parts[1] || 0);
    const apks = {};
    const downloads = {};
    const assets = Array.isArray(rel.assets) ? rel.assets : [];

    for (const asset of assets) {
      const name = String(asset.name || '');
      const url = String(asset.browser_download_url || '');
      const sizeMb = Math.round(((asset.size || 0) / (1024 * 1024)) * 100) / 100;
      if (!url) continue;
      const lower = name.toLowerCase();
      if (lower.endsWith('-arm64-v8a.apk')) {
        apks['arm64-v8a'] = { filename: name, url, size_mb: sizeMb };
      } else if (lower.endsWith('-armeabi-v7a.apk')) {
        apks['armeabi-v7a'] = { filename: name, url, size_mb: sizeMb };
      } else if (lower.endsWith('-x86_64.apk')) {
        apks['x86_64'] = { filename: name, url, size_mb: sizeMb };
      } else if (lower.includes('windows') && (lower.endsWith('.exe') || lower.endsWith('.zip'))) {
        downloads.windows = { filename: name, url, size_mb: sizeMb };
      } else if (lower.includes('chrome-extension') && lower.endsWith('.zip')) {
        downloads.extension = { filename: name, url, size_mb: sizeMb };
      } else if (lower.includes('linux') && (lower.endsWith('.deb') || lower.endsWith('.tar.gz'))) {
        downloads.linux = { filename: name, url, size_mb: sizeMb };
      } else if (lower.includes('macos') && (lower.endsWith('.dmg') || lower.endsWith('.zip'))) {
        downloads.macos = { filename: name, url, size_mb: sizeMb };
      } else if (lower.includes('ios') && lower.endsWith('.ipa')) {
        downloads.ios = { filename: name, url, size_mb: sizeMb };
      }
    }

    const bodyLines = String(rel.body || '')
      .split('\n')
      .map((l) => l.trim())
      .filter((l) => l.startsWith('- ') && !l.includes('SHA-256') && !l.includes('Release tag:'))
      .map((l) => l.slice(2).trim())
      .slice(0, 12);

    return {
      latest_version: latestVersion,
      latest_version_code: latestCode,
      released_at: rel.published_at || '',
      release_url: rel.html_url || '',
      changelog: bodyLines,
      apks,
      downloads,
    };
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
        // Try next endpoint.
      }
    }

    // 3rd live fallback: GitHub Releases public API (zero redirect, always freshest assets).
    try {
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), 8000);
      const res = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
        cache: 'no-store',
        signal: ctrl.signal,
        headers: { Accept: 'application/vnd.github+json' },
      });
      clearTimeout(timer);
      if (res.ok) {
        const rel = await res.json();
        return parseGitHubReleaseToManifest(rel);
      }
    } catch (_) {
      // Offline fallback handled gracefully by UI.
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

  function inferFilename(artifact, fallbackName) {
    if (artifact && artifact.filename) return artifact.filename;
    if (artifact && artifact.url) {
      try {
        const parts = artifact.url.split('/');
        return decodeURIComponent(parts[parts.length - 1] || fallbackName);
      } catch (_) {
        return fallbackName;
      }
    }
    return fallbackName;
  }

  function renderReleaseUI(manifest) {
    const grid = document.getElementById('live-download-grid');
    if (!grid) return;

    const isBn = getLang() === 'bn';
    const visitorOs = detectVisitorPlatform();
    const versionBadge = document.getElementById('live-version-badge');
    const releaseDateEl = document.getElementById('live-release-date');
    const changelogEl = document.getElementById('live-changelog-list');
    const whatsNewTag = document.getElementById('whats-new-tag');
    const heroBtn = document.getElementById('hero-download-btn');

    const ver = manifest?.latest_version || '2026.12.10';
    const build = manifest?.latest_version_code || 11;
    const apks = manifest?.apks || {};
    const downloads = manifest?.downloads || {};

    if (versionBadge) versionBadge.textContent = `v${ver} · Build ${build}`;
    if (whatsNewTag) whatsNewTag.textContent = `v${ver}+${build}`;
    if (releaseDateEl) {
      const dateStr = formatDate(manifest?.released_at, isBn);
      releaseDateEl.textContent = isBn ? `প্রকাশিত: ${dateStr}` : `Released: ${dateStr}`;
    }

    // Populate "What's New" safely using textContent
    if (changelogEl) {
      changelogEl.textContent = '';
      const notes =
        Array.isArray(manifest?.changelog) && manifest.changelog.length > 0
          ? manifest.changelog
          : [
              isBn
                ? '🔒 জিরো-নলেজ XChaCha20-Poly1305 + Argon2id নিরাপত্তা ও ক্রস-প্ল্যাটফর্ম সিংক'
                : '🔒 Zero-knowledge XChaCha20-Poly1305 + Argon2id encryption & cross-platform sync',
              isBn
                ? '✨ নতুন বিল্ড পাবলিশ হলেই সব রিলিজ নোট এখানে স্বয়ংক্রিয়ভাবে যুক্ত হবে'
                : '✨ Release notes appear here automatically whenever a new build ships',
            ];
      notes.forEach((line) => {
        changelogEl.appendChild(makeTextEl('li', '', String(line)));
      });
    }

    const androidPrimary = apks['arm64-v8a'] || apks['armeabi-v7a'] || apks['x86_64'] || null;
    const winFilename = inferFilename(downloads.windows, 'Talachabi-windows-setup.exe');
    const winIsExe = winFilename.toLowerCase().endsWith('.exe');
    const linuxFilename = inferFilename(downloads.linux, 'Talachabi-linux-x64.deb');
    const linuxIsDeb = linuxFilename.toLowerCase().endsWith('.deb');
    const macFilename = inferFilename(downloads.macos, 'Talachabi-macos.dmg');
    const macIsDmg = macFilename.toLowerCase().endsWith('.dmg');

    const cards = [
      {
        id: 'web',
        title: isBn ? 'ওয়েব ভল্ট (Web App)' : 'Web Vault (Browser App)',
        tag: isBn ? 'ইনস্টল ছাড়াই · অটো-আপডেট' : 'Instant · Auto-Updated',
        desc: isBn
          ? 'কোনো কিছু ডাউনলোড না করেই যেকোনো ব্রাউজারে তালাচাবি ব্যবহার করুন—১০০% ডিভাইস-ভিত্তিক libsodium এনক্রিপশন ও Google Drive সিংকসহ।'
          : 'Use Talachabi right in your browser with zero install—100% client-side libsodium encryption and live Google Drive sync.',
        isWebApp: true,
        btnLabel: isBn ? 'ওয়েব ভল্ট চালু করুন (/app)' : 'Launch Web Vault (/app)',
      },
      {
        id: 'android',
        title: 'Android',
        tag: isBn ? 'APK · অটো-আপডেট' : 'APK · Auto-Update',
        desc: isBn
          ? 'R8 হার্ডেনড স্প্লিট APK, বায়োমেট্রিক আনলক, পাসওয়ার্ড ছাড়া সেভ ও সিস্টেম অটোফিল এবং SHA-256 ইন-অ্যাপ অটো-আপডেটার।'
          : 'R8-hardened split APK with biometric unlock, passwordless quick-save autofill, and SHA-256 in-app auto-updater.',
        artifact: androidPrimary,
        btnLabel: isBn ? 'সরাসরি ডাউনলোড (arm64-v8a APK)' : 'Direct Download (arm64-v8a APK)',
        subLinks: [
          apks['armeabi-v7a'] && {
            label: `armeabi-v7a (${apks['armeabi-v7a'].size_mb} MB)`,
            url: apks['armeabi-v7a'].url,
            filename: inferFilename(apks['armeabi-v7a'], 'Talachabi-armeabi-v7a.apk'),
          },
          apks['x86_64'] && {
            label: `x86_64 (${apks['x86_64'].size_mb} MB)`,
            url: apks['x86_64'].url,
            filename: inferFilename(apks['x86_64'], 'Talachabi-x86_64.apk'),
          },
        ].filter(Boolean),
      },
      {
        id: 'windows',
        title: 'Windows (x64)',
        tag: winIsExe ? (isBn ? 'EXE · ইনস্টলার' : 'EXE · Setup') : 'Windows · x64',
        desc: isBn
          ? 'Windows 10/11-এর জন্য পূর্ণাঙ্গ Next-Next ইনস্টলার—অটো-রান স্টার্টআপ, ইন-অ্যাপ অটো-আপডেট ও Drive সিংকসহ।'
          : 'Native Windows 10/11 Setup Wizard with Auto-Run startup, in-app auto-updates, and Google Drive sync.',
        artifact: downloads.windows || null,
        btnLabel: winIsExe
          ? isBn
            ? 'সরাসরি ডাউনলোড (Windows Setup .exe)'
            : 'Direct Download (Windows Setup .exe)'
          : isBn
            ? 'সরাসরি ডাউনলোড (Windows .zip)'
            : 'Direct Download (Windows .zip)',
      },
      {
        id: 'extension',
        title: 'Chrome · Edge · Brave',
        tag: 'MV3 · Extension',
        desc: isBn
          ? 'যেকোনো সাইটে ইমেইল/ফোন/পাসওয়ার্ড অটো-ডিটেক্ট করে পাসওয়ার্ড ছাড়াই সেভ করে, আর লগইনে অটোফিলের সময় ভল্ট নিরাপত্তা নিশ্চিত করে।'
          : 'Auto-detects logins on any site, saves without asking for your master password, and locks autofill behind your vault.',
        artifact: downloads.extension || null,
        isExtension: true,
        btnLabel: CHROME_WEB_STORE_URL
          ? isBn
            ? 'Add to Chrome (ওয়েব স্টোর)'
            : 'Add to Chrome'
          : isBn
            ? 'Add to Chrome (সরাসরি ইনস্টল)'
            : 'Add to Chrome (Instant Package)',
      },
      {
        id: 'linux',
        title: 'Linux (x64)',
        tag: linuxIsDeb ? (isBn ? 'DEB · ইনস্টলার' : 'DEB · Installer') : 'Linux · x64',
        desc: isBn
          ? 'Ubuntu, Debian ও Linux Mint-এর জন্য নেটিভ ইনস্টলার—অ্যাপ মেনু শর্টকাট ও ইন-অ্যাপ আপডেটসহ।'
          : 'Native Linux package for Ubuntu, Debian, and Mint with desktop menu integration and in-app updates.',
        artifact: downloads.linux || null,
        btnLabel: linuxIsDeb
          ? isBn
            ? 'সরাসরি ডাউনলোড (Linux .deb)'
            : 'Direct Download (Linux .deb)'
          : isBn
            ? 'সরাসরি ডাউনলোড (Linux .tar.gz)'
            : 'Direct Download (Linux .tar.gz)',
      },
      {
        id: 'macos',
        title: 'macOS',
        tag: macIsDmg ? (isBn ? 'DMG · ইনস্টলার' : 'DMG · Installer') : 'macOS',
        desc: isBn
          ? 'Apple Silicon ও Intel Mac-এর জন্য নেটিভ অ্যাপ (Applications ফোল্ডারে ড্র্যাগ করে ইনস্টল করুন)।'
          : 'Native macOS app for Apple Silicon and Intel Macs with Drive sync and in-app update checks.',
        artifact: downloads.macos || null,
        btnLabel: macIsDmg
          ? isBn
            ? 'সরাসরি ডাউনলোড (macOS .dmg)'
            : 'Direct Download (macOS .dmg)'
          : isBn
            ? 'সরাসরি ডাউনলোড (macOS .zip)'
            : 'Direct Download (macOS .zip)',
      },
      {
        id: 'ios',
        title: 'iOS',
        tag: isBn ? 'IPA · আনসাইনড' : 'IPA · Unsigned',
        desc: isBn
          ? 'AltStore, SideStore বা Sideloadly দিয়ে সাইডলোড করার জন্য ওপেন-সোর্স আনসাইনড IPA।'
          : 'Open-source unsigned IPA ready for sideloading with AltStore, SideStore, or Sideloadly.',
        artifact: downloads.ios || null,
        btnLabel: isBn ? 'সরাসরি ডাউনলোড (iOS .ipa)' : 'Direct Download (iOS .ipa)',
      },
    ];

    // Update Hero primary button to direct-download visitor's OS immediately (no GitHub redirect!)
    const recommendedCard = cards.find((c) => c.id === visitorOs) || cards[1];
    if (
      heroBtn &&
      recommendedCard &&
      recommendedCard.artifact &&
      isSafeDownloadUrl(recommendedCard.artifact.url)
    ) {
      const fname = inferFilename(recommendedCard.artifact, 'Talachabi');
      heroBtn.href = recommendedCard.artifact.url;
      heroBtn.setAttribute('download', fname);
      heroBtn.textContent = isBn
        ? `${recommendedCard.title} ডাউনলোড · v${ver}`
        : `Download for ${recommendedCard.title} · v${ver}`;
      heroBtn.onclick = function (e) {
        e.preventDefault();
        triggerDirectDownload(recommendedCard.artifact.url, fname);
      };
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
      if (item.isWebApp) {
        meta.appendChild(makeTextEl('span', '', `v${ver} (b${build})`));
        meta.appendChild(makeTextEl('span', '', isBn ? '০ MB ইনস্টল' : '0 MB install'));
      } else if (item.artifact && item.artifact.url) {
        meta.appendChild(makeTextEl('span', '', `v${ver} (b${build})`));
        meta.appendChild(makeTextEl('span', '', `${item.artifact.size_mb || '?'} MB`));
      } else {
        meta.appendChild(
          makeTextEl('span', '', isBn ? 'পরবর্তী বিল্ডে যুক্ত হবে' : 'Building on next release'),
        );
        meta.appendChild(makeTextEl('span', '', item.tag));
      }
      card.appendChild(meta);

      const actions = makeTextEl('div', 'dl-actions');

      if (item.isWebApp) {
        const webLink = makeTextEl('a', 'dl-btn dl-primary', item.btnLabel);
        webLink.href = '/app';
        actions.appendChild(webLink);
      } else if (item.isExtension) {
        const extBtn = makeTextEl(
          'button',
          `dl-btn dl-primary${item.artifact && item.artifact.url ? '' : ' disabled'}`,
          item.btnLabel,
        );
        extBtn.type = 'button';
        extBtn.addEventListener('click', function () {
          if (CHROME_WEB_STORE_URL) {
            window.open(CHROME_WEB_STORE_URL, '_blank', 'noopener,noreferrer');
            return;
          }
          if (item.artifact && item.artifact.url) {
            const fname = inferFilename(item.artifact, 'Talachabi-chrome-extension.zip');
            triggerDirectDownload(item.artifact.url, fname);
            openChromeInstallModal(item.artifact.url, fname);
          }
        });
        actions.appendChild(extBtn);
      } else if (item.artifact && isSafeDownloadUrl(item.artifact.url)) {
        const fname = inferFilename(item.artifact, `Talachabi-${item.id}`);
        const link = makeTextEl('a', 'dl-btn dl-primary', item.btnLabel);
        link.href = item.artifact.url;
        link.setAttribute('download', fname);
        link.addEventListener('click', function (e) {
          e.preventDefault();
          triggerDirectDownload(item.artifact.url, fname);
        });
        actions.appendChild(link);
      } else {
        const waitBtn = makeTextEl(
          'button',
          'dl-btn disabled',
          isBn ? 'বিল্ড প্রস্তুত হচ্ছে...' : 'Build Preparing...',
        );
        waitBtn.type = 'button';
        waitBtn.disabled = true;
        actions.appendChild(waitBtn);
      }

      if (item.subLinks && item.subLinks.length > 0) {
        const subRow = makeTextEl('div', 'dl-sublinks');
        item.subLinks.forEach((sub) => {
          if (!isSafeDownloadUrl(sub.url)) return;
          const subA = makeTextEl('a', 'dl-chip-link mono', sub.label);
          subA.href = sub.url;
          subA.setAttribute('download', sub.filename);
          subA.addEventListener('click', function (e) {
            e.preventDefault();
            triggerDirectDownload(sub.url, sub.filename);
          });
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

    const modalClose = document.getElementById('chrome-modal-close');
    if (modalClose) modalClose.addEventListener('click', closeChromeInstallModal);

    const modalBackdrop = document.getElementById('chrome-install-modal');
    if (modalBackdrop) {
      modalBackdrop.addEventListener('click', function (e) {
        if (e.target === modalBackdrop) closeChromeInstallModal();
      });
    }

    const copyChromeBtn = document.getElementById('copy-chrome-ext-url');
    if (copyChromeBtn) {
      copyChromeBtn.addEventListener('click', function () {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText('chrome://extensions').then(() => {
            const isBn = getLang() === 'bn';
            showToast(
              isBn
                ? '✓ কপি হয়েছে! ব্রাউজারের নতুন ট্যাবে পেস্ট করে Enter দিন।'
                : '✓ Copied! Paste in a new browser tab and press Enter.',
            );
          });
        }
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
