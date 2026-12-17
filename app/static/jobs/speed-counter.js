(() => {
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const counters = [...document.querySelectorAll('[data-counter]')];
  const running = new Set();
  const storageKey = 'srez-analytics-counters';
  const values = Object.fromEntries(counters.map(node => [node.dataset.counter, node.textContent.trim()]));
  const navigation = performance.getEntriesByType('navigation')[0]?.type;
  const remember = () => sessionStorage.setItem(storageKey, JSON.stringify(values));
  let previous = {};
  try {
    const referrer = document.referrer && new URL(document.referrer);
    if (navigation === 'navigate' && referrer.origin === location.origin && referrer.pathname === location.pathname) {
      previous = JSON.parse(sessionStorage.getItem(storageKey)) || {};
    }
    remember();
    addEventListener('pageshow', event => {
      if (event.persisted) {
        try { remember(); } catch { /* Storage can be disabled. */ }
      }
    });
  } catch {
    // The server-rendered values and first reveal also work without storage.
  }

  if (motion.matches || navigation === 'back_forward' || !window.IntersectionObserver || !Element.prototype.animate) return;

  function roll(node, from, to) {
    const value = node.querySelector('.counter-value');
    if (value.getClientRects().length !== 1) return;
    const overlay = document.createElement('span');
    overlay.className = 'counter-reels';
    overlay.setAttribute('aria-hidden', 'true');

    const strips = [];
    // Line up digits by place, independent of spaces, decimal comma and units.
    const prior = from?.split(',').map(part => part.match(/[0-9]/g) ?? []) ?? [];
    const integerLength = to.split(',')[0].match(/[0-9]/g)?.length ?? 0;
    let index = 0;
    for (const char of to) {
      if (!/[0-9]/.test(char)) {
        overlay.append(char);
        continue;
      }
      const before = index < integerLength
        ? prior[0]?.at(index - integerLength)
        : prior[1]?.[index - integerLength];
      index++;
      if (before === char) {
        overlay.append(char);
        continue;
      }
      const reel = document.createElement('span');
      reel.className = 'counter-window';
      const strip = document.createElement('span');
      const start = before === undefined ? (Number(char) + 4 + index % 4) % 10 : Number(before);
      const steps = 10 + (Number(char) - start + 10) % 10;
      for (let step = 0; step <= steps; step++) {
        const digit = document.createElement('span');
        digit.textContent = (start + step) % 10;
        strip.append(digit);
      }
      reel.append(strip);
      overlay.append(reel);
      strips.push([strip, steps]);
    }
    if (!strips.length) return;

    const animations = [];
    const finish = () => {
      running.delete(finish);
      overlay.remove();
      node.classList.remove('is-rolling');
      animations.forEach(animation => animation.cancel());
    };
    try {
      node.append(overlay);
      strips.forEach(([strip, steps], i) => {
        animations.push(strip.animate([
          { transform: 'translateY(0)', filter: 'blur(1.2px)' },
          { transform: `translateY(${-100 * steps / (steps + 1)}%)`, filter: 'blur(0)' },
        ], { duration: 790 + i % 4 * 45, easing: 'cubic-bezier(.14,.72,.24,1)', fill: 'forwards' }));
      });
      node.classList.add('is-rolling');
      running.add(finish);
      Promise.all(animations.map(animation => animation.finished)).then(finish, finish);
    } catch {
      finish();
    }
  }

  const observer = new IntersectionObserver(entries => {
    for (const { target, intersectionRatio } of entries) {
      if (intersectionRatio < .5) continue;
      observer.unobserve(target);
      const key = target.dataset.counter;
      if (!motion.matches) roll(target, previous[key], values[key]);
    }
  }, { threshold: .5 });
  counters.forEach(node => {
    const key = node.dataset.counter;
    if (values[key] !== previous[key] && /[0-9]/.test(values[key])) observer.observe(node);
  });

  const stop = () => {
    observer.disconnect();
    running.forEach(finish => finish());
  };
  motion.addEventListener('change', () => { if (motion.matches) stop(); });
  addEventListener('pagehide', stop);
})();
