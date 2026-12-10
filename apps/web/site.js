(function () {
  const html = document.documentElement;
  const savedTheme = localStorage.getItem('talachabi_web_theme') || 'dark';
  const savedLang = localStorage.getItem('talachabi_web_lang') || 'en';

  html.setAttribute('data-theme', savedTheme);
  html.setAttribute('data-lang', savedLang);
  html.setAttribute('lang', savedLang);

  function syncButtons() {
    const langBtn = document.getElementById('lang-toggle');
    const themeBtn = document.getElementById('theme-toggle');
    const currentLang = html.getAttribute('data-lang') || 'en';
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

  document.addEventListener('DOMContentLoaded', function () {
    syncButtons();

    const langBtn = document.getElementById('lang-toggle');
    if (langBtn) {
      langBtn.addEventListener('click', function () {
        const next = (html.getAttribute('data-lang') || 'en') === 'en' ? 'bn' : 'en';
        html.setAttribute('data-lang', next);
        html.setAttribute('lang', next);
        localStorage.setItem('talachabi_web_lang', next);
        syncButtons();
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
  });
})();
