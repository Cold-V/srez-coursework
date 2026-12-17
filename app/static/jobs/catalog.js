(() => {
  const results = document.querySelector('#vacancy-results');
  const switcher = document.querySelector('.view-switch');
  const form = document.querySelector('.filters-panel form');
  if (!results || !switcher || !form) return;
  const storageKey = 'srez-vacancy-view';
  const setView = (view, animate = false) => {
    results.dataset.view = view === 'list' ? 'list' : 'cards';
    switcher.dataset.view = results.dataset.view;
    switcher.querySelectorAll('button').forEach(button => {
      button.setAttribute('aria-pressed', String(button.dataset.view === results.dataset.view));
    });
    if (animate && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
      results.animate([{ opacity: .55 }, { opacity: 1 }], { duration: 180 });
    }
  };
  try { setView(localStorage.getItem(storageKey)); } catch { setView('cards'); }
  switcher.hidden = false;
  switcher.addEventListener('click', event => {
    const button = event.target.closest('button');
    if (!button || button.getAttribute('aria-pressed') === 'true') return;
    setView(button.dataset.view, true);
    try { localStorage.setItem(storageKey, results.dataset.view); } catch { /* The view still works without storage. */ }
  });

  for (const name of ['city', 'skill']) {
    const select = form.elements.namedItem(name);
    if (!select) continue;
    const field = select.closest('.form-field');
    const label = field.querySelector('label');
    const wrapper = document.createElement('div');
    wrapper.className = 'search-select';
    const input = document.createElement('input');
    input.id = `${select.id}-search`;
    input.type = 'text';
    input.autocomplete = 'off';
    input.spellcheck = false;
    input.placeholder = 'Любой';
    input.setAttribute('role', 'combobox');
    input.setAttribute('aria-autocomplete', 'list');
    input.setAttribute('aria-expanded', 'false');
    input.setAttribute('aria-controls', `${select.id}-options`);
    if (select.getAttribute('aria-invalid')) input.setAttribute('aria-invalid', select.getAttribute('aria-invalid'));
    if (select.getAttribute('aria-describedby')) input.setAttribute('aria-describedby', select.getAttribute('aria-describedby'));
    const clear = document.createElement('button');
    clear.type = 'button';
    clear.className = 'select-clear';
    clear.textContent = '×';
    clear.setAttribute('aria-label', `Очистить: ${label.textContent.replace(/:$/, '')}`);
    const popup = document.createElement('div');
    popup.className = 'select-popup';
    popup.inert = true;
    const list = document.createElement('div');
    list.id = `${select.id}-options`;
    list.setAttribute('role', 'listbox');
    list.setAttribute('aria-label', label.textContent.replace(/:$/, ''));
    const status = document.createElement('p');
    status.className = 'select-status';
    status.setAttribute('role', 'status');
    popup.append(list, status);
    wrapper.append(input, clear, popup);
    select.after(wrapper);
    const options = Array.from(select.options);
    let matches = [];
    let active = -1;
    const syncValue = () => {
      input.value = select.value ? select.selectedOptions[0].textContent : '';
      clear.disabled = !select.value && !input.value;
    };
    const close = () => {
      input.setAttribute('aria-expanded', 'false');
      input.removeAttribute('aria-activedescendant');
      wrapper.classList.remove('is-open');
      popup.inert = true;
      syncValue();
    };
    const highlight = index => {
      active = index;
      Array.from(list.children).forEach((option, i) => option.classList.toggle('is-active', i === index));
      if (index >= 0) {
        input.setAttribute('aria-activedescendant', list.children[index].id);
        list.children[index].scrollIntoView({ block: 'nearest' });
      } else input.removeAttribute('aria-activedescendant');
    };
    const choose = index => {
      if (!matches[index]) return;
      select.value = matches[index].value;
      select.dispatchEvent(new Event('change', { bubbles: true }));
    };
    const open = (query = '') => {
      const term = query.trim().toLocaleLowerCase('ru');
      matches = options.filter(option => !term || (option.value && option.textContent.toLocaleLowerCase('ru').includes(term)));
      list.replaceChildren();
      matches.forEach((option, index) => {
        const item = document.createElement('div');
        item.id = `${select.id}-option-${index}`;
        item.setAttribute('role', 'option');
        item.setAttribute('aria-selected', String(option.value === select.value));
        item.textContent = option.textContent;
        item.addEventListener('mousedown', event => event.preventDefault());
        item.addEventListener('click', () => choose(index));
        list.append(item);
      });
      status.textContent = matches.length ? `Вариантов: ${matches.length}` : 'Совпадений нет. Измените запрос.';
      input.setAttribute('aria-expanded', 'true');
      wrapper.classList.add('is-open');
      popup.inert = false;
      highlight(term ? -1 : matches.findIndex(option => option.value === select.value));
    };
    input.addEventListener('focus', () => open());
    input.addEventListener('click', () => {
      if (input.getAttribute('aria-expanded') === 'false') open();
    });
    input.addEventListener('input', () => {
      // Searching the choices does not commit a new filter.
      clear.disabled = !select.value && !input.value;
      open(input.value);
    });
    input.addEventListener('keydown', event => {
      const expanded = input.getAttribute('aria-expanded') === 'true';
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        if (!expanded) open();
        if (matches.length) highlight(active < 0 ? (event.key === 'ArrowDown' ? 0 : matches.length - 1)
          : (active + (event.key === 'ArrowDown' ? 1 : -1) + matches.length) % matches.length);
      } else if (event.key === 'Enter' && expanded) {
        event.preventDefault();
        choose(active < 0 ? 0 : active);
      } else if (event.key === 'Escape' && expanded) {
        event.preventDefault();
        close();
      } else if (event.key === 'Tab') close();
    });
    clear.addEventListener('click', () => {
      select.value = '';
      select.dispatchEvent(new Event('change', { bubbles: true }));
      input.focus();
      open();
    });
    wrapper.addEventListener('focusout', event => {
      if (!wrapper.contains(event.relatedTarget)) close();
    });
    document.addEventListener('pointerdown', event => {
      if (!wrapper.contains(event.target)) close();
    });
    window.addEventListener('pageshow', () => { close(); });
    select.addEventListener('change', close);
    label.htmlFor = input.id;
    select.hidden = true;
    syncValue();
  }

  const section = results.closest('.results');
  const count = document.querySelector('.results-count');
  const order = document.querySelector('.results-order');
  const feedback = section.querySelector('.results-feedback');
  const controls = form.querySelectorAll('.form-field [name]');
  let timer;
  let pending;

  const urlKey = url => {
    const params = new URLSearchParams([...url.searchParams].filter(([, value]) => value !== ''));
    params.sort();
    return params.toString();
  };
  let displayed = urlKey(new URL(location.href));

  const filterUrl = () => {
    const url = new URL(form.action);
    for (const [name, value] of new FormData(form)) {
      if (value !== '') url.searchParams.append(name, value);
    }
    return url;
  };

  const cancel = () => {
    pending?.controller.abort();
    pending = null;
    section.removeAttribute('aria-busy');
  };

  const restoreValues = url => {
    const params = new Map(url.searchParams);
    for (const control of controls) {
      control.value = params.get(control.name) ?? '';
      if (control.matches('select')) {
        if (control.selectedIndex < 0) control.value = '';
        control.dispatchEvent(new Event('change'));
      }
    }
  };

  const syncErrors = nextForm => {
    for (const control of controls) {
      const next = nextForm.elements.namedItem(control.name);
      const field = control.closest('.form-field');
      const error = next.closest('.form-field').querySelector('.errorlist');
      field.querySelector('.errorlist')?.remove();
      if (error) field.append(error);
      for (const widget of [control, field.querySelector('[role="combobox"]')]) {
        if (!widget) continue;
        for (const attr of ['aria-invalid', 'aria-describedby']) {
          const value = next.getAttribute(attr);
          if (value === null) widget.removeAttribute(attr);
          else widget.setAttribute(attr, value);
        }
      }
    }
  };

  const update = async (url, action = 'submit') => {
    clearTimeout(timer);
    const key = urlKey(url);
    if (pending?.key === key && (pending.action === action || action === 'submit')) return;
    cancel();
    const current = urlKey(new URL(location.href));
    if (action === 'submit' && key === displayed && key === current) return;

    const controller = new AbortController();
    pending = { key, action, controller };
    section.setAttribute('aria-busy', 'true');
    try {
      const response = await fetch(url, { signal: controller.signal });
      if (!response.ok) throw new Error('Could not load catalog');
      const page = new DOMParser().parseFromString(await response.text(), 'text/html');
      if (controller.signal.aborted) return;
      const nextResults = page.querySelector('#vacancy-results');
      const nextForm = page.querySelector('.filters-panel form');
      if (!nextResults || !nextForm) throw new Error('Invalid catalog response');

      const focused = results.contains(document.activeElement) ? document.activeElement.href : null;
      if (action !== 'history' && key !== current) {
        history.replaceState({ ...history.state, catalogScroll: scrollY }, '');
        history.pushState(null, '', url);
      }
      syncErrors(nextForm);
      results.replaceChildren(...nextResults.childNodes);
      count.replaceChildren(...page.querySelector('.results-count').childNodes);
      order.hidden = page.querySelector('.results-order').hidden;
      feedback.replaceChildren(...page.querySelector('.results-feedback').childNodes);
      displayed = key;
      if (focused) {
        const link = [...results.querySelectorAll('a')].find(item => item.href === focused);
        (link || form.elements.q).focus({ preventScroll: true });
      }
      if (action === 'history' && history.state?.catalogScroll !== undefined) {
        window.scrollTo({ top: history.state.catalogScroll, behavior: 'instant' });
      }
    } catch {
      if (!controller.signal.aborted) {
        if (action === 'history') location.reload();
        else location.assign(url);
      }
    } finally {
      if (pending?.controller === controller) cancel();
    }
  };

  const autoSubmit = () => {
    clearTimeout(timer);
    if (!form.querySelector(':invalid')) update(filterUrl());
    else if (pending?.action !== 'history') cancel();
  };
  form.addEventListener('change', event => {
    if (event.target.matches('select')) autoSubmit();
  });
  const scheduleSubmit = event => {
    if (!event.target.matches('input[name]')) return;
    clearTimeout(timer);
    if (pending?.action !== 'history') cancel();
    if (!event.isComposing) timer = setTimeout(autoSubmit, 400);
  };
  form.addEventListener('input', scheduleSubmit);
  form.addEventListener('compositionend', scheduleSubmit);
  form.closest('.catalog-layout').addEventListener('click', event => {
    const link = event.target.closest('[data-reset-filters]');
    if (!link || event.defaultPrevented || event.button !== 0 ||
        event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    const url = new URL(link.href);
    restoreValues(url);
    update(url, 'reset');
  });
  const restoreHistory = () => {
    const url = new URL(location.href);
    restoreValues(url);
    update(url, 'history');
  };
  window.addEventListener('popstate', restoreHistory);
  window.addEventListener('pagehide', () => {
    clearTimeout(timer);
    cancel();
  });
  window.addEventListener('pageshow', event => {
    if (event.persisted) restoreHistory();
  });
})();
