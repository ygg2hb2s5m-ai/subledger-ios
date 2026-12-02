"use strict";

window.LedgerI18n = (() => {
  const languages = Object.freeze({
    "zh-Hans": "简体中文", "zh-Hant": "繁體中文", en: "English", es: "Español", fr: "Français", de: "Deutsch",
    "pt-BR": "Português (Brasil)", ja: "日本語", ko: "한국어", ar: "العربية", hi: "हिन्दी", id: "Bahasa Indonesia", ru: "Русский",
  });
  const cached = new Map();
  const formatters = new Map();
  let language = "zh-Hans";
  let locale = language;
  let messages = {};
  let fallback = {};
  let generation = 0;

  function supported(value) {
    if (typeof value !== "string") return null;
    const parts = value.toLowerCase().replaceAll("_", "-").split("-");
    const base = parts[0];
    if (base === "zh") return parts.includes("hant") || (!parts.includes("hans") && parts.some(part => ["tw", "hk", "mo"].includes(part))) ? "zh-Hant" : "zh-Hans";
    if (base === "pt") return "pt-BR";
    if (base === "in") return "id";
    return Object.hasOwn(languages, base) ? base : null;
  }

  function systemChoice(values = navigator.languages?.length ? navigator.languages : [navigator.language]) {
    for (const value of values || []) {
      const match = supported(value);
      if (!match) continue;
      let tag = match;
      if (match !== "pt-BR") {
        try { tag = Intl.getCanonicalLocales(value.replaceAll("_", "-"))[0] || match; } catch { /* Use the supported catalog locale. */ }
      }
      return { language: match, tag };
    }
    return { language: "en", tag: "en" };
  }

  async function catalog(locale) {
    if (locale === "zh-Hans") return {};
    if (!cached.has(locale)) {
      const request = fetch(`./i18n-${locale}.json`).then(response => {
        if (!response.ok) throw new Error("Translation catalog unavailable");
        return response.json();
      }).then(data => {
        if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("Invalid translation catalog");
        return data;
      });
      cached.set(locale, request);
      request.catch(() => cached.delete(locale));
    }
    return cached.get(locale);
  }

  async function use(preference) {
    const request = ++generation;
    const system = preference === "system" ? systemChoice() : null;
    const target = system?.language || supported(preference) || "en";
    const english = target === "zh-Hans" || target === "en" ? Promise.resolve({}) : catalog("en").catch(() => ({}));
    const translated = await catalog(target).then(data => ({ locale: target, data }), async () => {
      const data = target === "en" ? {} : await english;
      return Object.keys(data).length ? { locale: "en", data } : { locale: "zh-Hans", data: {} };
    });
    const nextFallback = await english;
    if (request !== generation) return;
    language = translated.locale;
    locale = language === target ? (system?.tag || target) : language;
    messages = translated.data;
    fallback = nextFallback;
    formatters.clear();
    document.documentElement.lang = locale;
    document.documentElement.dir = language === "ar" ? "rtl" : "ltr";
  }

  function translation(dictionary, key) {
    return Object.hasOwn(dictionary, key) && typeof dictionary[key] === "string" && dictionary[key].length ? dictionary[key] : null;
  }

  function t(key, values) {
    if (typeof key !== "string") return key;
    const trimmed = key.trim();
    const resolve = dictionary => translation(dictionary, key) ?? (trimmed !== key && translation(dictionary, trimmed) != null
      ? key.replace(trimmed, () => translation(dictionary, trimmed)) : null);
    const text = resolve(messages) ?? resolve(fallback) ?? key;
    if (!values) return text;
    return text.replace(/\{([a-zA-Z0-9_]+)\}/g, (placeholder, field) => {
      if (!Object.hasOwn(values, field) || values[field] == null) return placeholder;
      const value = values[field];
      return typeof value === "number" ? number(value) : String(value);
    });
  }

  function formatter(type, options) {
    const key = `${type}:${JSON.stringify(options)}`;
    if (!formatters.has(key)) formatters.set(key, new Intl[type](locale, options));
    return formatters.get(key);
  }

  function number(value, options = {}) {
    return formatter("NumberFormat", options).format(value);
  }

  function date(value, options) {
    return formatter("DateTimeFormat", { calendar: "gregory", ...options }).format(value);
  }

  function compare(first, second) {
    return formatter("Collator", { numeric: true, sensitivity: "base" }).compare(first, second);
  }

  function apply(root = document) {
    for (const node of root.querySelectorAll("[data-i18n]")) node.textContent = t(node.dataset.i18n);
    for (const attribute of ["aria-label", "placeholder", "title"]) {
      for (const node of root.querySelectorAll(`[data-i18n-${attribute}]`)) {
        node.setAttribute(attribute, t(node.getAttribute(`data-i18n-${attribute}`)));
      }
    }
  }

  return { languages, use, t, apply, number, date, compare, get language() { return language; }, get locale() { return locale; } };
})();
