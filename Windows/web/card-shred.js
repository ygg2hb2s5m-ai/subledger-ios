"use strict";

window.CardShred = (() => {
  const speeds = { simple: .74, standard: 1, immersive: 1.1 };
  const durations = { shred: 1080, pixel: 740, paper: 850, fade: 180, archive: 270 };
  const shredStart = .02;
  const shredEnd = .74;
  const limit = (value, low = 0, high = 1) => Math.max(low, Math.min(high, value));
  const ease = value => { const t = limit(value); return t * t * (3 - 2 * t); };

  function shredEdge(width, sweep, y) {
    const unevenness = .64 * Math.sin(y * 67) + .36 * Math.sin(y * 193 + 1.7);
    const taper = Math.min(1, sweep * 22, (1 - sweep) * 22);
    return limit(width * (1 - sweep) + unevenness * taper * Math.min(5, width * .012), 0, width);
  }

  function makeShredFragments(texture) {
    const { width, height } = texture;
    let pixels = null;
    try { pixels = texture.getContext("2d").getImageData(0, 0, width, height).data; } catch { /* Use texture crops when readback is unavailable. */ }
    const cores = navigator.hardwareConcurrency || 4;
    const count = cores < 4 ? 270 : cores < 8 ? 380 : 520;
    return Array.from({ length: count }, (_, index) => {
      const column = (index + Math.random()) / count;
      const row = Math.random();
      const x = Math.floor(column * width), y = Math.floor(row * height);
      const pixel = (y * width + x) * 4;
      const birth = shredStart + (1 - column) * (shredEnd - shredStart) + Math.random() * .014;
      const textured = !pixels || Math.random() < .34;
      const size = (textured ? 2 : .9) + Math.random() * (textured ? 4 : 2.1);
      const sampleWidth = Math.min(7, width - x);
      const sampleHeight = Math.min(5, height - y);
      return {
        column, row, x, y, sampleWidth, sampleHeight, textured, size, birth,
        color: pixels ? `rgb(${pixels[pixel]},${pixels[pixel + 1]},${pixels[pixel + 2]})` : "",
        alpha: pixels ? pixels[pixel + 3] / 255 : 1,
        duration: Math.min(.12 + Math.random() * .16, .995 - birth),
        vx: 160 + Math.random() * 280,
        vy: (Math.random() - .47) * 151 + (row - .5) * 29,
        turn: (Math.random() - .5) * 12,
      };
    });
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

  function play(texture, bounds, { type = "shred", speed = "standard", reduced = false, onRelease, onFinish } = {}) {
    if (!texture?.width || !texture?.height || !bounds?.width || !bounds?.height || type === "none" || document.hidden) return null;
    if (reduced) type = "fade";
    const { width, height } = bounds;
    const fringe = type === "fade" ? 1 : Math.min(106, width * .23);
    const left = Math.max(0, bounds.left - fringe);
    const top = Math.max(0, bounds.top - fringe);
    const right = Math.min(innerWidth, bounds.right + fringe);
    const bottom = Math.min(innerHeight, bounds.bottom + (type === "fade" ? 1 : Math.max(fringe, height * .63)));
    if (left >= right || top >= bottom) return null;
    const ratio = Math.min(1.6, devicePixelRatio || 1);
    const canvas = document.createElement("canvas");
    canvas.className = "card-deletion-effect";
    canvas.dataset.effect = type;
    canvas.setAttribute("aria-hidden", "true");
    Object.assign(canvas.style, { left: `${left}px`, top: `${top}px`, width: `${right - left}px`, height: `${bottom - top}px` });
    canvas.width = Math.max(1, Math.round((right - left) * ratio));
    canvas.height = Math.max(1, Math.round((bottom - top) * ratio));
    const context = canvas.getContext("2d");
    if (!context) return null;
    context.scale(ratio, ratio);
    document.body.append(canvas);

    const sourceX = bounds.left - left, sourceY = bounds.top - top;
    const sx = width / texture.width, sy = height / texture.height;
    const pieces = type === "pixel" || type === "paper" ? makeTiles(texture.width, texture.height, type) : [];
    const fragments = type === "shred" ? makeShredFragments(texture) : [];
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
      canvas.remove();
      release();
      onFinish?.();
    }

    function checkVisibility() {
      if (document.hidden) stop();
    }

    function paintIntact(sweep) {
      if (sweep >= 1) return;
      context.save();
      if (sweep > 0) {
        context.beginPath();
        context.moveTo(sourceX, sourceY);
        for (let y = 0; y < height; y += 5) {
          context.lineTo(sourceX + shredEdge(width, sweep, y / height), sourceY + y);
        }
        context.lineTo(sourceX + shredEdge(width, sweep, 1), sourceY + height);
        context.lineTo(sourceX, sourceY + height);
        context.closePath();
        context.clip();
      }
      context.drawImage(texture, sourceX, sourceY, width, height);
      context.restore();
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

    function paintFragments(progress, sweep) {
      for (const fragment of fragments) {
        const age = progress - fragment.birth;
        if (age < 0 || age >= fragment.duration || !fragment.alpha) continue;
        const localX = fragment.column * width;
        if (localX < shredEdge(width, sweep, fragment.row)) continue;
        const life = age / fragment.duration;
        const drift = age / (1 + 3.3 * age);
        const x = sourceX + localX + fragment.vx * drift;
        const y = sourceY + fragment.row * height + fragment.vy * drift + 67 * age * age;
        const size = Math.max(.45, fragment.size * (1 - .76 * ease(life)));
        context.globalAlpha = fragment.alpha * (1 - ease((life - .17) / .83));
        if (fragment.textured) {
          context.save();
          context.translate(x, y);
          context.rotate(fragment.turn * age);
          context.beginPath();
          context.moveTo(-size * .5, -size * .12);
          context.lineTo(size * .04, -size * .33);
          context.lineTo(size * .5, -size * .21);
          context.lineTo(size * .34, size * .19);
          context.lineTo(-size * .23, size * .33);
          context.closePath();
          context.clip();
          context.drawImage(texture, fragment.x, fragment.y, fragment.sampleWidth, fragment.sampleHeight,
            -size / 2, -size * .33, size, size * .66);
          context.restore();
        } else {
          context.fillStyle = fragment.color;
          context.fillRect(x, y, size, size * .78);
        }
      }
      context.globalAlpha = 1;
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
        const sweep = limit((progress - shredStart) / (shredEnd - shredStart));
        canvas.dataset.phase = progress < shredStart ? "lift" : sweep < 1 ? "cut" : "dissipate";
        paintIntact(sweep);
        paintFragments(progress, sweep);
        if (sweep >= 1) release();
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
