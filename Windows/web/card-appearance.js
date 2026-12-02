(() => {
  "use strict";

  const groups = [
    { id: "solid", name: "纯色" }, { id: "landscape", name: "风景" },
    { id: "abstract", name: "抽象" }, { id: "metal", name: "金属" },
    { id: "tech", name: "科技" }, { id: "texture", name: "纹理" },
    { id: "gradient", name: "渐变" }, { id: "dynamic", name: "动态" },
  ];

  // Each material is drawn locally from this palette and a repeatable seed.
  const catalog = {
    solid: [
      ["obsidian", "深黑", "#191a1e", "#191a1e", "#bcc4dd"],
      ["graphite", "石墨灰", "#333a43", "#333a43", "#c6d4dd"],
      ["ivory", "象牙白", "#f2e8d8", "#f2e8d8", "#897356", "dark"],
      ["deep-sea", "深海蓝", "#162d4a", "#162d4a", "#a7c8f0"],
      ["forest-green", "墨绿色", "#233f35", "#233f35", "#a9dbc4"],
      ["wine", "酒红", "#512e40", "#512e40", "#efc1d2"],
      ["clay", "陶土", "#ceb59f", "#ceb59f", "#775043", "dark"],
    ],
    landscape: [
      ["alpine", "雪线", "#243448", "#162238", "#a9c5da"],
      ["tideline", "潮汐", "#145160", "#142b4d", "#91d3d4"],
      ["cedar-dusk", "杉林暮色", "#304e40", "#172a27", "#a9c49c"],
      ["dune", "远沙", "#633e38", "#3c2832", "#f2ba90"],
      ["polar-sky", "极地夜空", "#272a52", "#14243b", "#79d6be"],
      ["sunset", "暮日", "#643c48", "#302c4b", "#fcc194"],
      ["cloud-bank", "云海", "#e3e4e9", "#aebfd1", "#ffffff", "dark"],
    ],
    abstract: [
      ["liquid", "液态光谱", "#463366", "#1e3051", "#baa9db"],
      ["geometry", "几何切面", "#3a455e", "#232c3d", "#9ab0c4"],
      ["ink", "墨迹", "#2e3037", "#191c23", "#a0b7b2"],
      ["prism", "棱镜", "#423d59", "#233e50", "#e9a9b8"],
      ["ripple", "余波", "#1e4d51", "#1f343b", "#93cdc5"],
      ["folded", "折叠色域", "#674550", "#382d44", "#d8afaa"],
      ["orbit", "轨道", "#30364b", "#282733", "#c8b4d8"],
    ],
    metal: [
      ["titanium", "钛金属", "#424f58", "#27323d", "#cfd5d3"],
      ["satin-silver", "磨砂银", "#ebeff0", "#aebbc4", "#ffffff", "dark"],
      ["brushed-steel", "拉丝钢", "#4d556d", "#292e40", "#dde3ec"],
      ["champagne", "香槟金", "#e3c6a2", "#b49d7d", "#fff4dc", "dark"],
      ["black-alloy", "黑色合金", "#383b45", "#1a1d26", "#9fa3b5"],
      ["bronze", "暖铜", "#644539", "#342c2c", "#e9b691"],
    ],
    tech: [
      ["starfield", "星尘", "#222b48", "#171d32", "#dae1ed"],
      ["fiber", "光纤", "#2a4857", "#182d41", "#8de0d5"],
      ["grid", "远景网格", "#343a56", "#232538", "#a8bce3"],
      ["pulse", "脉冲", "#534062", "#252742", "#fab5bb"],
      ["particles", "微光粒子", "#1f4548", "#1d3138", "#badad6"],
    ],
    texture: [
      ["marble", "大理石", "#e6e6df", "#bcc6c3", "#657778", "dark"],
      ["leather", "皮纹", "#5b4339", "#322a2b", "#c79e7f"],
      ["silk", "丝绸", "#54475e", "#352c47", "#d6b6d6"],
      ["frosted", "磨砂玻璃", "#dfe8e9", "#afc7cf", "#ffffff", "dark"],
      ["carbon", "碳纤维", "#333740", "#20242b", "#96a1ad"],
      ["paper", "细颗粒纸", "#eee3ce", "#d6c1a2", "#9d795a", "dark"],
    ],
    gradient: [
      ["ocean", "海洋渐变", "#1d5364", "#243b5f", "#8fc6df"],
      ["dawn", "晨曦渐变", "#f0c8ab", "#bfafc8", "#fee3c7", "dark"],
      ["night", "暗夜渐变", "#34304a", "#1b253c", "#beb4ea"],
      ["iridescent", "虹彩渐变", "#58647f", "#3d334f", "#dca9d6"],
      ["aurora", "极光渐变", "#356368", "#26324e", "#a5dac8"],
      ["ember", "余烬渐变", "#674533", "#4b3243", "#e9ae8c"],
    ],
    dynamic: [
      ["flow-motion", "流体微动", "#42395e", "#25354e", "#c8a3dd"],
      ["metal-motion", "钛光流转", "#46505d", "#242c3b", "#d3daeb"],
      ["aurora-motion", "浮动极光", "#294658", "#1c2946", "#88ddc2"],
      ["stars-motion", "星尘漂移", "#293658", "#1a213a", "#e3e6ef"],
      ["prism-motion", "虹彩折射", "#534461", "#2b3c56", "#e6b4c7"],
      ["horizon-motion", "浮光地平线", "#604355", "#302d4a", "#f0bf9b"],
      ["wave-motion", "缓慢浪涌", "#295864", "#1e374e", "#acd7da"],
      ["grid-motion", "远景网格微动", "#393c59", "#24253a", "#bac7ea"],
    ],
  };

  const effectsBase = {
    "flow-motion": "liquid", "metal-motion": "brushed-steel", "aurora-motion": "polar-sky", "stars-motion": "starfield",
    "prism-motion": "prism", "horizon-motion": "tideline", "wave-motion": "silk", "grid-motion": "grid",
  };
  const presets = groups.flatMap(({ id: group }) => catalog[group].map(([id, name, from, to, accent, tone = "light"]) =>
    Object.freeze({ id, name, group, from, to, accent, tone, animated: group === "dynamic" })));
  const byID = new Map(presets.map(preset => [preset.id, preset]));
  const width = 512;
  const height = Math.round(width / 1.586);
  const bytesLimit = 160 * 1024;
  const maxImageSide = 1280;
  const TAU = Math.PI * 2;
  const art = new Map();
  const thumbnails = new Map();
  const photos = new Map();

  function canvas(w = width, h = height) {
    const surface = document.createElement("canvas");
    surface.width = w;
    surface.height = h;
    return surface;
  }

  function rgba(hex, alpha) {
    const rgb = Number.parseInt(hex.slice(1), 16);
    return `rgba(${(rgb >> 16) & 255}, ${(rgb >> 8) & 255}, ${rgb & 255}, ${alpha})`;
  }

  function random(seed) {
    let state = 2166136261;
    for (const char of seed) state = Math.imul(state ^ char.charCodeAt(0), 16777619);
    return () => {
      state ^= state << 13;
      state ^= state >>> 17;
      state ^= state << 5;
      return (state >>> 0) / 4294967296;
    };
  }

  function fillGradient(context, preset) {
    const gradient = context.createLinearGradient(0, 0, width * .93, height);
    gradient.addColorStop(0, preset.from);
    gradient.addColorStop(.52, preset.from);
    gradient.addColorStop(1, preset.to);
    context.fillStyle = gradient;
    context.fillRect(0, 0, width, height);
  }

  function haze(context, x, y, radius, color, opacity) {
    const gradient = context.createRadialGradient(x, y, 0, x, y, radius);
    gradient.addColorStop(0, rgba(color, opacity));
    gradient.addColorStop(.42, rgba(color, opacity * .61));
    gradient.addColorStop(1, rgba(color, 0));
    context.fillStyle = gradient;
    context.fillRect(x - radius, y - radius, radius * 2, radius * 2);
  }

  function fillPath(context, shade, path) {
    context.beginPath();
    path();
    context.fillStyle = shade;
    context.fill();
  }

  function strokePath(context, shade, thickness, path) {
    context.beginPath();
    path();
    context.strokeStyle = shade;
    context.lineWidth = thickness;
    context.stroke();
  }

  function contour(context, y, rise, phase, amplitude) {
    context.moveTo(-16, y);
    for (let x = 0; x <= width + 16; x += 8) {
      const wave = Math.sin(x / width * 5.4 + phase) + .45 * Math.sin(x / width * 8.3 - phase);
      context.lineTo(x, y - x / width * rise + wave * amplitude);
    }
  }

  function softGrain(context, seed, strength = .05) {
    const rng = random(seed);
    const tile = canvas(96, 96);
    const sample = tile.getContext("2d");
    const noise = sample.createImageData(96, 96);
    for (let i = 0; i < noise.data.length; i += 4) {
      const tone = rng() < .51 ? 0 : 255;
      noise.data[i] = noise.data[i + 1] = noise.data[i + 2] = tone;
      noise.data[i + 3] = Math.floor(rng() * 255 * strength);
    }
    sample.putImageData(noise, 0, 0);
    context.fillStyle = context.createPattern(tile, "repeat");
    context.fillRect(0, 0, width, height);
  }

  function landscape(context, preset, motif) {
    const { accent, to } = preset;
    const rng = random(preset.id);
    const horizon = height * .57;
    haze(context, width * .74, horizon, height * .67, accent, .35);
    if (motif === "polar-sky") {
      ribbons(context, accent, 206, 7, .1, -.5);
      stars(context, preset, 32, .42);
    } else if (motif === "alpine") {
      const peaks = [[.11, .74], [.34, .64], [.55, .29], [.66, .56], [.74, .39], [.88, .52], [1, .46]];
      fillPath(context, rgba(accent, .42), () => {
        context.moveTo(0, height * .79);
        for (const [x, y] of peaks) context.lineTo(x * width, y * height);
        context.lineTo(width, height);
        context.lineTo(0, height);
      });
      for (const [x, y] of peaks.slice(2, 6)) {
        fillPath(context, rgba(accent, .34), () => {
          context.moveTo((x - .075) * width, (y + .15) * height);
          context.lineTo(x * width, y * height);
          context.lineTo((x + .031) * width, (y + .086) * height);
          context.lineTo((x - .018) * width, (y + .065) * height);
        });
      }
    } else if (motif === "sunset") {
      haze(context, width * .72, height * .52, 123, accent, .5);
      fillPath(context, rgba(accent, .65), () => context.arc(width * .72, height * .52, 30, 0, TAU));
    } else if (motif === "cloud-bank") {
      for (let i = 0; i < 13; i++) {
        haze(context, width * (.38 + rng() * .74), height * (.4 + rng() * .32), 35 + rng() * 58, accent, .18);
      }
    } else if (motif === "cedar-dusk") {
      haze(context, width * .76, height * .46, 126, accent, .32);
      for (let i = 0; i < 45; i++) {
        const x = i * width / 43;
        const y = horizon + rng() * 45 + Math.sin(i * .19) * 28;
        const tree = 12 + rng() * 45;
        fillPath(context, rgba(to, .56 + rng() * .35), () => {
          context.moveTo(x - tree * .24, y + tree);
          context.lineTo(x, y);
          context.lineTo(x + tree * .3, y + tree);
        });
      }
    }
    for (let i = 0; i < 4; i++) {
      const line = horizon + i * 27 + (motif === "alpine" ? 53 : 0);
      const ocean = motif === "tideline";
      const elevation = motif === "dune" ? 38 : ocean ? 12 : 26;
      const phase = i * 1.1 + rng() * 1.5;
      const amplitude = ocean ? 8 : (motif === "dune" ? 27 : 14);
      fillPath(context, rgba(to, .22 + i * .11), () => {
        contour(context, line, elevation, phase, amplitude);
        context.lineTo(width + 20, height);
        context.lineTo(-20, height);
      });
      strokePath(context, rgba(accent, ocean ? .26 : .13), ocean ? 1.1 : .8,
        () => contour(context, line, elevation, phase, amplitude));
    }
  }

  function stars(context, preset, count, opacity) {
    const rng = random(`${preset.id}-stars`);
    for (let i = 0; i < count; i++) {
      const x = width * rng();
      const y = height * rng();
      const radius = .31 + rng() ** 4 * 1.17;
      fillPath(context, rgba(preset.accent, opacity * (.26 + rng() * .74)), () => context.arc(x, y, radius, 0, TAU));
    }
  }

  function ribbons(context, color, center, count, opacity, phase = 0) {
    for (let i = 0; i < count; i++) {
      const start = center + i * 7;
      strokePath(context, rgba(color, opacity * (1 - i / count * .66)), i === 0 ? 2.2 : 1.1, () => {
        context.moveTo(-18, start + 37);
        context.bezierCurveTo(width * .32, start - 54, width * .63, start + 42 * Math.sin(i * .18 + phase), width + 30, start - 84);
      });
    }
  }

  function facets(context, preset, motif) {
    const { accent, to } = preset;
    const rng = random(preset.id);
    const count = motif === "geometry" ? 8 : 5;
    for (let i = 0; i < count; i++) {
      const x = width * (.48 + i * .08);
      const pivot = height * (.14 + rng() * .69);
      const top = x + (rng() - .55) * 224;
      const bottom = x + (rng() - .38) * 193;
      const color = motif === "prism" && i % 2 ? "#99d7ec" : accent;
      const gradient = context.createLinearGradient(0, 0, width, height);
      gradient.addColorStop(0, rgba(to, .3));
      gradient.addColorStop(1, rgba(color, .09 + rng() * .17));
      fillPath(context, gradient, () => {
        context.moveTo(top, 0);
        context.lineTo(Math.min(width + 52, x + 118), pivot);
        context.lineTo(bottom, height);
        context.lineTo(x - 80, pivot);
      });
      strokePath(context, rgba(color, .29), .8, () => {
        context.moveTo(top, 0);
        context.lineTo(Math.min(width + 52, x + 118), pivot);
        context.lineTo(bottom, height);
      });
    }
  }

  function abstract(context, preset, motif) {
    if (["geometry", "prism", "folded"].includes(motif)) {
      facets(context, preset, motif);
    } else if (["ripple", "orbit"].includes(motif)) {
      const rotate = motif === "orbit" ? -.36 : -.2;
      for (let i = 0; i < 12; i++) {
        strokePath(context, rgba(preset.accent, .2 - i * .012), i % 3 === 0 ? 1.1 : .65,
          () => context.ellipse(width * .77, height * .67, 39 + i * 19, 19 + i * 11, rotate, 0, TAU));
      }
    } else if (motif === "liquid") {
      haze(context, 330, 168, 165, preset.accent, .34);
      haze(context, 544, 268, 164, "#8ddce5", .28);
      ribbons(context, preset.accent, 198, 9, .11, .6);
    } else {
      const rng = random(preset.id);
      for (let i = 0; i < 15; i++) {
        haze(context, width * (.43 + rng() * .65), height * (.34 + rng() * .55), 20 + rng() * 153,
          i % 3 === 0 ? preset.to : preset.accent, .12 + rng() * .16);
      }
    }
  }

  function metal(context, preset, motif) {
    const rng = random(preset.id);
    const slant = motif === "satin-silver" ? 3 : motif === "black-alloy" ? 23 : 1;
    for (let y = 0; y < height; y += 1.33) {
      const opacity = (motif === "brushed-steel" ? .13 : .085) * (.33 + rng() * .67);
      strokePath(context, rgba(rng() < .59 ? preset.accent : preset.to, opacity), .57, () => {
        context.moveTo(0, y);
        context.lineTo(width, y - slant);
      });
    }
    shine(context, preset, .68, motif === "black-alloy" ? .18 : .28);
    if (motif === "bronze") haze(context, 374, 210, 166, "#70a67a", .18);
  }

  function grid(context, preset, shift = 0) {
    const horizon = height * .40;
    for (let i = -6; i <= 6; i++) {
      strokePath(context, rgba(preset.accent, .18), .8, () => {
        context.moveTo(width * .70 + shift, horizon);
        context.lineTo(width * .7 + i * 91, height + 52);
      });
    }
    for (let i = 1; i <= 8; i++) {
      const y = horizon + i ** 1.85 * 5.1;
      strokePath(context, rgba(preset.accent, .10 + i * .016), .8, () => {
        context.moveTo(36 - i * 16, y);
        context.lineTo(width + i * 15, y);
      });
    }
  }

  function technology(context, preset, motif) {
    if (motif === "starfield") {
      haze(context, width * .84, height * .53, 184, preset.accent, .19);
      stars(context, preset, 115, .66);
    } else if (motif === "grid") {
      grid(context, preset);
    } else if (motif === "particles") {
      const rng = random(preset.id);
      for (let i = 0; i < 128; i++) {
        const x = width * (.4 + rng() * .64);
        const y = height * .76 - Math.sin(x / width * 4.2) * 80 + (rng() - .5) * 105;
        fillPath(context, rgba(preset.accent, .12 + rng() * .27), () => context.arc(x, y, .4 + rng() ** 2 * 1.66, 0, TAU));
      }
    } else {
      const count = motif === "fiber" ? 20 : 11;
      ribbons(context, preset.accent, motif === "fiber" ? 157 : 204, count, .21, -.65);
      haze(context, 465, 166, 111, preset.accent, .23);
    }
  }

  function texture(context, preset, motif) {
    if (motif === "carbon") {
      context.save();
      context.translate(width * .45, height * .56);
      context.rotate(-.28);
      for (let y = -250, row = 0; y < 260; y += 6, row++) {
        for (let x = -320; x < 310; x += 12) {
          context.fillStyle = rgba(preset.accent, row % 2 === 0 ? .075 : .036);
          context.fillRect(x + row % 2 * 6, y, 6, 4.7);
        }
      }
      context.restore();
    } else if (motif === "marble") {
      const rng = random(preset.id);
      for (let i = 0; i < 11; i++) {
        const y = 137 + i * 15 + rng() * 16;
        strokePath(context, rgba(preset.accent, .14 + rng() * .23), .65 + rng() * 3.0,
          () => contour(context, y, 108, i * .16, 29));
      }
    } else if (motif === "silk") {
      ribbons(context, preset.accent, 157, 20, .21, -.75);
      shine(context, preset, .69, .21);
    } else if (motif === "frosted") {
      haze(context, 381, 123, 163, preset.accent, .67);
      haze(context, 433, 270, 156, "#7ea9b8", .27);
    } else {
      const rng = random(preset.id);
      for (let i = 0; i < 565; i++) {
        const x = width * rng();
        const y = height * rng();
        const grain = .35 + rng() ** 2 * 2;
        strokePath(context, rgba(i % 2 ? preset.accent : preset.to, motif === "paper" ? .18 : .13), .64, () => {
          context.moveTo(x, y);
          context.quadraticCurveTo(x + grain, y - grain, x + grain * 1.85, y);
        });
      }
    }
  }

  function lightGradient(context, preset) {
    const from = preset.id === "ember" ? "#edb380" : preset.accent;
    haze(context, width * .89, height * .15, width * .66, from, .43);
    haze(context, width * .72, height * .96, width * .44, preset.id === "iridescent" ? "#8fe0dd" : preset.to, .58);
    if (["ocean", "aurora", "iridescent"].includes(preset.id)) ribbons(context, preset.accent, 227, 7, .13, .22);
  }

  function shine(context, preset, x, opacity) {
    const gradient = context.createLinearGradient(width * (x - .42), height * .22, width * (x + .5), height * .62);
    gradient.addColorStop(0, rgba(preset.accent, 0));
    gradient.addColorStop(.35, rgba(preset.accent, opacity * .42));
    gradient.addColorStop(.48, rgba(preset.accent, opacity));
    gradient.addColorStop(.64, rgba(preset.accent, opacity * .37));
    gradient.addColorStop(1, rgba(preset.accent, 0));
    context.fillStyle = gradient;
    context.fillRect(0, 0, width, height);
  }

  const painters = { landscape, abstract, metal, tech: technology, texture, gradient: lightGradient };

  function baseArt(preset) {
    if (art.has(preset.id)) {
      const cached = art.get(preset.id);
      art.delete(preset.id);
      art.set(preset.id, cached);
      return cached;
    }
    const surface = canvas();
    const context = surface.getContext("2d");
    fillGradient(context, preset);
    const style = preset.animated ? byID.get(effectsBase[preset.id]) : preset;
    haze(context, width * .20, -height * .50, width * .71, preset.accent, .13);
    painters[style.group]?.(context, preset, style.id);
    softGrain(context, preset.id, style.group === "texture" ? .079 : .041);
    if (art.size >= 18) art.delete(art.keys().next().value);
    art.set(preset.id, surface);
    return surface;
  }

  function thumbnail(id) {
    const preset = byID.get(id);
    if (!preset) return "";
    if (!thumbnails.has(id)) {
      const surface = canvas(224, Math.round(224 / 1.586));
      surface.getContext("2d").drawImage(baseArt(preset), 0, 0, surface.width, surface.height);
      thumbnails.set(id, surface.toDataURL("image/jpeg", .83));
    }
    return thumbnails.get(id);
  }

  function option(value, minimum, maximum, fallback) {
    return Number.isFinite(value) ? Math.max(minimum, Math.min(maximum, value)) : fallback;
  }

  function normalizedAppearance(appearance = {}) {
    const image = appearance?.imageData;
    return {
      preset: byID.get(appearance?.preset) || null,
      imageData: typeof image === "string" && image.startsWith("/9j/") && image.length <= Math.ceil(bytesLimit / 3) * 4 ? image : "",
      zoom: option(appearance?.zoom, 1, 3, 1),
      panX: option(appearance?.panX, -1, 1, 0),
      panY: option(appearance?.panY, -1, 1, 0),
      rotation: option(appearance?.rotation, -180, 180, 0),
      brightness: option(appearance?.brightness, -.35, .35, 0),
      contrast: option(appearance?.contrast, .7, 1.4, 1),
      saturation: option(appearance?.saturation, 0, 1.6, 1),
      blur: option(appearance?.blur, 0, 12, 0),
      overlay: appearance?.overlay === "light" ? "light" : "dark",
      overlayOpacity: option(appearance?.overlayOpacity, 0, .8, image ? .24 : 0),
      textTone: ["light", "dark"].includes(appearance?.textTone) ? appearance.textTone : "auto",
    };
  }

  function photo(data) {
    if (photos.has(data)) {
      const cached = photos.get(data);
      photos.delete(data);
      photos.set(data, cached);
      return cached;
    }
    const result = loadImage(`data:image/jpeg;base64,${data}`);
    const limit = 5;
    if (photos.size >= limit) photos.delete(photos.keys().next().value);
    photos.set(data, result);
    return result;
  }

  function loadImage(url) {
    return new Promise((resolve, reject) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => reject(new Error("无法打开图片。请选择浏览器支持的 JPEG、PNG 或 HEIC 文件。"));
      image.src = url;
    });
  }

  function drawPhoto(context, image, options) {
    const angle = options.rotation / 180 * Math.PI;
    const cosine = Math.abs(Math.cos(angle));
    const sine = Math.abs(Math.sin(angle));
    const padding = options.blur * 3;
    const fitWidth = cosine * (width + padding) + sine * (height + padding);
    const fitHeight = sine * (width + padding) + cosine * (height + padding);
    const scale = Math.max(fitWidth / image.width, fitHeight / image.height) * options.zoom;
    const photoWidth = image.width * scale;
    const photoHeight = image.height * scale;
    context.save();
    context.translate(width / 2, height / 2);
    context.rotate(angle);
    context.translate((photoWidth - fitWidth) * options.panX / 2, (photoHeight - fitHeight) * options.panY / 2);
    const { brightness, contrast, saturation, blur } = options;
    context.filter = `brightness(${1 + brightness}) contrast(${contrast}) saturate(${saturation}) blur(${blur}px)`;
    context.drawImage(image, -photoWidth / 2, -photoHeight / 2, photoWidth, photoHeight);
    context.restore();
  }

  function sampledTone(surface) {
    const sample = canvas(12, 8);
    const context = sample.getContext("2d", { willReadFrequently: true });
    context.drawImage(surface, 0, 0, 12, 8);
    const pixels = context.getImageData(0, 0, 12, 8).data;
    let light = 0;
    let count = 0;
    let darkest = 255;
    let brightest = 0;
    for (let y = 0; y < 8; y++) {
      if (y > 2 && y < 6) continue;
      for (let x = 0; x < 12; x++) {
        const i = (y * 12 + x) * 4;
        const luminance = .2126 * pixels[i] + .7152 * pixels[i + 1] + .0722 * pixels[i + 2];
        light += luminance;
        darkest = Math.min(darkest, luminance);
        brightest = Math.max(brightest, luminance);
        count++;
      }
    }
    return { tone: light / count >= 140 ? "dark" : "light", mixed: brightest - darkest > 120 };
  }

  function readability(context, tone, stronger) {
    const shade = tone === "dark" ? "#faf7ef" : "#111a27";
    const strength = stronger ? .76 : .30;
    const veil = context.createLinearGradient(0, 0, 0, height);
    veil.addColorStop(0, rgba(shade, strength));
    veil.addColorStop(.27, rgba(shade, strength * .86));
    veil.addColorStop(.56, rgba(shade, strength * .18));
    veil.addColorStop(.81, rgba(shade, strength * .85));
    veil.addColorStop(1, rgba(shade, strength));
    context.fillStyle = veil;
    context.fillRect(0, 0, width, height);
  }

  function preparedArt(card, options, image) {
    const palette = options.preset;
    if (palette && !image && !options.overlayOpacity && options.textTone === "auto") return { base: baseArt(palette), tone: palette.tone };
    const surface = canvas();
    const context = surface.getContext("2d");
    if (image) {
      context.fillStyle = palette?.to || "#17202a";
      context.fillRect(0, 0, width, height);
      drawPhoto(context, image, options);
    } else if (palette) context.drawImage(baseArt(palette), 0, 0);
    else legacyArt(context, card, width, height);
    if (options.overlayOpacity) {
      context.fillStyle = rgba(options.overlay === "light" ? "#f5f3ed" : "#111827", options.overlayOpacity);
      context.fillRect(0, 0, width, height);
    }
    const naturalTone = sampledTone(surface);
    const tone = options.textTone === "auto" ? naturalTone.tone : options.textTone;
    readability(context, tone, naturalTone.tone !== tone || naturalTone.mixed);
    return { base: surface, tone };
  }

  function animatedStars(context, preset, phase) {
    const rng = random(`${preset.id}-moving`);
    for (let i = 0; i < 27; i++) {
      const x = (rng() * .98 + .01) * width;
      const y = (rng() * .98 + .01) * height;
      const size = .4 + rng() * 1.03;
      const opacity = .20 + .16 * Math.sin(phase * 2 + rng() * TAU);
      fillPath(context, rgba(preset.accent, opacity), () => {
        context.arc(x + Math.cos(phase + i) * 5, y + Math.sin(phase + i) * 3.2, size, 0, TAU);
      });
    }
  }

  function paintMotion(context, preset, phase, x, y) {
    switch (preset.id) {
      case "flow-motion":
        haze(context, 380 + Math.cos(phase) * 75, 158 + Math.sin(phase) * 54, 183, preset.accent, .28);
        haze(context, 130 - Math.cos(phase) * 65, 230 + Math.sin(phase) * 31, 164, "#89bece", .19);
        break;
      case "metal-motion":
        shine(context, preset, .69 + x * .23 + Math.sin(phase) * .043, .23);
        break;
      case "aurora-motion":
        haze(context, 378 + Math.sin(phase) * 60, 126 + Math.cos(phase) * 29, 185, preset.accent, .23);
        ribbons(context, preset.accent, 177 + Math.sin(phase) * 19, 9, .20, Math.cos(phase));
        break;
      case "stars-motion":
        animatedStars(context, preset, phase);
        break;
      case "prism-motion":
        shine(context, preset, .57 + x * .19 + Math.sin(phase) * .08, .24);
        haze(context, 449 + Math.cos(phase) * 68, 141 + y * 32, 175, "#a4d5e8", .24);
        break;
      case "horizon-motion":
        haze(context, 380 + Math.sin(phase) * 40, 178 + y * 25, 143, preset.accent, .16);
        break;
      case "wave-motion":
        ribbons(context, preset.accent, 222 + Math.sin(phase) * 20, 11, .25, Math.cos(phase));
        break;
      case "grid-motion":
        haze(context, 315 + Math.sin(phase) * 124, 147 + Math.cos(phase) * 26, 128, preset.accent, .29);
        break;
    }
  }

  const cardStates = new WeakMap();
  const observed = new Set();
  const running = new Set();
  const fading = new Set();
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  let frameID = 0;

  const observer = typeof IntersectionObserver === "function" ? new IntersectionObserver(entries => {
    for (const entry of entries) {
      const state = cardStates.get(entry.target);
      if (!state || !state.observed) continue;
      state.visible = entry.isIntersecting && entry.intersectionRatio > 0;
      refreshRunning(state);
      if (!state.card.isConnected) forgetObservation(state);
    }
  }, { threshold: .03 }) : null;

  function drawFrame(state, motion) {
    if (!state.base) return;
    const { context, phase, options, photoReady } = state;
    const drift = motion && options.preset?.id === "horizon-motion" && !photoReady;
    const x = motion && state.parallax ? state.positionX : 0;
    const y = motion && state.parallax ? state.positionY : 0;
    if ((motion && photoReady && (x || y)) || drift) {
      const padding = 9;
      const shiftX = drift ? Math.cos(phase) * 3.5 + x * 4 : x * 7.5;
      const shiftY = drift ? Math.sin(phase) * 3 + y * 4 : y * 6;
      context.drawImage(state.base, -padding + shiftX, -padding + shiftY, width + padding * 2, height + padding * 2);
    } else {
      context.drawImage(state.base, 0, 0);
    }
    if (motion && !photoReady && options.preset?.animated) {
      paintMotion(context, options.preset, phase, x, y);
    }
  }

  function tick(timestamp) {
    frameID = 0;
    for (const state of running) {
      if (!state.card.isConnected) {
        forgetObservation(state);
        continue;
      }
      if (state.lastFrame && timestamp - state.lastFrame < 29) continue;
      const elapsed = state.lastFrame ? Math.min(timestamp - state.lastFrame, 53) : 0;
      state.phase = (state.phase + elapsed / 16000 * TAU) % TAU;
      state.lastFrame = timestamp;
      state.positionX = easeToward(state.positionX, state.pointerX);
      state.positionY = easeToward(state.positionY, state.pointerY);
      drawFrame(state, true);
      if (state.photoReady && !photoMoving(state)) running.delete(state);
    }
    scheduleFrame();
  }

  function scheduleFrame() {
    if (running.size && !document.hidden && !frameID) frameID = requestAnimationFrame(tick);
  }

  function refreshRunning(state) {
    const allowed = state.active && state.eligible && state.motion && state.visible &&
      !reduceMotion.matches && !document.hidden && state.card.isConnected;
    if (allowed && (!state.photoReady || photoMoving(state))) {
      running.add(state);
    } else if (!allowed) {
      const appearedAnimated = running.delete(state) || state.positionX || state.positionY;
      state.lastFrame = 0;
      state.pointerX = state.pointerY = state.positionX = state.positionY = 0;
      if (appearedAnimated && state.card.isConnected) drawFrame(state, false);
    }
    scheduleFrame();
  }

  function easeToward(position, destination) {
    const distance = destination - position;
    return Math.abs(distance) < .012 ? destination : position + distance * .28;
  }

  function photoMoving(state) {
    return state.pointerX !== state.positionX || state.pointerY !== state.positionY;
  }

  function forgetObservation(state) {
    if (state.observed) observer?.unobserve(state.card);
    state.observed = false;
    observed.delete(state);
    running.delete(state);
    state.lastFrame = 0;
  }

  function configureObservation(state) {
    state.eligible = state.photoReady ? state.parallax : state.dynamic && Boolean(state.options.preset?.animated);
    if (!state.eligible || !state.active || !state.motion) {
      if (running.has(state) || state.positionX || state.positionY) drawFrame(state, false);
      state.pointerX = state.pointerY = state.positionX = state.positionY = 0;
      forgetObservation(state);
      return;
    }
    if (!state.observed) {
      state.observed = true;
      state.visible = !observer;
      observed.add(state);
      observer?.observe(state.card);
    }
    refreshRunning(state);
  }

  function refreshMotion() {
    if (document.hidden && frameID) {
      cancelAnimationFrame(frameID);
      frameID = 0;
    }
    if (reduceMotion.matches || document.hidden) for (const state of fading) stopFade(state);
    for (const state of observed) refreshRunning(state);
  }

  if (reduceMotion.addEventListener) reduceMotion.addEventListener("change", refreshMotion);
  else reduceMotion.addListener(refreshMotion);
  document.addEventListener("visibilitychange", refreshMotion);

  function makeBackground(card) {
    const layer = canvas();
    layer.className = "card-art";
    layer.setAttribute("aria-hidden", "true");
    card.prepend(layer);
    const state = {
      card, layer, context: layer.getContext("2d"), phase: 0, pointerX: 0, pointerY: 0, lastFrame: 0,
      positionX: 0, positionY: 0, observed: false, visible: false, active: false, motion: false,
      dynamic: false, parallax: false, photoReady: false,
    };
    state.move = event => {
      if (event.pointerType !== "mouse" || !state.active || !state.motion || !state.parallax) return;
      const rectangle = card.getBoundingClientRect();
      if (!rectangle.width || !rectangle.height) return;
      state.pointerX = Math.max(-1, Math.min(1, (event.clientX - rectangle.left) / rectangle.width * 2 - 1));
      state.pointerY = Math.max(-1, Math.min(1, (event.clientY - rectangle.top) / rectangle.height * 2 - 1));
      refreshRunning(state);
    };
    state.exit = () => {
      state.pointerX = state.pointerY = 0;
      refreshRunning(state);
    };
    card.addEventListener("pointermove", state.move);
    card.addEventListener("pointerleave", state.exit);
    cardStates.set(card, state);
    return state;
  }

  function stopFade(state) {
    state.fade?.cancel();
    state.previous?.remove();
    state.fade = null;
    state.previous = null;
    fading.delete(state);
  }

  function finishAppearance(state, image, fade) {
    const layered = state.base && fade && state.motion && !reduceMotion.matches && !document.hidden && state.layer.animate;
    stopFade(state);
    if (layered) {
      const previous = canvas();
      previous.className = "card-art card-art-previous";
      previous.setAttribute("aria-hidden", "true");
      previous.getContext("2d").drawImage(state.layer, 0, 0);
      state.layer.before(previous);
      state.previous = previous;
    }
    const completed = preparedArt(state.card, state.options, image);
    state.card.dataset.cardInk = completed.tone;
    state.base = completed.base;
    state.photoReady = Boolean(image);
    drawFrame(state, false);
    if (layered) {
      const animation = state.layer.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 290, easing: "ease-out" });
      state.fade = animation;
      fading.add(state);
      animation.finished.then(() => { if (state.fade === animation) stopFade(state); }, () => {});
    }
    configureObservation(state);
  }

  function apply(card, appearance, options = {}) {
    const visual = normalizedAppearance(appearance);
    if (!visual.preset && !visual.imageData && visual.textTone === "auto" && !visual.overlayOpacity) {
      dispose(card);
      return;
    }
    visual.legacyTone = visual.preset ? "" : card.dataset.tone || "";
    const state = cardStates.get(card) || makeBackground(card);
    state.active = Boolean(options.active);
    state.motion = options.motion !== false;
    state.dynamic = options.dynamic !== false;
    state.parallax = options.parallax !== false;
    card.dataset.cardAppearance = "true";
    if (state.options && Object.keys(visual).every(key => visual[key] === state.options[key])) {
      if (!state.motion || reduceMotion.matches) stopFade(state);
      configureObservation(state);
      return;
    }
    state.options = visual;
    if (visual.imageData) {
      if (!state.base) finishAppearance(state, null, false);
      photo(visual.imageData).then(image => {
        if (state.options === visual && cardStates.get(card) === state) finishAppearance(state, image, true);
      }, () => {
        if (state.options === visual && cardStates.get(card) === state) finishAppearance(state, null, true);
      });
    } else {
      finishAppearance(state, null, true);
    }
  }

  function dispose(card) {
    const state = cardStates.get(card);
    if (!state) return;
    forgetObservation(state);
    stopFade(state);
    state.layer.remove();
    card.removeEventListener("pointermove", state.move);
    card.removeEventListener("pointerleave", state.exit);
    delete card.dataset.cardAppearance;
    delete card.dataset.cardInk;
    cardStates.delete(card);
  }

  function photoURL(file) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result);
      reader.onerror = () => reject(new Error("无法读取所选图片。"));
      reader.readAsDataURL(file);
    });
  }

  async function decodeImageFile(file) {
    if (typeof createImageBitmap === "function") {
      try { return await createImageBitmap(file, { imageOrientation: "from-image" }); }
      catch { /* Try formats supported only by the browser's image element. */ }
    }
    return loadImage(await photoURL(file));
  }

  function rawByteLength(base64) {
    return Math.floor(base64.length * 3 / 4) - (base64.endsWith("==") ? 2 : Number(base64.endsWith("=")));
  }

  async function importImage(file) {
    if (!file || file.size === 0) throw new Error("请选择本机图片。");
    const image = await decodeImageFile(file);
    try {
      const bound = Math.max(image.width, image.height);
      if (!bound) throw new Error("无法读取图片尺寸。");
      let scale = Math.min(1, maxImageSide / bound);
      const surface = canvas(1, 1);
      const context = surface.getContext("2d", { alpha: false });
      for (let attempt = 0; attempt < 9; attempt++) {
        surface.width = Math.max(1, Math.round(image.width * scale));
        surface.height = Math.max(1, Math.round(image.height * scale));
        context.fillStyle = "#eeeae1";
        context.fillRect(0, 0, surface.width, surface.height);
        context.imageSmoothingQuality = "high";
        context.drawImage(image, 0, 0, surface.width, surface.height);
        for (const quality of [.88, .78, .66, .56, .45]) {
          const prefix = "data:image/jpeg;base64,";
          const serialized = surface.toDataURL("image/jpeg", quality);
          if (!serialized.startsWith(prefix)) throw new Error("浏览器无法保存 JPEG 图片。");
          const data = serialized.slice(prefix.length);
          if (rawByteLength(data) <= bytesLimit) return data;
        }
        scale *= .79;
      }
      throw new Error("无法将图片缩小到卡片大小。");
    } finally {
      image.close?.();
    }
  }

  function rounded(context, x, y, w, h, radius) {
    const r = Math.max(0, Math.min(radius, w / 2, h / 2));
    context.beginPath();
    context.moveTo(x + r, y);
    context.arcTo(x + w, y, x + w, y + h, r);
    context.arcTo(x + w, y + h, x, y + h, r);
    context.arcTo(x, y + h, x, y, r);
    context.arcTo(x, y, x + w, y, r);
    context.closePath();
  }

  function legacyArt(context, card, w, h) {
    const style = getComputedStyle(card);
    const gradient = context.createLinearGradient(0, 0, w, h * .96);
    gradient.addColorStop(0, style.getPropertyValue("--deck-from").trim() || "#286a58");
    gradient.addColorStop(.86, style.getPropertyValue("--deck-to").trim() || "#133e34");
    gradient.addColorStop(1, style.getPropertyValue("--deck-to").trim() || "#133e34");
    context.fillStyle = gradient;
    context.fillRect(0, 0, w, h);
    const ambient = context.createRadialGradient(w * .23, -h * .2, 0, w * .23, -h * .2, w * .54);
    ambient.addColorStop(0, "#ffffff20");
    ambient.addColorStop(1, "#ffffff00");
    context.fillStyle = ambient;
    context.fillRect(0, 0, w, h);
    for (let ring = 0; ring < 3; ring++) {
      const radius = .30 + ring * .061;
      strokePath(context, `rgba(255, 255, 255, ${.13 - ring * .028})`, .9,
        () => context.ellipse(w * .91, h * 1.37, w * radius, h * (radius + .18), 0, 0, TAU));
    }
  }

  function capturedLabel(context, element, card, box) {
    const style = getComputedStyle(element);
    const bounds = element.getBoundingClientRect();
    if (bounds.width <= 0 || bounds.height <= 0 || bounds.top >= box.bottom || bounds.left >= box.right) return;
    for (let parent = element; parent && parent !== card; parent = parent.parentElement) {
      const visibility = getComputedStyle(parent);
      if (Number(visibility.opacity) === 0 || visibility.visibility === "hidden") return;
    }
    const x = bounds.left - box.left;
    const y = bounds.top - box.top;
    const badge = element.matches(".deck-card-logo, .deck-card-badge");
    context.save();
    if (badge) {
      rounded(context, x, y, bounds.width, bounds.height, Number.parseFloat(style.borderTopLeftRadius) || 0);
      context.fillStyle = style.backgroundColor;
      context.fill();
      context.strokeStyle = style.borderTopColor;
      context.lineWidth = Math.max(.75, Number.parseFloat(style.borderTopWidth) || 1);
      context.stroke();
    }
    context.beginPath();
    context.rect(x, y, bounds.width, bounds.height);
    context.clip();
    context.fillStyle = style.color;
    context.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
    if ("letterSpacing" in context) context.letterSpacing = style.letterSpacing === "normal" ? "0px" : style.letterSpacing;
    context.textBaseline = "middle";
    context.direction = style.direction;
    const align = badge ? "center" : style.textAlign;
    if (align === "center") context.textAlign = "center";
    else if (align === "right" || (align === "start" && style.direction === "rtl") || (align === "end" && style.direction !== "rtl")) context.textAlign = "right";
    else context.textAlign = "left";
    let text = element.innerText;
    if (style.textOverflow === "ellipsis" && context.measureText(text).width > bounds.width) {
      const characters = Array.from(text);
      while (characters.length > 1 && context.measureText(`${characters.join("")}…`).width > bounds.width) characters.pop();
      text = `${characters.join("")}…`;
    }
    const offset = context.textAlign === "center" ? bounds.width / 2 : context.textAlign === "right" ? bounds.width : 0;
    context.fillText(text, x + offset, y + bounds.height / 2, bounds.width);
    context.restore();
  }

  function snapshot(card) {
    const box = card.getBoundingClientRect();
    if (!box.width || !box.height) return null;
    const ratio = Math.max(1, Math.min(2, window.devicePixelRatio || 1));
    const surface = canvas(Math.round(box.width * ratio), Math.round(box.height * ratio));
    const context = surface.getContext("2d");
    context.scale(surface.width / box.width, surface.height / box.height);
    const radius = Number.parseFloat(getComputedStyle(card).borderTopLeftRadius) || 22;
    rounded(context, .5, .5, box.width - 1, box.height - 1, radius);
    context.clip();
    const state = cardStates.get(card);
    if (state?.base) {
      const style = getComputedStyle(state.layer);
      context.filter = style.filter;
      if (state.previous) context.drawImage(state.previous, 0, 0, box.width, box.height);
      context.globalAlpha = Number(style.opacity) || (state.previous ? 0 : 1);
      context.drawImage(state.layer, 0, 0, box.width, box.height);
      context.globalAlpha = 1;
      context.filter = "none";
    } else {
      context.filter = getComputedStyle(card, "::before").filter;
      legacyArt(context, card, box.width, box.height);
      context.filter = "none";
    }
    for (const label of card.querySelectorAll(".deck-card-logo, .deck-card-name, .deck-card-context, .deck-card-price, .deck-card-cycle, .deck-card-caption, .deck-card-date, .deck-card-badge")) {
      capturedLabel(context, label, card, box);
    }
    context.strokeStyle = card.dataset.cardInk === "dark" ? "#26384c56" : "#ffffff63";
    context.lineWidth = 1.7;
    rounded(context, .5, .5, box.width - 1, box.height - 1, radius);
    context.stroke();
    return surface;
  }

  window.CardAppearance = Object.freeze({
    groups: Object.freeze(groups.map(group => Object.freeze(group))), presets: Object.freeze(presets),
    apply, dispose, thumbnail, importImage, snapshot,
  });
})();
