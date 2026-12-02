"use strict";

window.CardShred = (() => {
  const speeds = { simple: .74, standard: 1, immersive: 1.1 };
  const durations = { shred: 1080, pixel: 740, paper: 850, fade: 180, archive: 270 };
  const limit = (value, low = 0, high = 1) => Math.max(low, Math.min(high, value));
  const ease = value => { const t = limit(value); return t * t * (3 - 2 * t); };

  function makeStrips(width, height) {
    const count = Math.round(limit(width / 19, 18, 30));
    const weights = Array.from({ length: count }, () => .72 + Math.random() * .56);
    const total = weights.reduce((sum, weight) => sum + weight, 0);
    let position = 0;
    return weights.flatMap(weight => {
      const stripWidth = width * weight / total;
      const x = position;
      position += stripWidth;
      const split = [.28 + Math.random() * .12, .58 + Math.random() * .12, 1];
      return split.map((end, row) => {
        const top = row ? split[row - 1] : 0;
        const length = height * (end - top);
        return {
          x, y: height * top, width: stripWidth, height: length,
          birth: .2 + .37 * (1 - end) + Math.random() * .07,
          duration: .34 + Math.random() * .2,
          vx: (x / width - .5) * 108 + (Math.random() - .5) * 75,
          vy: 56 + Math.random() * 100,
          turn: (Math.random() - .5) * 2.1,
          swing: 3 + Math.random() * 11,
        };
      });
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

  function makeDust(texture, strips) {
    const { width, height } = texture;
    let data;
    try { data = texture.getContext("2d").getImageData(0, 0, width, height).data; } catch { return []; }
    const cores = navigator.hardwareConcurrency || 4;
    const count = cores < 4 ? 100 : cores < 8 ? 170 : 264;
    return Array.from({ length: count }, () => {
      const strip = strips[Math.floor(Math.random() * strips.length)];
      const x = limit(Math.floor(strip.x + Math.random() * strip.width), 0, width - 1);
      const y = limit(Math.floor(strip.y + Math.random() * strip.height), 0, height - 1);
      const index = (y * width + x) * 4;
      return {
        x, strip, color: `rgb(${data[index]},${data[index + 1]},${data[index + 2]})`, alpha: data[index + 3] / 255,
        birth: strip.birth + .14 + Math.random() * .21,
        duration: .16 + Math.random() * .29,
        vx: strip.vx + (Math.random() - .5) * 205,
        vy: strip.vy * .52 + Math.random() * 80,
        size: 1.15 + Math.random() * 2.4,
      };
    });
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
    const pieces = type === "shred" ? makeStrips(texture.width, texture.height)
      : type === "pixel" || type === "paper" ? makeTiles(texture.width, texture.height, type) : [];
    const dust = type === "shred" ? makeDust(texture, pieces) : [];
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

    function paintIntact(progress) {
      const travel = ease((progress - .14) / .48);
      const remaining = 1 - travel;
      if (remaining < .008) return;
      const lift = .02 * ease(progress / .135) * (1 - travel);
      const rise = 7 * ease(progress / .135) * (1 - travel);
      const sourceHeight = texture.height * remaining;
      context.drawImage(texture, 0, 0, texture.width, sourceHeight,
        sourceX - width * lift / 2, sourceY + height * travel - rise, width * (1 + lift), height * remaining * (1 + lift));
    }

    function paintPiece(piece, progress) {
      const age = progress - piece.birth;
      if (age < 0 && type !== "shred") {
        context.globalAlpha = 1;
        context.drawImage(texture, piece.x, piece.y, piece.width, piece.height,
          sourceX + piece.x * sx, sourceY + piece.y * sy, piece.width * sx, piece.height * sy);
        return;
      }
      if (age < 0 || age >= piece.duration) return;
      const life = age / piece.duration;
      const gravity = type === "pixel" ? 44 : 250;
      const ageTime = age * .98;
      const friction = ageTime / (1 + .85 * ageTime);
      const wave = Math.sin(ageTime * 14 + piece.x * .043) * piece.swing * life;
      const strip = type === "shred";
      const x = sourceX + (piece.x + piece.width / 2) * sx + piece.vx * friction + wave;
      const y = sourceY + (strip ? height : piece.y * sy) + piece.vy * ageTime + gravity * ageTime * ageTime;
      const shrink = 1 - .78 * ease((life - .39) / .61);
      const curl = strip ? .53 + .47 * Math.abs(Math.cos(ageTime * 14 + piece.x)) : 1;
      const w = Math.max(.55, piece.width * sx * shrink * curl);
      const h = Math.max(.65, piece.height * sy * shrink * (strip ? .35 + .65 * ease(ageTime / .09) : 1));
      context.save();
      context.translate(x, y);
      context.rotate(piece.turn * ageTime);
      context.globalAlpha = 1 - ease((life - .39) / .61);
      context.drawImage(texture, piece.x, piece.y, piece.width, piece.height, -w / 2, strip ? 0 : -h / 2, w, h);
      context.restore();
    }

    function paintDust(progress) {
      for (const fleck of dust) {
        const age = progress - fleck.birth;
        if (age < 0 || age >= fleck.duration || !fleck.alpha) continue;
        const life = age / fleck.duration;
        const x = sourceX + fleck.x * sx + fleck.strip.vx * .17 + fleck.vx * age;
        const y = sourceY + height + fleck.strip.vy * .13 + fleck.vy * age + 250 * age * age;
        context.fillStyle = fleck.color;
        context.globalAlpha = fleck.alpha * (1 - life);
        const size = Math.max(.43, fleck.size * (1 - life));
        context.fillRect(x, y, size, size * .72);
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
      } else {
        canvas.dataset.phase = progress < .14 ? "lift" : progress < .62 ? "cut" : "dissipate";
        if (type === "shred") paintIntact(progress);
        for (const piece of pieces) paintPiece(piece, progress);
        paintDust(progress);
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
