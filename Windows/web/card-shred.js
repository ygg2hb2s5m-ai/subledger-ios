"use strict";

window.CardShred = (() => {
  const speeds = { simple: .74, standard: 1, immersive: 1.1 };
  const durations = { shred: 2600, pixel: 740, paper: 850, fade: 180, archive: 270 };
  const focusEnd = .13;
  const erosionStart = .25;
  const erosionEnd = .70;
  const releasePoint = .74;
  const revealStart = .77;
  const edgeMargin = .14;
  const edgeWidth = .15;
  const limit = (value, low = 0, high = 1) => Math.max(low, Math.min(high, value));
  const ease = value => { const t = limit(value); return t * t * (3 - 2 * t); };

  function makeErosionMask(texture) {
    const surface = document.createElement("canvas");
    surface.width = Math.min(336, texture.width);
    surface.height = Math.max(1, Math.round(texture.height * surface.width / texture.width));
    const context = surface.getContext("2d");
    if (!context) return null;
    const { width, height } = surface;
    const mask = context.createImageData(width, height);
    mask.data.fill(255);
    const threshold = new Float32Array(width * height);
    for (let y = 0, index = 0; y < height; y++) {
      const row = (y + .5) / height;
      for (let x = 0; x < width; x++, index++) {
        const column = (x + .5) / width;
        const ripples = .023 * Math.sin(row * 18 + column * 7) + .013 * Math.sin(row * 61 - column * 19);
        threshold[index] = column + ripples + (Math.random() - .5) * .066;
      }
    }
    return {
      surface,
      value(column, row) {
        return threshold[Math.floor(row * height) * width + Math.floor(column * width)];
      },
      paint(sweep) {
        const edge = -edgeMargin + (1 + edgeMargin * 2) * sweep;
        for (let i = 0, alpha = 3; i < threshold.length; i++, alpha += 4) {
          mask.data[alpha] = Math.round(255 * ease((threshold[i] - edge) / edgeWidth + .5));
        }
        context.putImageData(mask, 0, 0);
      },
    };
  }

  function makeGrains(texture, mask) {
    const { width, height } = texture;
    let pixels = null;
    try { pixels = texture.getContext("2d").getImageData(0, 0, width, height).data; } catch { /* Retain source color with direct texture samples. */ }
    const cores = navigator.hardwareConcurrency || 4;
    const count = !pixels ? 950 : cores < 4 ? 3400 : cores < 8 ? 6200 : 9000;
    const columns = Math.ceil(Math.sqrt(count * width / height));
    const rows = Math.ceil(count / columns);
    return Array.from({ length: columns * rows }, (_, index) => {
      const column = ((index % columns) + Math.random()) / columns;
      const row = (Math.floor(index / columns) + Math.random()) / rows;
      const x = Math.floor(column * width), y = Math.floor(row * height);
      const offset = (y * width + x) * 4;
      const crossed = (mask.value(column, row) + edgeMargin) / (1 + 2 * edgeMargin);
      const birth = erosionStart + limit(crossed + (Math.random() - .55) * .067) * (erosionEnd - erosionStart);
      return {
        column, row, x, y, birth,
        life: .23 + Math.random() * .24,
        size: .63 + Math.random() ** 1.65 * 1.22,
        dx: -.065 - Math.random() * .155,
        dy: (Math.random() - .5) * .145,
        color: pixels ? `rgb(${pixels[offset]},${pixels[offset + 1]},${pixels[offset + 2]})` : null,
        alpha: (.40 + Math.random() * .56) * (pixels ? pixels[offset + 3] / 255 : 1),
      };
    });
  }

  function effectBounds(bounds, deckBounds, type) {
    const fringe = type === "fade" ? 1 : Math.min(106, bounds.width * .23);
    const panel = type === "shred" && deckBounds ? deckBounds : {
      left: bounds.left - fringe, top: bounds.top - fringe,
      right: bounds.right + fringe, bottom: bounds.bottom + (type === "fade" ? 1 : Math.max(fringe, bounds.height * .63)),
    };
    return {
      left: Math.max(0, panel.left), top: Math.max(0, panel.top),
      right: Math.min(innerWidth, panel.right), bottom: Math.min(innerHeight, panel.bottom),
    };
  }

  function makeTiles(width, height, type) {
    const tileWidth = type === "pixel" ? Math.max(5, width / 31) : Math.max(16, width / 15);
    const tileHeight = type === "pixel" ? tileWidth : tileWidth * .8;
    const tiles = [];
    for (let y = 0; y < height; y += tileHeight) {
      for (let x = 0; x < width; x += tileWidth) {
        tiles.push({
          x, y, width: Math.min(tileWidth, width - x), height: Math.min(tileHeight, height - y),
          birth: .05 + .33 * (1 - y / height) + Math.random() * .22,
          duration: .25 + Math.random() * .31,
          vx: (Math.random() - .5) * (type === "pixel" ? 240 : 190),
          vy: type === "pixel" ? (Math.random() - .45) * 156 : 38 + Math.random() * 140,
          turn: type === "pixel" ? 0 : (Math.random() - .5) * 3.4,
          swing: type === "pixel" ? 0 : Math.random() * 9,
        });
      }
    }
    return tiles;
  }

  function play(texture, bounds, { type = "shred", speed = "standard", reduced = false, deckBounds, onRelease, onFinish } = {}) {
    if (!texture?.width || !texture?.height || !bounds?.width || !bounds?.height || type === "none" || document.hidden) return null;
    if (reduced) type = "fade";
    const { width, height } = bounds;
    const { left, top, right, bottom } = effectBounds(bounds, deckBounds, type);
    if (left >= right || top >= bottom) return null;
    const panelWidth = right - left, panelHeight = bottom - top;
    const ratio = Math.min(type === "shred" ? 1.35 : 1.6, devicePixelRatio || 1);
    const canvas = document.createElement("canvas");
    canvas.className = "card-deletion-effect";
    canvas.dataset.effect = type;
    canvas.setAttribute("aria-hidden", "true");
    const box = { left: `${left}px`, top: `${top}px`, width: `${panelWidth}px`, height: `${panelHeight}px` };
    Object.assign(canvas.style, box);
    canvas.width = Math.max(1, Math.round(panelWidth * ratio));
    canvas.height = Math.max(1, Math.round(panelHeight * ratio));
    const context = canvas.getContext("2d");
    if (!context) return null;
    context.scale(ratio, ratio);

    const mask = type === "shred" ? makeErosionMask(texture) : null;
    if (type === "shred" && !mask) return play(texture, bounds, { type: "fade", speed, onRelease, onFinish });
    const backdrop = mask ? document.createElement("div") : null;
    if (backdrop) {
      backdrop.className = "card-deletion-backdrop";
      backdrop.setAttribute("aria-hidden", "true");
      Object.assign(backdrop.style, box);
      document.body.append(backdrop);
    }
    document.body.append(canvas);

    const sourceX = bounds.left - left, sourceY = bounds.top - top;
    const sx = width / texture.width, sy = height / texture.height;
    const pieces = type === "pixel" || type === "paper" ? makeTiles(texture.width, texture.height, type) : [];
    const grains = mask ? makeGrains(texture, mask) : [];
    const focusScale = Math.min(.70, (panelWidth - 16) / width, (panelHeight - 16) / height);
    const duration = (durations[type] || durations.shred) * (type === "fade" ? 1 : (speeds[speed] || 1));
    let frame = 0, start = null, released = false, finished = false;

    function release() {
      if (released) return;
      released = true;
      onRelease?.();
    }

    function stop() {
      if (finished) return;
      finished = true;
      cancelAnimationFrame(frame);
      document.removeEventListener("visibilitychange", checkVisibility);
      window.removeEventListener("resize", stop);
      backdrop?.remove();
      canvas.remove();
      release();
      onFinish?.();
    }

    function checkVisibility() {
      if (document.hidden) stop();
    }

    function focusFrame(progress) {
      const change = ease(progress / focusEnd);
      const scale = 1 + (Math.max(.06, focusScale) - 1) * change;
      const w = width * scale, h = height * scale;
      return {
        x: sourceX + ((panelWidth - w) / 2 - sourceX) * change,
        y: sourceY + ((panelHeight - h) / 2 - sourceY) * change,
        width: w, height: h,
      };
    }

    function paintDissolve(progress) {
      canvas.dataset.phase = progress < erosionStart ? "focus" : progress < erosionEnd ? "cut" : progress < revealStart ? "dissipate" : "reveal";
      backdrop.style.opacity = String(ease(progress / focusEnd) * (1 - ease((progress - revealStart) / (1 - revealStart))));
      const card = focusFrame(progress);
      if (progress < erosionEnd) {
        context.drawImage(texture, card.x, card.y, card.width, card.height);
        if (progress > erosionStart) {
          mask.paint((progress - erosionStart) / (erosionEnd - erosionStart));
          context.globalCompositeOperation = "destination-in";
          context.drawImage(mask.surface, card.x, card.y, card.width, card.height);
          context.globalCompositeOperation = "source-over";
        }
      }
      if (progress >= erosionStart && progress < .98) {
        const tail = 1 - ease((progress - .78) / .20);
        for (const grain of grains) {
          const age = progress - grain.birth;
          if (!grain.alpha || age < 0 || age >= grain.life) continue;
          const life = age / grain.life;
          const movement = life * (1.65 - .65 * life);
          const x = card.x + card.width * (grain.column + grain.dx * movement);
          const y = card.y + card.height * (grain.row + grain.dy * movement);
          const size = Math.max(.42, grain.size * (1 - life * .49));
          context.globalAlpha = grain.alpha * tail * (1 - ease((life - .18) / .82));
          if (grain.color) {
            context.fillStyle = grain.color;
            context.fillRect(x, y, size, size * .82);
          } else {
            context.drawImage(texture, grain.x, grain.y, 1, 1, x, y, size, size * .82);
          }
        }
      }
      context.globalAlpha = 1;
      if (progress >= releasePoint) release();
    }

    function paintPiece(piece, progress) {
      const age = progress - piece.birth;
      if (age < 0) {
        context.globalAlpha = 1;
        context.drawImage(texture, piece.x, piece.y, piece.width, piece.height,
          sourceX + piece.x * sx, sourceY + piece.y * sy, piece.width * sx, piece.height * sy);
        return;
      }
      if (age >= piece.duration) return;
      const life = age / piece.duration;
      const gravity = type === "pixel" ? 44 : 250;
      const ageTime = age * .98;
      const friction = ageTime / (1 + .85 * ageTime);
      const wave = Math.sin(ageTime * 14 + piece.x * .043) * piece.swing * life;
      const x = sourceX + (piece.x + piece.width / 2) * sx + piece.vx * friction + wave;
      const y = sourceY + piece.y * sy + piece.vy * ageTime + gravity * ageTime * ageTime;
      const shrink = 1 - .78 * ease((life - .39) / .61);
      const w = Math.max(.55, piece.width * sx * shrink);
      const h = Math.max(.65, piece.height * sy * shrink);
      context.save();
      context.translate(x, y);
      context.rotate(piece.turn * ageTime);
      context.globalAlpha = 1 - ease((life - .39) / .61);
      context.drawImage(texture, piece.x, piece.y, piece.width, piece.height, -w / 2, -h / 2, w, h);
      context.restore();
    }

    function draw(now) {
      if (start === null) start = now;
      const progress = limit((now - start) / duration);
      if (progress >= 1) {
        stop();
        return;
      }
      context.globalAlpha = 1;
      context.clearRect(0, 0, canvas.width / ratio, canvas.height / ratio);
      if (type === "fade" || type === "archive") {
        const archive = type === "archive";
        const change = ease(progress);
        canvas.dataset.phase = archive ? "archive" : "fade";
        context.globalAlpha = 1 - change;
        const scale = archive ? 1 - .12 * change : 1;
        context.drawImage(texture, sourceX + width * (1 - scale) / 2 + (archive ? 45 * change : 0),
          sourceY + height * (1 - scale) / 2, width * scale, height * scale);
        if (progress >= .34) release();
      } else if (type === "shred") {
        paintDissolve(progress);
      } else {
        canvas.dataset.phase = progress < .14 ? "lift" : progress < .62 ? "cut" : "dissipate";
        for (const piece of pieces) paintPiece(piece, progress);
        if (progress >= .62) release();
      }
      if (!finished) frame = requestAnimationFrame(draw);
    }

    document.addEventListener("visibilitychange", checkVisibility);
    window.addEventListener("resize", stop, { once: true });
    draw(performance.now());
    return stop;
  }

  function prepareSound() {
    const Audio = window.AudioContext || window.webkitAudioContext;
    if (!Audio) return null;
    let audio;
    try { audio = new Audio(); } catch { return null; }
    audio.resume().catch(() => {});
    const dispose = () => { if (audio.state !== "closed") audio.close().catch(() => {}); };
    return {
      dispose,
      play() {
        if (audio.state !== "running") return dispose();
        const seconds = .22;
        const buffer = audio.createBuffer(1, Math.round(audio.sampleRate * seconds), audio.sampleRate);
        const samples = buffer.getChannelData(0);
        for (let i = 0; i < samples.length; i++) {
          samples[i] = (Math.random() * 2 - 1) * (.6 + .4 * Math.sin(i / audio.sampleRate * 430));
        }
        const noise = audio.createBufferSource();
        noise.buffer = buffer;
        const paper = audio.createBiquadFilter();
        paper.type = "bandpass";
        paper.frequency.value = 1200;
        const volume = audio.createGain();
        const at = audio.currentTime;
        volume.gain.setValueAtTime(.001, at);
        volume.gain.exponentialRampToValueAtTime(.095, at + .035);
        volume.gain.exponentialRampToValueAtTime(.001, at + seconds);
        noise.connect(paper).connect(volume).connect(audio.destination);
        noise.onended = dispose;
        noise.start();
      },
    };
  }

  return { play, prepareSound };
})();
