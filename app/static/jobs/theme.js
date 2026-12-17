(() => {
  let theme = 'system';
  try { theme = localStorage.getItem('srez-theme') || 'system'; } catch (_) { /* Storage can be blocked by browser settings. */ }
  if (!['light', 'dark', 'system'].includes(theme)) theme = 'system';
  const media = window.matchMedia('(prefers-color-scheme: dark)');
  const apply = () => {
    const effective = theme === 'system' ? (media.matches ? 'dark' : 'light') : theme;
    document.documentElement.dataset.theme = effective;
    document.documentElement.style.colorScheme = effective;
    const toggle = document.getElementById('theme-toggle');
    if (!toggle) return;
    toggle.querySelector('use').setAttribute('href', effective === 'dark' ? '#srez-theme-moon' : '#srez-theme-sun');
    const labels = { system: 'Системная', light: 'Светлая', dark: 'Тёмная' };
    const label = `Тема оформления: ${labels[theme]} (сейчас ${effective === 'dark' ? 'тёмная' : 'светлая'})`;
    toggle.setAttribute('aria-label', label);
    toggle.title = label;
    document.querySelectorAll('[data-theme-option]').forEach(option => {
      option.setAttribute('aria-checked', String(option.dataset.themeOption === theme));
    });
  };
  apply();
  media.addEventListener('change', apply);
  // Read storage again when returning to a cached page or changing another tab.
  const sync = () => {
    try { theme = localStorage.getItem('srez-theme') || 'system'; } catch (_) { /* Keep in-memory preference. */ }
    if (!['light', 'dark', 'system'].includes(theme)) theme = 'system';
    apply();
  };
  window.addEventListener('pageshow', sync);
  window.addEventListener('storage', sync);
  document.addEventListener('DOMContentLoaded', () => {
    const control = document.querySelector('.theme-control');
    const toggle = document.getElementById('theme-toggle');
    const menu = document.getElementById('theme-menu');
    if (!control || !toggle || !menu) return;
    const options = [...menu.querySelectorAll('[data-theme-option]')];
    const close = (restoreFocus = false) => {
      control.classList.remove('is-open');
      toggle.setAttribute('aria-expanded', 'false');
      menu.inert = true;
      if (restoreFocus) toggle.focus({ preventScroll: true });
    };
    const focusOption = index => {
      options.forEach((option, i) => { option.tabIndex = i === index ? 0 : -1; });
      options[index].focus({ preventScroll: true });
    };
    const open = () => {
      menu.inert = false;
      control.classList.add('is-open');
      toggle.setAttribute('aria-expanded', 'true');
      focusOption(options.findIndex(option => option.dataset.themeOption === theme));
    };
    apply();
    toggle.addEventListener('click', () => {
      if (menu.inert) open(); else close(true);
    });
    toggle.addEventListener('keydown', event => {
      if (['ArrowDown', 'ArrowUp'].includes(event.key)) {
        event.preventDefault();
        open();
      }
    });
    options.forEach(option => option.addEventListener('click', () => {
      theme = option.dataset.themeOption;
      try { localStorage.setItem('srez-theme', theme); } catch (_) { /* Keep the in-memory preference. */ }
      apply();
      close(true);
    }));
    menu.addEventListener('keydown', event => {
      const index = options.indexOf(document.activeElement);
      if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) {
        event.preventDefault();
        if (event.key === 'Home') focusOption(0);
        else if (event.key === 'End') focusOption(options.length - 1);
        else focusOption((index + (event.key === 'ArrowDown' ? 1 : -1) + options.length) % options.length);
      }
    });
    document.addEventListener('keydown', event => {
      if (event.key === 'Escape' && !menu.inert) {
        event.preventDefault();
        close(true);
      }
    });
    document.addEventListener('pointerdown', event => {
      if (!control.contains(event.target)) close();
    });
    control.addEventListener('focusout', event => {
      if (!control.contains(event.relatedTarget)) close();
    });
  });
})();
