"use strict";

const categories = {
  entertainment: "影音娱乐", productivity: "效率办公", storage: "云存储", education: "学习教育",
  health: "健康运动", utilities: "生活服务", other: "其他",
};
const cycles = { weekly: "每周", biweekly: "每两周", monthly: "每月", quarterly: "每季度", semiannual: "每半年", yearly: "每年", once: "仅一次" };
const statuses = { active: "订阅中", paused: "已暂停", cancelled: "已取消", completed: "已完成" };
const servicePresets = {
  "腾讯视频": "entertainment",
  "哔哩哔哩大会员": "entertainment",
  "网易云音乐": "entertainment",
  "Apple Music": "entertainment",
  "iCloud+": "storage",
  Netflix: "entertainment",
  Spotify: "entertainment",
  "Microsoft 365": "productivity",
  "Google One": "storage",
  "YouTube Premium": "entertainment",
};
const chargesPerYear = { weekly: 52n, biweekly: 26n, monthly: 12n, quarterly: 4n, semiannual: 2n, yearly: 1n, once: 0n };
const intervalDays = { weekly: 7, biweekly: 14 };
const intervalMonths = { monthly: 1, quarterly: 3, semiannual: 6, yearly: 12 };
const forecastHorizons = [7, 14, 30, 90];
const dayMilliseconds = 86400000;
const scale = 10000n;
const firstSupportedDay = serialDay({ year: 1, month: 1, day: 1 });
const lastSupportedDay = serialDay({ year: 9999, month: 12, day: 31 });

function serialDay(parts) {
  const date = new Date(0);
  date.setUTCFullYear(parts.year, parts.month - 1, parts.day);
  return date.getTime() / dayMilliseconds;
}

function dateParts(day) {
  const date = new Date(day * dayMilliseconds);
  return { year: date.getUTCFullYear(), month: date.getUTCMonth() + 1, day: date.getUTCDate() };
}

function todaySerial() {
  const now = new Date();
  return serialDay({ year: now.getFullYear(), month: now.getMonth() + 1, day: now.getDate() });
}

function dateString(day) {
  const { year, month, day: number } = dateParts(day);
  return `${String(year).padStart(4, "0")}-${String(month).padStart(2, "0")}-${String(number).padStart(2, "0")}`;
}

function parseDate(value) {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) throw new Error("请输入有效的日期。");
  const [, year, month, day] = match.map(Number);
  const result = { year, month, day };
  if (year < 1 || dateString(serialDay(result)) !== value) throw new Error("请输入有效的日期。");
  return result;
}

function anchoredDay(anchor, offset) {
  const target = dateParts(serialDay({ year: anchor.year, month: anchor.month + offset, day: 1 }));
  const end = dateParts(serialDay({ year: target.year, month: target.month + 1, day: 0 }));
  return serialDay({ ...target, day: Math.min(anchor.day, end.day) });
}

function nextCharge(record, from) {
  if (record.status !== "active") return null;
  const anchor = serialDay(record.renewalDate);
  if (record.cycle === "once" || from <= anchor) return anchor;
  const dayInterval = intervalDays[record.cycle];
  if (dayInterval) {
    const date = anchor + Math.ceil((from - anchor) / dayInterval) * dayInterval;
    return date <= lastSupportedDay ? date : null;
  }
  const current = dateParts(from);
  const interval = intervalMonths[record.cycle];
  const elapsed = (current.year - record.renewalDate.year) * 12 + current.month - record.renewalDate.month;
  const offset = Math.floor(elapsed / interval) * interval;
  const candidate = anchoredDay(record.renewalDate, offset);
  const result = candidate < from ? anchoredDay(record.renewalDate, offset + interval) : candidate;
  return result <= lastSupportedDay ? result : null;
}

function* scheduledCharges(subscriptions, from, through) {
  for (const record of subscriptions) {
    let date = nextCharge(record, from);
    if (date === null || date < from) continue;
    while (date !== null && date <= through) {
      yield { record, date };
      date = record.cycle === "once" ? null : nextCharge(record, date + 1);
    }
  }
}

function forecast(subscriptions, from, through) {
  const totals = new Map();
  let count = 0;
  for (const { record } of scheduledCharges(subscriptions, from, through)) {
    increment(totals, record.currencyCode, units(record.amount));
    count++;
  }
  return { count, totals };
}

function monthBounds(date) {
  const { year, month } = dateParts(date);
  const first = serialDay({ year, month, day: 1 });
  const last = serialDay({ year, month: month + 1, day: 0 });
  return { first, last };
}

function monthForecast(subscriptions, today) {
  const { first, last } = monthBounds(today);
  return forecast(subscriptions, first, last);
}

function categorySpending(subscriptions, today) {
  const { first, last } = monthBounds(today);
  const totals = new Map();
  for (const { record } of scheduledCharges(subscriptions, first, last)) {
    if (!totals.has(record.currencyCode)) totals.set(record.currencyCode, new Map());
    const amounts = totals.get(record.currencyCode);
    amounts.set(record.category, (amounts.get(record.category) || 0n) + units(record.amount));
  }
  return totals;
}

function calendarMonth(subscriptions, selectedDay, kind = "") {
  const { first, last } = monthBounds(selectedDay);
  const days = new Map();
  const totals = new Map();

  function add(date, kind, record) {
    if (!days.has(date)) days.set(date, { charges: [], trials: [] });
    days.get(date)[kind].push(record);
  }

  if (kind !== "trials") {
    for (const { record, date } of scheduledCharges(subscriptions, first, last)) {
      add(date, "charges", record);
      increment(totals, record.currencyCode, units(record.amount));
    }
  }
  if (kind !== "charges") {
    for (const { record, date } of trialsBetween(subscriptions, first, last)) add(date, "trials", record);
  }
  return { first, last, days, totals };
}

function trialsBetween(subscriptions, from, through) {
  const trials = [];
  for (const record of subscriptions) {
    if (record.status !== "active" || !record.trialEndDate) continue;
    const date = serialDay(record.trialEndDate);
    if (date >= from && date <= through) trials.push({ record, date });
  }
  return trials;
}

function weekday(date) {
  return (new Date(date * dayMilliseconds).getUTCDay() + 6) % 7;
}

function annualized(subscriptions) {
  const totals = new Map();
  for (const record of subscriptions) {
    if (record.status === "active" && record.cycle !== "once") {
      increment(totals, record.currencyCode, units(record.amount) * chargesPerYear[record.cycle]);
    }
  }
  return totals;
}

