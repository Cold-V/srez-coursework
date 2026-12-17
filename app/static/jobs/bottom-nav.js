(() => {
  const indicator = document.querySelector('.nav-indicator');
  if (!window.navigation || !('onpagereveal' in window) || !indicator.animate) return;
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const storageKey = 'srez-dock-position';
  let animation;

  // Hand off the visible position, including a circle still moving when the page changes.
  addEventListener('pageswap', ({ activation }) => {
    if (!activation?.from?.key || !activation.entry?.url || motion.matches) return;
    const transform = getComputedStyle(indicator).transform;
    try {
      sessionStorage.setItem(storageKey, JSON.stringify({
        entry: activation.from.key,
        url: activation.entry.url,
        x: new DOMMatrixReadOnly(transform).m41,
      }));
    } catch {
      // Storage can be unavailable. The destination still renders its active circle.
    }
  });

  addEventListener('pagereveal', () => {
    animation?.cancel();
    const activation = window.navigation.activation;
    let previous;
    try {
      previous = JSON.parse(sessionStorage.getItem(storageKey));
      sessionStorage.removeItem(storageKey);
    } catch {
      return;
    }
    if (motion.matches || !previous || !activation?.from ||
        activation.navigationType === 'reload' ||
        (activation.navigationType !== 'traverse' && !document.referrer) ||
        previous.entry !== activation.from.key || previous.url !== location.href ||
        !Number.isFinite(previous.x)) return;

    const target = getComputedStyle(indicator).transform;
    if (previous.x === new DOMMatrixReadOnly(target).m41) return;
    animation = indicator.animate(
      [{ transform: `translateX(${previous.x}px)` }, { transform: target }],
      { duration: 280, easing: 'cubic-bezier(.25,.1,.25,1)' }
    );
  });

  motion.addEventListener('change', () => {
    if (motion.matches) animation?.cancel();
  });
})();
