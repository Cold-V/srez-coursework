(() => {
  if (!Element.prototype.animate) return;
  const motion = matchMedia('(prefers-reduced-motion: reduce)');

  document.querySelectorAll('.chart-details').forEach(details => {
    const summary = details.querySelector('summary');
    const body = details.querySelector('.chart-details-body');
    let animation;
    let opening;

    function finish() {
      animation.cancel();
      animation = null;
      details.open = opening;
    }

    summary.addEventListener('click', event => {
      if (event.defaultPrevented || motion.matches) return;
      event.preventDefault();

      const from = details.open ? body.getBoundingClientRect().height : 0;
      opening = animation ? !opening : !details.open;
      animation?.cancel();
      // Keep the native content visible until the closing motion finishes.
      details.open = true;
      const to = opening ? body.getBoundingClientRect().height : 0;
      animation = body.animate(
        { height: [`${from}px`, `${to}px`] },
        { duration: 250, easing: 'ease', fill: 'both' }
      );
      animation.onfinish = event => {
        if (event.target === animation) finish();
      };
    });

    motion.addEventListener?.('change', () => {
      if (motion.matches && animation) finish();
    });
  });
})();