function units(amount) { return BigInt(Math.round(amount * Number(scale))); }
function increment(totals, currency, amount) { totals.set(currency, (totals.get(currency) || 0n) + amount); }

const amountFormatters = new Map();
function money(amount, currency) {
  if (!amountFormatters.has(currency)) {
    amountFormatters.set(currency, new Intl.NumberFormat("zh-CN", { style: "currency", currency, maximumFractionDigits: 4 }));
  }
  const formatter = amountFormatters.get(currency);
  const fraction = String(amount % scale).padStart(4, "0").replace(/0+$/, "");
  const digits = Math.max(formatter.resolvedOptions().minimumFractionDigits, fraction.length);
  if (!digits) return formatter.format(amount / scale);
  const parts = formatter.formatToParts(amount / scale);
  const decimal = parts.find(part => part.type === "fraction");
  if (decimal) {
    decimal.value = fraction.padEnd(digits, "0");
    return parts.map(part => part.value).join("");
  }
  return `${formatter.format(amount / scale)}.${fraction}`;
}

function usableURL(value, secureOnly = false) {
  if (!value || /[\\\s\u0000-\u001f\u007f]/u.test(value)) return null;
  if (!/^https?:\/\//i.test(value)) return null;
  try {
    const url = new URL(value);
    const allowed = url.protocol === "https:" || (!secureOnly && url.protocol === "http:");
    return allowed && url.hostname && !url.username && !url.password ? url : null;
  } catch {
    return null;
  }
}

function readAmount(value) {
  const normalized = value.trim().replace("．", ".");
  if (!/^(?:\d+(?:\.\d{1,4})?|\.\d{1,4})$/.test(normalized) || Number(normalized) > 999999999) {
    throw new Error("金额须介于 0 和 999,999,999 之间，最多 4 位小数。");
  }
  return Number(normalized);
}

function foldedSearch(text) {
  return text.normalize("NFKD").replace(/\p{Mark}/gu, "").toLocaleLowerCase("zh-CN");
}

function searchTerms(query) {
  return foldedSearch(query).split(/[\p{White_Space}\uFEFF]+/u).filter(Boolean);
}

function matchesSearch(record, terms) {
  if (!terms.length) return true;
  const fields = [record.name, record.notes, record.managementURL, record.currencyCode,
    record.category, categories[record.category], record.cycle, cycles[record.cycle], record.status, statuses[record.status],
  ].map(foldedSearch);
  return terms.every(term => fields.some(field => field.includes(term)));
}

function findDuplicate(record, subscriptions) {
  const normalize = value => value.normalize("NFKC").replace(/[\p{White_Space}\uFEFF]+/gu, " ").trim().toLowerCase();
  const name = normalize(record.name);
  return subscriptions.find(candidate => candidate.id !== record.id && candidate.currencyCode === record.currencyCode
    && normalize(candidate.name) === name);
}

if (typeof module !== "undefined") {
  module.exports = { serialDay, dateParts, dateString, parseDate, nextCharge, forecast, monthForecast, categorySpending, calendarMonth,
    trialsBetween, annualized, units, money, usableURL, readAmount, searchTerms, matchesSearch, findDuplicate };
}

if (typeof document !== "undefined") startApp();

function startApp() {
  const find = id => document.getElementById(id);
  const all = selector => Array.from(document.querySelectorAll(selector));
  const subscriptionForm = find("subscription-form");
  const subscriptionDialog = find("subscription-dialog");
  const preset = find("subscription-preset");
  const budgetForm = find("budget-form");
  const budgetDialog = find("budget-dialog");
  const restoreDialog = find("restore-dialog");
  const restoreConfirm = find("restore-confirm");
  const undoBackup = find("undo-backup");
  const calendarGrid = find("calendar-grid");
  const calendarCurrency = find("calendar-currency-filter");
  const calendarKind = find("calendar-kind-filter");
  const calendarJump = find("calendar-jump");
  const calendarJumpDate = find("calendar-jump-date");
  const forecastHorizon = find("forecast-horizon");
  const categoryCurrency = find("category-currency");
  const currencyFilter = find("currency-filter");
  const listFilters = ["status-filter", "category-filter", "cycle-filter", "currency-filter", "type-filter"];
  const nameCollator = new Intl.Collator("zh-CN", { numeric: true, sensitivity: "base" });
  const characters = typeof Intl.Segmenter === "function" ? new Intl.Segmenter("zh-CN", { granularity: "grapheme" }) : null;
  const views = ["dashboard", "subscriptions", "calendar", "settings"];
  const empty = { subscriptions: [], budgets: {} };
  let snapshot = empty;
  let etag = null;
  let storage = "loading";
  let busy = false;
  let today = todaySerial();
  let calendarDay = today;
  let editingRecord = null;
  let originalManagementURL = null;
  let editorBaseline = "";
  let copyDraft = false;
  let editingBudget = null;
  let pendingBackup = null;
  let undoAvailable = false;

  function node(tag, className, text) {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text !== undefined) element.textContent = text;
    return element;
  }

  function optionList(select, entries, blank) {
    if (blank) select.append(new Option(blank, ""));
    for (const [value, label] of Object.entries(entries)) select.append(new Option(label, value));
  }

  function updateCurrencyOptions(select) {
    const codes = [...new Set(snapshot.subscriptions.map(record => record.currencyCode))].sort();
    const options = [...select.options].slice(1).map(option => option.value);
    if (codes.length === options.length && codes.every((code, index) => code === options[index])) return;
    const selected = select.value;
    select.replaceChildren(new Option("全部币种", ""), ...codes.map(code => new Option(code, code)));
    select.value = codes.includes(selected) ? selected : "";
  }

  function navigate(view) {
    for (const name of views) find(name).hidden = name !== view;
    for (const item of all(".nav-item")) {
      if (item.dataset.view === view) item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
    if (view === "calendar") renderCalendar();
    find(`${view}-title`).focus({ preventScroll: true });
    window.scrollTo(0, 0);
  }

  function notify(message, isError = false) {
    const notice = find("notice");
    notice.hidden = !message;
    notice.classList.toggle("error", isError);
    find("notice-text").textContent = message;
  }

  function formError(id, message) {
    const error = find(id);
    error.hidden = !message;
    error.textContent = message;
  }

  function updateControls() {
    for (const control of all("[data-needs-ledger]")) {
      const disabled = storage !== "ready" || busy;
      if (control instanceof HTMLButtonElement) control.disabled = disabled;
      else if (disabled) {
        control.setAttribute("aria-disabled", "true");
        control.tabIndex = -1;
      } else {
        control.removeAttribute("aria-disabled");
        control.removeAttribute("tabindex");
      }
    }
    for (const id of ["import-backup", "refresh-ledger", "download-diagnostics", "download-original", "quit"]) {
      find(id).disabled = busy || storage === "loading" || storage === "closed";
    }
    find("download-original").hidden = storage !== "unreadable";
    for (const form of [subscriptionForm, budgetForm]) {
      for (const control of form.querySelectorAll("button, input, select, textarea")) control.disabled = busy;
    }
    for (const button of restoreDialog.querySelectorAll("button")) button.disabled = busy;
    restoreConfirm.disabled = busy || !pendingBackup;
    undoBackup.hidden = storage !== "ready" || !undoAvailable;
    undoBackup.disabled = busy;
    find("main").setAttribute("aria-busy", String(storage === "loading" || busy));
    const local = find("device-status");
    local.textContent = { loading: "正在连接账本", ready: "账本保存在本机", unreadable: "账本需要恢复", disconnected: "本机服务连接中断", closed: "应用已退出" }[storage];
    local.parentElement.classList.toggle("warn", storage !== "ready" && storage !== "loading");
  }

  async function api(path, options) {
    const response = await fetch(`./api/${path}`, { cache: "no-store", ...options });
    if (response.ok) return response;
    const body = await response.json().catch(() => ({}));
    const error = new Error(typeof body.message === "string" ? body.message : "本机服务无法完成操作。");
    error.status = response.status;
    throw error;
  }

  async function download(path, filename, stream = false) {
    const response = await api(path, stream ? { headers: { Range: "bytes=0-0" } } : undefined);
    let address;
    if (stream) {
      // Check access first, then let the browser stream the original to disk.
      await response.body?.cancel();
      address = `./api/${path}`;
    } else {
      address = URL.createObjectURL(await response.blob());
    }
    const link = node("a");
    link.href = address;
    link.download = filename;
    document.body.append(link);
    link.click();
    link.remove();
    if (!stream) window.setTimeout(() => URL.revokeObjectURL(address), 1000);
  }

  async function acceptLedger(response) {
    const data = await response.json();
    const revision = response.headers.get("ETag");
    if (!Array.isArray(data.subscriptions) || !data.budgets || !revision) {
      throw new Error("本机服务返回了无效的账本数据。");
    }
    snapshot = data;
    etag = revision;
    undoAvailable = response.headers.get("X-Backup-Undo-Available") === "true";
    storage = "ready";
    render();
  }

  async function refresh(reloadDisk = false) {
    try {
      const response = reloadDisk ? await api("reload", { method: "POST" }) : await api("ledger");
      await acceptLedger(response);
      find("storage-message").hidden = true;
    } catch (error) {
      etag = null;
      storage = error.status === 409 ? "unreadable" : "disconnected";
      if (storage === "unreadable") snapshot = empty;
      const message = storage === "unreadable" ? `${error.message} 可在设置中恢复 JSON 备份。` : "无法连接本机账本。请确认应用仍在运行，然后重新读取。";
      find("storage-message").textContent = message;
      find("storage-message").hidden = false;
      notify(message, true);
      render();
    } finally {
      updateControls();
    }
  }

  async function operation(action, onError) {
    if (busy) return;
    busy = true;
    updateControls();
    try {
      await action();
    } catch (error) {
      if (error.status === 412 || error.status === 409) await refresh();
      const message = error.status === 412
        ? "账本在另一个窗口发生了变化。已重新读取，请核对后再提交。"
        : error instanceof TypeError ? "本机服务连接中断，请重新读取账本。" : error.message;
      onError(message, error);
    } finally {
      busy = false;
      updateControls();
    }
  }

  async function saveLedger(next) {
    if (storage !== "ready" || !etag) throw new Error("请先重新读取账本。");
    await acceptLedger(await api("ledger", {
      method: "PUT",
      headers: { "Content-Type": "application/json", "If-Match": etag },
      body: JSON.stringify(next),
    }));
  }

  function setLink(id, address, secureOnly = false) {
    const element = find(id);
    const url = usableURL(address, secureOnly);
    element.hidden = !url;
    if (url) element.href = url.href;
    else element.removeAttribute("href");
  }

  async function loadStatus() {
    try {
      const status = await (await api("status")).json();
      find("app-version").textContent = status.appVersion || "—";
      find("data-directory").textContent = status.dataDirectory || "—";
      find("local-details").hidden = false;
      setLink("repo-link", status.repositoryURL, true);
      setLink("actions-link", status.actionsURL, true);
      setLink("issues-link", status.issuesURL, true);
    } catch {
      find("local-details").hidden = true;
    }
  }

  async function loadCurrencies() {
    try {
      const currencies = await (await api("currencies")).json();
      find("currencies").replaceChildren(...currencies.map(code => new Option(code, code)));
    } catch {
      find("currencies").replaceChildren(...["CNY", "USD", "EUR", "HKD", "JPY"].map(code => new Option(code, code)));
    }
  }

  function emptyPanel(title, message) {
    const box = node("div", "empty");
    box.append(node("strong", "", title), node("p", "muted", message));
    return box;
  }

  function metric(label, value) {
    const row = node("div", "metric-row");
    row.append(node("span", "muted", label), node("span", "metric-amount", value));
    return row;
  }

  function restorePreviewRows(preview, filename) {
    const validCount = count => Number.isSafeInteger(count) && count >= 0;
    const group = (counts, labelFor) => {
      if (!counts || typeof counts !== "object" || Array.isArray(counts)) return null;
      const entries = Object.entries(counts);
      if (entries.some(([key, count]) => !labelFor(key) || !validCount(count))
        || entries.reduce((sum, [, count]) => sum + count, 0) !== preview.subscriptions) return null;
      return entries.filter(([, count]) => count > 0).map(([key, count]) => `${labelFor(key)} ${count} 项`).join(" · ");
    };
    const status = group(preview.statusCounts, key => Object.hasOwn(statuses, key) ? statuses[key] : null);
    const currencies = group(preview.currencyCounts, key => /^[A-Z]{3}$/.test(key) ? key : null);
    if (!validCount(preview.subscriptions) || !validCount(preview.budgets) || status === null || currencies === null) {
      throw new Error("本机服务返回了无效的备份预览。");
    }
    const before = storage === "ready"
      ? `${snapshot.subscriptions.length} 项订阅 · ${Object.keys(snapshot.budgets).length} 个预算`
      : "无法读取";
    const rows = [metric("备份文件", filename), metric("当前账本", before),
      metric("备份订阅", `${preview.subscriptions} 项`), metric("备份预算", `${preview.budgets} 个`)];
    if (status) rows.push(metric("订阅状态", status));
    if (currencies) rows.push(metric("订阅币种", currencies));
    return rows;
  }

  function dueText(day, label) {
    const difference = day - today;
    if (difference < 0) return `${label}逾期 ${-difference} 天`;
    if (difference === 0) return `今天${label}`;
    if (difference === 1) return `明天${label}`;
    if (difference <= 6) return `${difference} 天后${label}`;
    return `${dateString(day)} ${label}`;
  }

  function compareRecords(first, second) {
    return nameCollator.compare(first.name, second.name) || first.id.localeCompare(second.id);
  }

  function compareDates(first, second) {
    return first.date - second.date || compareRecords(first.record, second.record);
  }

  function row(record, date, kind = "续费") {
    const detail = date === null ? statuses[record.status] : dueText(date, kind);
    return recordRow(record, detail, { overdue: date !== null && date < today });
  }

  function recordRow(record, detail, { overdue = false, showAmount = true } = {}) {
    const button = node("button", "row");
    button.type = "button";
    button.disabled = storage !== "ready";
    const identity = node("span", "row-identity");
    identity.append(node("span", "row-title", record.name), node("span", "row-meta", `${categories[record.category]} · ${cycles[record.cycle]} · ${record.currencyCode}`));
    const price = node("span", "row-cost");
    if (showAmount) price.append(node("span", "metric-amount", money(units(record.amount), record.currencyCode)));
    price.append(node("span", overdue ? "warning-text" : "row-meta", detail));
    button.append(identity, price);
    button.addEventListener("click", () => openRecord(record));
    return button;
  }

  function renderForecast() {
    const days = Number(forecastHorizon.value);
    const upcomingForecast = forecast(snapshot.subscriptions, today, today + days - 1);
    find("forecast-title").textContent = `未来 ${days} 天`;
    find("forecast").replaceChildren(
      node("p", "muted", upcomingForecast.count ? `预计扣费 ${upcomingForecast.count} 笔` : "没有计划扣费"),
      ...[...upcomingForecast.totals].sort(([a], [b]) => a.localeCompare(b)).map(([code, total]) => metric(code, money(total, code))),
    );
  }

  function renderCategorySpending() {
    const totals = categorySpending(snapshot.subscriptions, today);
    const codes = [...totals.keys()].sort();
    const previous = categoryCurrency.value;
    const currency = totals.has(previous) ? previous : codes[0];
    if (codes.join(",") !== [...categoryCurrency.options].map(option => option.value).join(",")) {
      categoryCurrency.replaceChildren(...codes.map(code => new Option(code, code)));
    }
    categoryCurrency.disabled = codes.length < 2;
    if (currency) categoryCurrency.value = currency;
    const report = find("category-spending");
    if (!currency) {
      report.replaceChildren(node("p", "muted", "本月没有预计扣费。"));
      return;
    }
    const amounts = [...totals.get(currency)];
    const total = amounts.reduce((sum, [, amount]) => sum + amount, 0n);
    amounts.sort(([leftCategory, left], [rightCategory, right]) => left === right
      ? nameCollator.compare(categories[leftCategory], categories[rightCategory]) : left > right ? -1 : 1);
    report.replaceChildren(
      metric(`预计扣费合计（${currency}）`, money(total, currency)),
      ...amounts.map(([category, amount]) => metric(categories[category], money(amount, currency))),
    );
  }

  function renderDashboard() {
    const annual = annualized(snapshot.subscriptions);
    const codes = [...annual.keys()].sort((a, b) => Number(b === "CNY") - Number(a === "CNY") || a.localeCompare(b));
    const spending = find("spending");
    if (codes.length) {
      spending.replaceChildren(...codes.map((code, index) => {
        const yearly = annual.get(code);
        const monthly = (yearly + 6n) / 12n;
        const group = node("div", "hero-group");
        group.append(node("span", "currency-caption", code));
        group.append(index ? metric("月均支出", money(monthly, code)) : node("span", "hero-figure metric-amount", money(monthly, code)));
        group.append(metric("年均支出", money(yearly, code)));
        return group;
      }), node("p", "muted", "按有效的定期订阅估算"));
    } else {
      spending.replaceChildren(node("strong", "", "暂无定期支出"), node("p", "muted", "添加定期订阅后，即可查看月均和年均支出。"));
    }

    renderForecast();
    renderCategorySpending();

    const budgets = Object.keys(snapshot.budgets).sort();
    const budgetPanel = find("budget-progress");
    if (budgets.length) {
      const month = monthForecast(snapshot.subscriptions, today).totals;
      budgetPanel.replaceChildren(node("p", "muted", "本月预计扣费 / 预算"), ...budgets.map(code => {
        const amount = month.get(code) || 0n;
        const limit = units(snapshot.budgets[code]);
        const group = node("div", "budget-row");
        const chart = node("progress", amount > limit ? "over" : "");
        chart.max = 1;
        chart.value = amount >= limit ? Number(amount > 0n || limit > 0n) : Number(amount) / Number(limit);
        chart.setAttribute("aria-label", `${code} 本月预计扣费占预算比例`);
        group.append(metric(code, `${money(amount, code)} / ${money(limit, code)}`), chart);
        if (amount > limit) group.append(node("span", "warning-text", `预计超预算 ${money(amount - limit, code)}`));
        else group.append(node("span", "muted", `预计剩余 ${money(limit - amount, code)}`));
        return group;
      }));
    } else {
      budgetPanel.replaceChildren(node("p", "muted", "可在设置中按币种添加预算。"));
    }

    const upcoming = snapshot.subscriptions.map(record => ({ record, date: nextCharge(record, today) }))
      .filter(item => item.date !== null).sort(compareDates);
    find("upcoming").replaceChildren(...(upcoming.length ? upcoming.slice(0, 6).map(item => row(item.record, item.date))
      : [emptyPanel("没有待续费的订阅", "有效订阅的下次扣费会显示在这里。")]));

    const trials = trialsBetween(snapshot.subscriptions, today, today + 29).sort(compareDates);
    find("trial-agenda").replaceChildren(...(trials.length
      ? trials.map(({ record, date }) => recordRow(record, dueText(date, "试用到期"), { showAmount: false }))
      : [emptyPanel("未来 30 天没有试用到期", "为订阅填写试用结束日期后即可查看。")]));

    const reminders = [];
    for (const { record, date } of upcoming) {
      if (record.reminderDays == null) continue;
      if (date - today <= record.reminderDays) reminders.push({ record, date, kind: "续费" });
      if (record.trialEndDate) {
        const trial = serialDay(record.trialEndDate);
        if (trial >= today && trial - today <= record.reminderDays) reminders.push({ record, date: trial, kind: "试用到期" });
      }
    }
    find("reminders-section").hidden = !reminders.length;
    find("reminders").replaceChildren(...reminders.sort(compareDates).map(item => row(item.record, item.date, item.kind)));
  }

  function renderSubscriptions() {
    updateCurrencyOptions(currencyFilter);
    const terms = searchTerms(find("search").value);
    const status = find("status-filter").value;
    const category = find("category-filter").value;
    const cycle = find("cycle-filter").value;
    const currency = currencyFilter.value;
    const type = find("type-filter").value;
    const sort = find("list-sort").value;
    const filtered = Boolean(terms.length || status || category || cycle || currency || type);
    find("reset-filters").hidden = !filtered && sort === "renewal";

    const matches = snapshot.subscriptions.filter(record => (!status || status === record.status)
      && (!category || category === record.category) && (!cycle || cycle === record.cycle)
      && (!currency || currency === record.currencyCode)
      && (type !== "trial" || record.trialEndDate)
      && (type !== "once" || record.cycle === "once")
      && (type !== "recurring" || record.cycle !== "once")
      && matchesSearch(record, terms));
    const sorted = matches.map(record => ({ record, date: nextCharge(record, today) })).sort((a, b) => {
      if (sort === "name") return compareRecords(a.record, b.record);
      if (sort === "price") {
        return a.record.currencyCode.localeCompare(b.record.currencyCode) || b.record.amount - a.record.amount
          || compareRecords(a.record, b.record);
      }
      return (a.date ?? Infinity) - (b.date ?? Infinity) || compareRecords(a.record, b.record);
    });
    find("list-count").textContent = filtered ? `显示 ${sorted.length} / ${snapshot.subscriptions.length} 项` : `共 ${sorted.length} 项`;
    const rows = document.createDocumentFragment();
    let groupCurrency;
    for (const { record, date } of sorted) {
      if (sort === "price" && !currency && record.currencyCode !== groupCurrency) {
        groupCurrency = record.currencyCode;
        rows.append(node("h2", "row-group-title", groupCurrency));
      }
      rows.append(row(record, date));
    }
    if (!sorted.length) rows.append(snapshot.subscriptions.length ? emptyPanel("没有匹配的订阅", "试试其他关键词或清除筛选条件。")
      : emptyPanel("还没有订阅", "添加第一个订阅，记录价格和下次扣费日期。"));
    find("subscription-list").replaceChildren(rows);
  }

  function calendarDateLabel(day) {
    const { year, month, day: number } = dateParts(day);
    return `${year} 年 ${month} 月 ${number} 日`;
  }

  function calendarCell(day, events, inMonth) {
    const cell = node("div");
    cell.setAttribute("role", "gridcell");
    if (!inMonth) {
      cell.setAttribute("aria-hidden", "true");
      return cell;
    }

    const selected = calendarDay === day;
    const chargeCount = events?.charges.length || 0;
    const trialCount = events?.trials.length || 0;
    const description = [calendarDateLabel(day)];
    const button = node("button", "calendar-day");
    const marks = node("span", "calendar-day-marks");
    marks.setAttribute("aria-hidden", "true");
    if (chargeCount) {
      description.push(`预计扣费 ${chargeCount} 笔`);
      marks.append(node("span", "calendar-mark charge"));
    }
    if (trialCount) {
      description.push(`试用到期 ${trialCount} 项`);
      marks.append(node("span", "calendar-mark trial"));
    }

    cell.setAttribute("aria-selected", String(selected));
    button.type = "button";
    button.dataset.day = String(day);
    button.tabIndex = selected ? 0 : -1;
    button.setAttribute("aria-label", description.join("，"));
    if (day === today) button.setAttribute("aria-current", "date");
    button.append(node("span", "calendar-number", dateParts(day).day), marks);
    cell.append(button);
    return cell;
  }

  function calendarEventRows(events) {
    return [
      ...events.charges.sort(compareRecords).map(record => recordRow(record, "预计扣费")),
      ...events.trials.sort(compareRecords).map(record => recordRow(record, "试用到期", { showAmount: false })),
    ];
  }

  function renderCalendarAgenda(days) {
    const agenda = document.createDocumentFragment();
    for (const [date, events] of [...days].sort(([left], [right]) => left - right)) {
      const heading = node("h3", "agenda-day");
      const jump = node("button", "text-button", calendarDateLabel(date));
      jump.type = "button";
      jump.addEventListener("click", () => {
        selectCalendarDay(date, true);
        calendarGrid.scrollIntoView({ block: "nearest" });
      });
      heading.append(jump);
      agenda.append(heading, ...calendarEventRows(events));
    }
    if (!days.size) agenda.append(emptyPanel("本月没有符合条件的日程", "选择其他月份或调整筛选条件。"));
    find("calendar-agenda").replaceChildren(agenda);
  }

  function renderCalendar(moveFocus = false) {
    updateCurrencyOptions(calendarCurrency);
    const currency = calendarCurrency.value;
    const kind = calendarKind.value;
    const visibleRecords = currency ? snapshot.subscriptions.filter(record => record.currencyCode === currency) : snapshot.subscriptions;
    const { year, month } = dateParts(calendarDay);
    const title = `${year} 年 ${month} 月`;
    const monthTitle = find("calendar-month");
    if (monthTitle.textContent !== title) monthTitle.textContent = title;
    find("calendar-day-title").textContent = calendarDateLabel(calendarDay);
    calendarJumpDate.value = dateString(calendarDay);
    const schedule = calendarMonth(visibleRecords, calendarDay, kind);
    find("calendar-charge-legend").hidden = kind === "trials";
    find("calendar-trial-legend").hidden = kind === "charges";
    find("calendar-total-panel").hidden = kind === "trials";
    find("calendar-previous").disabled = schedule.first === firstSupportedDay;
    find("calendar-next").disabled = schedule.last === lastSupportedDay;
    const focus = moveFocus || calendarGrid.contains(document.activeElement);
    const headings = node("div", "calendar-week");
    headings.setAttribute("role", "row");
    for (const day of ["一", "二", "三", "四", "五", "六", "日"]) {
      const heading = node("span", "calendar-weekday", day);
      heading.setAttribute("role", "columnheader");
      heading.setAttribute("aria-label", `星期${day}`);
      headings.append(heading);
    }
    const grid = document.createDocumentFragment();
    grid.append(headings);
    for (let week = schedule.first - weekday(schedule.first); week <= schedule.last; week += 7) {
      const weekRow = node("div", "calendar-week");
      weekRow.setAttribute("role", "row");
      for (let day = week; day < week + 7; day++) {
        weekRow.append(calendarCell(day, schedule.days.get(day), day >= schedule.first && day <= schedule.last));
      }
      grid.append(weekRow);
    }
    calendarGrid.replaceChildren(grid);
    if (focus) calendarGrid.querySelector('[tabindex="0"]').focus({ preventScroll: true });

    const totals = [...schedule.totals].sort(([a], [b]) => a.localeCompare(b));
    find("calendar-totals").replaceChildren(...(totals.length ? totals.map(([code, amount]) => metric(code, money(amount, code)))
      : [node("p", "muted", "当月没有预计扣费。") ]));

    const events = schedule.days.get(calendarDay);
    const details = events ? calendarEventRows(events) : [emptyPanel("当日没有计划事项", "选择其他日期或调整筛选条件。")];
    find("calendar-events").replaceChildren(...details);
    renderCalendarAgenda(schedule.days);
  }

  function selectCalendarDay(day, focus = false) {
    calendarDay = Math.max(firstSupportedDay, Math.min(lastSupportedDay, day));
    renderCalendar(focus);
  }

  function onCalendarKey(event) {
    if (!event.target.matches(".calendar-day") || event.altKey || event.ctrlKey || event.metaKey) return;
    const day = Number(event.target.dataset.day);
    let target;
    switch (event.key) {
      case "ArrowLeft": target = day - 1; break;
      case "ArrowRight": target = day + 1; break;
      case "ArrowUp": target = day - 7; break;
      case "ArrowDown": target = day + 7; break;
      case "Home": target = day - weekday(day); break;
      case "End": target = day + 6 - weekday(day); break;
      case "PageUp": target = anchoredDay(dateParts(day), -1); break;
      case "PageDown": target = anchoredDay(dateParts(day), 1); break;
      default: return;
    }
    event.preventDefault();
    selectCalendarDay(target, true);
  }

  function renderSettings() {
    const entries = Object.entries(snapshot.budgets).sort(([a], [b]) => a.localeCompare(b));
    find("budget-list").replaceChildren(...entries.map(([currency, amount]) => {
      const line = node("div", "budget-setting");
      const edit = node("button", "text-button", "编辑");
      edit.type = "button";
      edit.disabled = storage !== "ready";
      edit.setAttribute("aria-label", `编辑 ${currency} 预算`);
      edit.addEventListener("click", () => openBudget(currency));
      line.append(node("span", "metric-amount", `${currency} ${money(units(amount), currency)}`), edit);
      return line;
    }));
  }

  function render() {
    renderDashboard();
    renderSubscriptions();
    renderSettings();
    if (!find("calendar").hidden) renderCalendar();
  }

  function recordInput(name) { return subscriptionForm.elements.namedItem(name); }
  function budgetInput(name) { return budgetForm.elements.namedItem(name); }

  function updateManagementLink() {
    setLink("editor-link", recordInput("managementURL").value.trim());
  }

  function updateSubscriptionPlan() {
    const renewal = recordInput("renewalDate");
    const trial = recordInput("trialEndDate");
    const cycle = recordInput("cycle").value;
    const status = recordInput("status").value;
    find("align-trial-charge").hidden = !trial.value || !trial.validity.valid || trial.value === renewal.value;
    find("complete-one-time").hidden = cycle !== "once" || status !== "active";

    let message = "填写首个扣费日后查看预计扣费。";
    if (status !== "active") message = "当前状态不安排扣费。";
    else if (renewal.value && renewal.validity.valid) {
      try {
        const date = nextCharge({ renewalDate: parseDate(renewal.value), cycle, status }, today);
        if (date === null) message = "日期范围内没有下次预计扣费。";
        else message = `${date < today ? "计划扣费已逾期" : "下次预计扣费"} · ${calendarDateLabel(date)}`;
      } catch {
        message = "请填写有效的首个扣费日。";
      }
    }
    find("editor-plan-text").textContent = message;
  }

  function editorValues() {
    return JSON.stringify([...new FormData(subscriptionForm)]);
  }

  function editorHasChanges() {
    return copyDraft || editorValues() !== editorBaseline;
  }

  function canCloseDialog(dialog) {
    if (busy) return false;
    if (dialog !== subscriptionDialog || !editorHasChanges()) return true;
    return window.confirm("放弃尚未保存的订阅更改？");
  }

  function openRecord(record = null, renewalDay = today) {
    if (storage !== "ready" || busy) return;
    editingRecord = record;
    originalManagementURL = record?.managementURL ?? null;
    copyDraft = false;
    const values = record ? {
      ...record,
      reminderDays: record.reminderDays ?? "",
      renewalDate: dateString(serialDay(record.renewalDate)),
      trialEndDate: record.trialEndDate ? dateString(serialDay(record.trialEndDate)) : "",
    } : { name: "", amount: "", currencyCode: "CNY", category: "other", cycle: "monthly", status: "active",
      renewalDate: dateString(renewalDay), trialEndDate: "", reminderDays: 3, managementURL: "", notes: "" };
    for (const input of subscriptionForm.querySelectorAll("[name]")) input.value = values[input.name];
    preset.value = "";
    find("preset-choice").hidden = Boolean(record);
    find("editor-title").textContent = record ? "编辑订阅" : "添加订阅";
    find("delete-subscription").hidden = !record;
    find("copy-subscription").hidden = !record;
    formError("subscription-error", "");
    updateManagementLink();
    updateSubscriptionPlan();
    editorBaseline = editorValues();
    subscriptionDialog.showModal();
  }

  function openBudget(currency = null) {
    if (storage !== "ready" || busy) return;
    editingBudget = currency ? { currency, amount: snapshot.budgets[currency] } : null;
    budgetInput("currencyCode").value = currency || "CNY";
    budgetInput("currencyCode").readOnly = Boolean(currency);
    budgetInput("amount").value = currency ? snapshot.budgets[currency] : "";
    find("budget-editor-title").textContent = currency ? "编辑预算" : "添加预算";
    find("delete-budget").hidden = !currency;
    formError("budget-error", "");
    budgetDialog.showModal();
    if (currency) budgetInput("amount").focus();
  }

  function uniqueID() {
    if (typeof crypto.randomUUID === "function") return crypto.randomUUID();
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    const hex = [...bytes].map(value => value.toString(16).padStart(2, "0")).join("");
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
  }

  function ensureRecordUnchanged() {
    if (editingRecord && JSON.stringify(snapshot.subscriptions.find(record => record.id === editingRecord.id)) !== JSON.stringify(editingRecord)) {
      throw new Error("此订阅已在其他窗口修改或删除。请关闭编辑框后重新打开记录。");
    }
  }

  function ensureBudgetUnchanged() {
    if (editingBudget && snapshot.budgets[editingBudget.currency] !== editingBudget.amount) {
      throw new Error("此预算已在其他窗口修改或删除。请关闭编辑框后重新打开预算。");
    }
  }

  function exceedsTextLimit(text, limit) {
    if (!characters || text.length <= limit) return false;
    let count = 0;
    for (const _ of characters.segment(text)) {
      if (++count > limit) return true;
    }
    return false;
  }

  subscriptionForm.addEventListener("submit", event => {
    event.preventDefault();
    const values = new FormData(subscriptionForm);
    operation(async () => {
      ensureRecordUnchanged();
      const name = values.get("name").trim();
      const managementAddress = values.get("managementURL").trim();
      const managementURL = usableURL(managementAddress);
      const trial = values.get("trialEndDate");
      const reminder = values.get("reminderDays");
      const notes = values.get("notes");
      if (!name) throw new Error("请输入订阅名称。");
      if (exceedsTextLimit(name, 100)) throw new Error("订阅名称最多 100 个字符。");
      if (exceedsTextLimit(notes, 2000)) throw new Error("备注最多 2,000 个字符。");
      if (managementAddress && !managementURL) throw new Error("请输入有效的 HTTP 或 HTTPS 管理网址。");
      const record = {
        id: editingRecord?.id || uniqueID(), name, amount: readAmount(values.get("amount")),
        currencyCode: values.get("currencyCode").trim().toUpperCase(), category: values.get("category"),
        cycle: values.get("cycle"), status: values.get("status"), renewalDate: parseDate(values.get("renewalDate")),
        managementURL: managementAddress === originalManagementURL ? managementAddress : managementURL?.href || "",
        notes,
      };
      if (trial) record.trialEndDate = parseDate(trial);
      if (reminder !== "") record.reminderDays = Number(reminder);
      const duplicate = findDuplicate(record, snapshot.subscriptions);
      if (duplicate && !window.confirm(`已有同名、同币种订阅「${duplicate.name}」（${duplicate.currencyCode}）。仍要保存？`)) return;
      const subscriptions = editingRecord ? snapshot.subscriptions.map(item => item.id === record.id ? record : item)
        : [...snapshot.subscriptions, record];
      await saveLedger({ ...snapshot, subscriptions });
      subscriptionDialog.close();
      notify("订阅已保存。");
    }, message => formError("subscription-error", message));
  });

  find("delete-subscription").addEventListener("click", () => {
    if (!editingRecord || !window.confirm(`删除订阅「${editingRecord.name}」？`)) return;
    operation(async () => {
      ensureRecordUnchanged();
      await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.filter(item => item.id !== editingRecord.id) });
      subscriptionDialog.close();
      notify("订阅已删除。");
    }, message => formError("subscription-error", message));
  });

  find("copy-subscription").addEventListener("click", () => {
    if (!editingRecord || busy) return;
    editingRecord = null;
    copyDraft = true;
    find("editor-title").textContent = "复制订阅";
    find("delete-subscription").hidden = true;
    find("copy-subscription").hidden = true;
    formError("subscription-error", "");
    recordInput("name").focus();
  });

  find("align-trial-charge").addEventListener("click", () => {
    const button = find("align-trial-charge");
    if (busy || button.hidden) return;
    recordInput("renewalDate").value = recordInput("trialEndDate").value;
    recordInput("renewalDate").focus();
    updateSubscriptionPlan();
  });

  find("complete-one-time").addEventListener("click", () => {
    const button = find("complete-one-time");
    if (busy || button.hidden) return;
    recordInput("status").value = "completed";
    recordInput("status").focus();
    updateSubscriptionPlan();
  });

  budgetForm.addEventListener("submit", event => {
    event.preventDefault();
    const currency = budgetInput("currencyCode").value.trim().toUpperCase();
    const amount = budgetInput("amount").value;
    operation(async () => {
      ensureBudgetUnchanged();
      if (!editingBudget && Object.hasOwn(snapshot.budgets, currency)) throw new Error("该币种已有预算，请编辑现有预算。");
      await saveLedger({ ...snapshot, budgets: { ...snapshot.budgets, [currency]: readAmount(amount) } });
      budgetDialog.close();
      notify("预算已保存。");
    }, message => formError("budget-error", message));
  });

  find("delete-budget").addEventListener("click", () => {
    if (!editingBudget || !window.confirm(`删除 ${editingBudget.currency} 预算？`)) return;
    operation(async () => {
      ensureBudgetUnchanged();
      const budgets = { ...snapshot.budgets };
      delete budgets[editingBudget.currency];
      await saveLedger({ ...snapshot, budgets });
      budgetDialog.close();
      notify("预算已删除。");
    }, message => formError("budget-error", message));
  });

  find("backup-file").addEventListener("change", event => {
    const file = event.target.files[0];
    event.target.value = "";
    if (!file) return;
    operation(async () => {
      const revision = storage === "unreadable" ? "*" : etag;
      if (!revision) throw new Error("请先重新读取账本。");
      if (file.size > 32 * 1024 * 1024) throw new Error("备份不能超过 32 MB。");
      const body = await file.arrayBuffer();
      const preview = await (await api("backup/preview", {
        method: "POST", headers: { "Content-Type": "application/json" }, body,
      })).json();
      const rows = restorePreviewRows(preview, file.name);
      pendingBackup = { body, revision };
      find("restore-summary").replaceChildren(...rows);
      formError("restore-error", "");
      restoreDialog.showModal();
    }, message => notify(message, true));
  });

  restoreConfirm.addEventListener("click", () => {
    if (!pendingBackup) return;
    operation(async () => {
      const { body, revision } = pendingBackup;
      formError("restore-error", "");
      await acceptLedger(await api("backup", {
        method: "POST", headers: { "Content-Type": "application/json", "If-Match": revision }, body,
      }));
      restoreDialog.close();
      find("storage-message").hidden = true;
      notify("备份已恢复。");
    }, (message, error) => {
      if (error.status === 409 || error.status === 412) {
        pendingBackup = null;
        formError("restore-error", "账本状态已更新。请关闭预览并重新选择备份。");
      } else {
        formError("restore-error", message);
      }
    });
  });
  restoreDialog.addEventListener("close", () => { pendingBackup = null; });

  undoBackup.addEventListener("click", () => {
    if (busy || storage !== "ready" || !undoAvailable || !etag) return;
    if (!window.confirm("撤销最近一次备份恢复，并恢复导入前的本机账本？")) return;
    operation(async () => {
      await acceptLedger(await api("backup/rollback", {
        method: "POST", headers: { "If-Match": etag },
      }));
      notify("已恢复导入前的账本。");
    }, message => notify(message, true));
  });

  forecastHorizon.replaceChildren(...forecastHorizons.map(days => new Option(`${days} 天`, String(days))));
  forecastHorizon.value = "30";
  forecastHorizon.addEventListener("change", renderForecast);
  categoryCurrency.addEventListener("change", renderCategorySpending);
  optionList(find("status-filter"), statuses, "全部状态");
  optionList(find("category-filter"), categories, "全部分类");
  optionList(find("cycle-filter"), cycles, "全部周期");
  optionList(currencyFilter, {}, "全部币种");
  optionList(calendarCurrency, {}, "全部币种");
  optionList(recordInput("status"), statuses);
  optionList(recordInput("category"), categories);
  optionList(recordInput("cycle"), cycles);
  preset.append(new Option("自行填写", ""), ...Object.keys(servicePresets).map(name => new Option(name, name)));
  preset.addEventListener("change", () => {
    if (!preset.value || editingRecord) return;
    recordInput("name").value = preset.value;
    recordInput("category").value = servicePresets[preset.value];
    recordInput("cycle").value = "monthly";
    updateSubscriptionPlan();
  });
  for (const button of all("[data-view]")) button.addEventListener("click", () => navigate(button.dataset.view));
  for (const button of all("[data-add]")) button.addEventListener("click", () => openRecord(null, button.dataset.add === "calendar" ? calendarDay : today));
  find("calendar-previous").addEventListener("click", () => selectCalendarDay(anchoredDay(dateParts(calendarDay), -1)));
  find("calendar-next").addEventListener("click", () => selectCalendarDay(anchoredDay(dateParts(calendarDay), 1)));
  find("calendar-today").addEventListener("click", () => selectCalendarDay(today));
  calendarCurrency.addEventListener("change", () => renderCalendar());
  calendarKind.addEventListener("change", () => renderCalendar());
  calendarJump.addEventListener("submit", event => {
    event.preventDefault();
    try {
      selectCalendarDay(serialDay(parseDate(calendarJumpDate.value)), true);
    } catch (error) {
      calendarJumpDate.setCustomValidity(error.message);
      calendarJumpDate.reportValidity();
    }
  });
  calendarJumpDate.addEventListener("input", () => calendarJumpDate.setCustomValidity(""));
  calendarGrid.addEventListener("keydown", onCalendarKey);
  calendarGrid.addEventListener("click", event => {
    const button = event.target.closest(".calendar-day");
    if (button) selectCalendarDay(Number(button.dataset.day), true);
  });
  for (const button of all("[data-close]")) button.addEventListener("click", () => {
    const dialog = find(button.dataset.close);
    if (canCloseDialog(dialog)) dialog.close();
  });
  for (const dialog of [subscriptionDialog, budgetDialog, restoreDialog]) dialog.addEventListener("cancel", event => {
    if (!canCloseDialog(dialog)) event.preventDefault();
  });
  window.addEventListener("beforeunload", event => {
    if (!subscriptionDialog.open || (!busy && !editorHasChanges())) return;
    event.preventDefault();
    event.returnValue = "";
  });
  for (const id of ["search", "list-sort", ...listFilters]) find(id).addEventListener("input", renderSubscriptions);
  find("reset-filters").addEventListener("click", () => {
    find("search").value = "";
    for (const id of listFilters) find(id).value = "";
    find("list-sort").value = "renewal";
    renderSubscriptions();
    find("search").focus();
  });
  recordInput("managementURL").addEventListener("input", updateManagementLink);
  for (const field of ["renewalDate", "trialEndDate", "cycle", "status"]) recordInput(field).addEventListener("input", updateSubscriptionPlan);
  find("add-budget").addEventListener("click", () => openBudget());
  find("notice-close").addEventListener("click", () => notify(""));
  find("import-backup").addEventListener("click", () => find("backup-file").click());
  find("download-diagnostics").addEventListener("click", () => operation(
    () => download("diagnostics", "SubLedger-diagnostics.json"), message => notify(message, true),
  ));
  find("download-original").addEventListener("click", () => operation(
    () => download("recovery/raw", "SubLedger-unreadable-ledger.json", true), message => notify(message, true),
  ));
  find("refresh-ledger").addEventListener("click", () => operation(async () => {
    await Promise.all([refresh(true), loadStatus()]);
    if (storage === "ready") notify("已重新读取账本。");
  }, message => notify(message, true)));
  find("quit").addEventListener("click", () => {
    if (!window.confirm("退出本机订阅账本？")) return;
    operation(async () => {
      await api("quit", { method: "POST" });
      storage = "closed";
      snapshot = empty;
      etag = null;
      render();
      notify("订阅账本已退出，可以关闭此窗口。");
    }, message => notify(message, true));
  });

  function refreshDate() {
    const fresh = todaySerial();
    if (today === fresh) return;
    today = fresh;
    render();
    if (subscriptionDialog.open) updateSubscriptionPlan();
  }

  window.setInterval(refreshDate, 30000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) refreshDate(); });
  updateControls();
  Promise.all([refresh(), loadStatus(), loadCurrencies()]);
}
