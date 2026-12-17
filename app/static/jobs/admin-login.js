(() => {
  const dialog = document.getElementById('admin-login');
  const link = document.querySelector('[data-admin-login]');
  if (!dialog || !dialog.showModal || !link) return;
  const form = document.getElementById('admin-login-form');
  const error = document.getElementById('admin-login-error');
  const status = document.getElementById('admin-login-status');
  const submit = form.querySelector('[type=submit]');
  let closeTimer;
  const close = () => {
    if (dialog.classList.contains('is-closing')) return;
    dialog.classList.add('is-closing');
    document.documentElement.classList.remove('modal-open');
    closeTimer = window.setTimeout(() => dialog.close(),
      window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 200);
  };
  link.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    document.documentElement.classList.add('modal-open');
    dialog.showModal();
  });
  dialog.querySelector('.dialog-close').addEventListener('click', close);
  dialog.addEventListener('keydown', event => {
    if (event.key !== 'Tab') return;
    const controls = [...dialog.querySelectorAll('button:not(:disabled), input:not([type=hidden])')];
    const index = controls.indexOf(document.activeElement);
    event.preventDefault();
    controls[(index + (event.shiftKey ? -1 : 1) + controls.length) % controls.length].focus();
  });
  dialog.addEventListener('cancel', event => {
    event.preventDefault();
    close();
  });
  dialog.addEventListener('click', event => {
    const rect = dialog.getBoundingClientRect();
    if (event.target === dialog && (event.clientX < rect.left || event.clientX > rect.right ||
        event.clientY < rect.top || event.clientY > rect.bottom)) close();
  });
  dialog.addEventListener('close', () => {
    window.clearTimeout(closeTimer);
    dialog.classList.remove('is-closing');
    document.documentElement.classList.remove('modal-open');
    form.elements.password.value = '';
    error.hidden = true;
    status.textContent = '';
    link.focus({ preventScroll: true });
  });
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (submit.disabled) return;
    error.hidden = true;
    submit.disabled = true;
    submit.textContent = 'Входим…';
    status.textContent = 'Проверяем данные для входа';
    form.setAttribute('aria-busy', 'true');
    try {
      const response = await fetch(form.action, {
        method: 'POST', body: new FormData(form), credentials: 'same-origin',
        headers: { 'Accept': 'application/json' },
      });
      if (response.status === 403) throw new Error('Сеанс страницы истёк. Обновите страницу и повторите вход.');
      if (!response.ok && response.status !== 400) throw new Error('Не удалось выполнить вход. Попробуйте ещё раз.');
      const data = await response.json();
      if (!dialog.open) return;
      if (response.ok) {
        window.location.assign(data.redirect);
      } else {
        error.textContent = data.error;
        error.hidden = false;
        form.elements.password.value = '';
        form.elements.password.focus();
      }
    } catch (failure) {
      if (dialog.open) {
        error.textContent = failure instanceof TypeError ? 'Нет связи с сервером. Попробуйте ещё раз.' : failure.message;
        error.hidden = false;
      }
    } finally {
      submit.disabled = false;
      submit.textContent = 'Войти';
      status.textContent = '';
      form.removeAttribute('aria-busy');
    }
  });
})();
