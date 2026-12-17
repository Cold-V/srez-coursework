(() => {
  const canvas = document.getElementById('ascii-background');
  const context = canvas.getContext('2d');
  if (!context) return;

  // Visual reference: https://www.reactbits.dev/backgrounds/letter-glitch
  const settings = {
    glitchColors: ['#ffffff'],
    glitchAmount: 0.7,
    speed: 0.55,
    flow: 0.3,
    // clickEffect: 'none': only pointer movement is observed.
    fontSize: 8,
    density: 0.57,
    baseOpacity: 0.39,
    // smooth: false: glyphs and flashes switch immediately.
    edgeFade: 0.27,
    cursorRadius: 80,
    fontFamily: "'Geist Mono', ui-monospace, monospace",
  };
  const glyphs = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%&*+-=/?[]{}:;<>.';
  const font = `${settings.fontSize}px ${settings.fontFamily}`;
  const cellWidth = 10;
  const cellHeight = 13;
  const interval = 80;
  const maxDpr = 2;
  const maxPixels = 3_200_000;
  const root = document.documentElement;
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  const lifetime = new AbortController();
  const listener = { signal: lifetime.signal };
  const randomIndex = length => Math.floor(Math.random() * length);
  const fade = value => {
    const position = Math.min(1, value);
    return position * position * (3 - 2 * position);
  };
  const cells = [];
  const pointer = { x: 0, y: 0, targetX: 0, targetY: 0, inside: false, presence: 0 };
  let timer;
  let suspended = false;
  let viewport;
  let theme;
  let time = 0;
  let changeCarry = 0;
  let flashCarry = 0;

  const render = (full = false) => {
    const dark = theme === 'dark';
    const animate = !reducedMotion.matches;
    const presence = animate ? pointer.presence : 0;
    context.fillStyle = dark ? settings.glitchColors[0] : '#344457';

    for (const cell of cells) {
      const wave = 1 + settings.flow * Math.sin(cell.phase + time);
      let alpha = cell.rest * wave;
      if (presence && cell.rest) {
        const dx = (cell.x - pointer.x) / settings.cursorRadius;
        const dy = (cell.y - pointer.y) / settings.cursorRadius;
        const influence = Math.max(0, 1 - dx * dx - dy * dy);
        alpha += (settings.baseOpacity - alpha) * influence ** 2 * presence;
      }
      if (animate && cell.flashUntil > time) {
        alpha = Math.max(alpha, cell.flash);
      }
      // Quantized opacity avoids repainting cells whose intensity barely moved.
      const level = Math.round(alpha * cell.mask * (dark ? 1 : .78) * 48);
      if (!full && level === cell.level && (!level || cell.glyph === cell.painted)) continue;
      if (!full && cell.level) context.clearRect(cell.left, cell.top, cellWidth, cellHeight);
      cell.level = level;
      cell.painted = cell.glyph;
      if (!level) continue;
      context.globalAlpha = level / 48;
      context.fillText(glyphs[cell.glyph], cell.x, cell.y);
    }
  };

  const refresh = (force = false) => {
    if (suspended) return;
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    if (!width || !height) return;
    const scale = Math.min(devicePixelRatio || 1, maxDpr, Math.sqrt(maxPixels / (width * height)));
    const size = `${width}:${height}:${scale}`;
    const nextTheme = root.dataset.theme;
    if (!force && size === viewport && nextTheme === theme) return;

    if (size !== viewport) {
      viewport = size;
      canvas.width = Math.max(1, Math.floor(width * scale));
      canvas.height = Math.max(1, Math.floor(height * scale));
      context.setTransform(canvas.width / width, 0, 0, canvas.height / height, 0, 0);
      cells.length = 0;
      const edge = Math.min(width, height) * settings.edgeFade;
      const waveSize = Math.max(width, height) * .32;
      for (let top = 0; top < height; top += cellHeight) {
        for (let left = 0; left < width; left += cellWidth) {
          const x = left + cellWidth / 2;
          const y = top + cellHeight / 2;
          cells.push({
            left, top, x, y,
            mask: fade(Math.max(0, Math.min(x, width - x)) / edge) *
                  fade(Math.max(0, Math.min(y, height - y)) / edge),
            phase: (x - y * .7) / waveSize * Math.PI,
            glyph: randomIndex(glyphs.length),
            rest: Math.random() < settings.density ? settings.baseOpacity * (.15 + Math.random() * .52) : 0,
            flashUntil: 0,
          });
        }
      }
    }
    theme = nextTheme;
    context.font = font;
    context.textAlign = 'center';
    context.textBaseline = 'middle';
    context.clearRect(0, 0, width, height);
    render(true);
  };

  const changeGlyph = () => {
    const cell = cells[randomIndex(cells.length)];
    const next = randomIndex(glyphs.length - 1);
    cell.glyph = next < cell.glyph ? next : next + 1;
    return cell;
  };

  const update = () => {
    const elapsed = interval / 1000 * settings.speed;
    time += elapsed;
    changeCarry += cells.length * .20 * elapsed;
    flashCarry += cells.length * .10 * settings.glitchAmount ** 1.6 * elapsed;
    for (; changeCarry >= 1; changeCarry--) changeGlyph();
    for (; flashCarry >= 1; flashCarry--) {
      const cell = changeGlyph();
      cell.flashUntil = time + .04 + Math.random() * .26;
      cell.flash = .45 + Math.random() * .45;
    }

    pointer.x += (pointer.targetX - pointer.x) * .65;
    pointer.y += (pointer.targetY - pointer.y) * .65;
    pointer.presence += (Number(pointer.inside) - pointer.presence) * .35;
    if (!pointer.inside && pointer.presence < .01) pointer.presence = 0;
    render();
  };

  const stop = () => clearInterval(timer);
  const sync = () => {
    stop();
    refresh();
    if (!suspended && !document.hidden && !reducedMotion.matches) timer = setInterval(update, interval);
  };
  const refreshViewport = () => refresh();
  const leave = () => { pointer.inside = false; };
  const resizeObserver = new ResizeObserver(refreshViewport);
  const themeObserver = new MutationObserver(refreshViewport);
  resizeObserver.observe(canvas);
  themeObserver.observe(root, { attributes: true, attributeFilter: ['data-theme'] });
  document.addEventListener('visibilitychange', sync, listener);
  reducedMotion.addEventListener('change', () => {
    if (reducedMotion.matches) refresh(true);
    sync();
  }, listener);
  window.addEventListener('resize', refreshViewport, listener);
  window.addEventListener('pointermove', event => {
    if (event.pointerType === 'touch') return;
    pointer.targetX = event.clientX;
    pointer.targetY = event.clientY;
    if (!pointer.presence) {
      pointer.x = pointer.targetX;
      pointer.y = pointer.targetY;
    }
    pointer.inside = true;
  }, { ...listener, passive: true });
  root.addEventListener('pointerleave', leave, listener);
  window.addEventListener('blur', leave, listener);
  window.addEventListener('pagehide', event => {
    suspended = true;
    stop();
    leave();
    if (event.persisted) return;
    lifetime.abort();
    resizeObserver.disconnect();
    themeObserver.disconnect();
    cells.length = 0;
    canvas.width = canvas.height = 0;
  }, listener);
  window.addEventListener('pageshow', event => {
    if (!event.persisted) return;
    suspended = false;
    sync();
  }, listener);

  sync();
  document.fonts.load(font, glyphs).then(() => refresh(true)).catch(() => {});
})();
