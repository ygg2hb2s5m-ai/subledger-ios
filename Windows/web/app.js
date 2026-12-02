"use strict";

const categories = {
  entertainment: "影音娱乐", productivity: "效率办公", storage: "云存储", education: "学习教育",
  health: "健康运动", utilities: "生活服务", other: "其他",
};
const cycles = { weekly: "每周", biweekly: "每两周", monthly: "每月", quarterly: "每季度", semiannual: "每半年", yearly: "每年", once: "仅一次" };
const statuses = { active: "订阅中", paused: "已暂停", cancelled: "已取消", completed: "已完成" };
const renewalModes = { unknown: "未确认", enabled: "开启", disabled: "关闭", manual: "手动续费", pendingCancellation: "待关闭", notApplicable: "不适用" };
const entitlements = { unknown: "未知", valid: "有效", grace: "宽限期有效", limited: "部分受限", suspended: "暂停使用", expired: "已失效" };
const verifications = { unknown: "未确认", userConfirmed: "用户确认", dateEstimate: "日期推算" };
const billingStates = {
  pending: "待确认", failed: "扣款失败", retrying: "重新扣款中", skipped: "已跳过", voided: "已作废",
  refundPending: "退款处理中", disputed: "存在争议",
};
const apparentBills = {
  ...billingStates, notDue: "尚未到期", unconfirmed: "待确认", paid: "已支付",
  partiallyPaid: "部分支付", partiallyRefunded: "部分退款", refunded: "已退款", refundRecorded: "已记录退款",
};
const exceptionBills = new Set(["failed", "retrying", "refundPending", "disputed"]);
const eventKinds = { created: "建立订阅", edited: "更新订阅", reviewed: "更新账单跟进", paid: "记录付款", refund: "记录退款", tracking: "调整追踪", archived: "调整归档", removed: "移除记录" };
const lifeDates = { endsOn: "权益结束", trialStartsOn: "试用开始", pausedOn: "服务暂停", resumesOn: "服务恢复", terminatedOn: "确认终止", graceEndsOn: "宽限期结束" };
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

function dayOf(date) { return date ? serialDay(date) : null; }
function billKey(id, date) { return `${(id || "").toLowerCase()}:${date}`; }

function renewalMode(record) {
  if (record.cycle === "once") return "notApplicable";
  return record.lifecycle?.renewalMode || (record.autoRenew == null ? "unknown" : record.autoRenew ? "enabled" : "disabled");
}

function repeats(record) {
  return !["disabled", "manual", "notApplicable"].includes(renewalMode(record));
}

function billingCutoff(record) {
  const life = record.lifecycle || {};
  const terminated = dayOf(life.terminatedOn) ?? Infinity;
  const ending = dayOf(life.endsOn);
  if (life.entitlement === "expired" && ending === null) return firstSupportedDay;
  if (ending === null || (repeats(record) && life.entitlement !== "expired")) return terminated;
  return Math.min(terminated, ending);
}

function billingIsPaused(record, date) {
  const life = record.lifecycle || {};
  const start = dayOf(life.pausedOn) ?? (record.status === "paused" ? -Infinity : null);
  const end = dayOf(life.resumesOn);
  return start !== null && start <= date && (end === null || date < end);
}

function canSchedule(record, date) {
  return (record.status === "active" || (record.status === "paused" && (record.lifecycle?.pausedOn || record.lifecycle?.resumesOn || record.lifecycle?.pauseBilling === false)))
    && date < billingCutoff(record);
}

function baseCharge(record, from) {
  const anchor = serialDay(record.renewalDate);
  if (record.cycle === "once" || from <= anchor) return anchor;
  if (!repeats(record)) return null;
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

function nextCharge(record, from, reviews) {
  if (!canSchedule(record, from)) return null;
  let date = baseCharge(record, from);
  while (date !== null && canSchedule(record, date)) {
    if (record.lifecycle?.pauseBilling !== false && billingIsPaused(record, date)) {
      const resumes = dayOf(record.lifecycle.resumesOn);
      if (resumes === null || !repeats(record)) return null;
      date = baseCharge(record, resumes);
      continue;
    }
    const review = reviews?.get(billKey(record.id, date));
    if (review?.state !== "skipped" && review?.state !== "voided") return date;
    if (!repeats(record)) return null;
    date = baseCharge(record, date + 1);
  }
  return null;
}

function* scheduledCharges(subscriptions, from, through, reviews) {
  for (const record of subscriptions) {
    let date = nextCharge(record, from, reviews);
    if (date === null || date < from) continue;
    while (date !== null && date <= through) {
      yield { record, date };
      date = record.cycle === "once" ? null : nextCharge(record, date + 1, reviews);
    }
  }
}

function forecast(subscriptions, from, through, reviews) {
  const totals = new Map();
  let count = 0;
  for (const { record } of scheduledCharges(subscriptions, from, through, reviews)) {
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

function monthForecast(subscriptions, today, reviews) {
  const { first, last } = monthBounds(today);
  return forecast(subscriptions, first, last, reviews);
}

function monthActuals(payments, date) {
  const { first } = monthBounds(date);
  const totals = new Map();
  for (const payment of payments) {
    const day = serialDay(payment.date);
    if (day < first || day > date) continue;
    const current = totals.get(payment.currencyCode) || { paid: 0n, refunded: 0n };
    current[payment.kind === "refund" ? "refunded" : "paid"] += units(payment.amount);
    totals.set(payment.currencyCode, current);
  }
  return totals;
}

function categorySpending(subscriptions, today, reviews) {
  const { first, last } = monthBounds(today);
  const totals = new Map();
  for (const { record } of scheduledCharges(subscriptions, first, last, reviews)) {
    if (!totals.has(record.currencyCode)) totals.set(record.currencyCode, new Map());
    const amounts = totals.get(record.currencyCode);
    amounts.set(record.category, (amounts.get(record.category) || 0n) + units(record.amount));
  }
  return totals;
}

function calendarMonth(subscriptions, selectedDay, kind = "", reviews) {
  const { first, last } = monthBounds(selectedDay);
  const days = new Map();
  const totals = new Map();

  function add(date, kind, record) {
    if (!days.has(date)) days.set(date, { charges: [], trials: [], reviews: [] });
    days.get(date)[kind].push(record);
  }

  if (kind !== "trials") {
    for (const { record, date } of scheduledCharges(subscriptions, first, last, reviews)) {
      add(date, "charges", record);
      increment(totals, record.currencyCode, units(record.amount));
    }
    const requested = new Map(subscriptions.map(record => [record.id.toLowerCase(), record]));
    for (const review of reviews?.values() || []) {
      const record = requested.get(review.subscriptionID.toLowerCase());
      const date = dayOf(review.date);
      if (!record || date < first || date > last || days.get(date)?.charges.includes(record)) continue;
      add(date, "reviews", record);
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
    if (!record.trialEndDate) continue;
    const date = serialDay(record.trialEndDate);
    if (canSchedule(record, date) && !billingIsPaused(record, date) && date >= from && date <= through) trials.push({ record, date });
  }
  return trials;
}

function weekday(date) {
  return (new Date(date * dayMilliseconds).getUTCDay() + 6) % 7;
}

function annualized(subscriptions, now = todaySerial()) {
  const totals = new Map();
  for (const record of subscriptions) {
    if (repeats(record) && canSchedule(record, now) && !(record.lifecycle?.pauseBilling !== false && billingIsPaused(record, now))) {
      increment(totals, record.currencyCode, units(record.amount) * chargesPerYear[record.cycle]);
    }
  }
  return totals;
}

function units(amount) { return BigInt(Math.round(amount * Number(scale))); }
function increment(totals, currency, amount) { totals.set(currency, (totals.get(currency) || 0n) + amount); }

const amountFormatters = new Map();
function money(amount, currency) {
  if (amount < 0n) return `−${money(-amount, currency)}`;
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
    record.planName || "", record.paymentMethod || "",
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

function moveDeckCard(subscriptions, sourceID, targetID) {
  if (sourceID === targetID) return subscriptions;
  const source = subscriptions.find(record => record.id === sourceID);
  const target = subscriptions.find(record => record.id === targetID);
  if (!source || !target || Boolean(source.archived) !== Boolean(target.archived)) return subscriptions;
  const slots = subscriptions.filter(record => Boolean(record.archived) === Boolean(source.archived));
  const targetIndex = slots.indexOf(target);
  slots.splice(slots.indexOf(source), 1);
  slots.splice(targetIndex, 0, source);
  let index = 0;
  return subscriptions.map(record => Boolean(record.archived) === Boolean(source.archived) ? slots[index++] : record);
}

function acceptsTuck(distance, velocity) {
  return distance >= 96 || (distance >= 34 && velocity >= .52);
}

function subscriptionPhase(record, today) {
  const life = record.lifecycle || {};
  const start = dayOf(record.startsOn);
  const trialStart = dayOf(life.trialStartsOn) ?? start;
  const trialEnd = dayOf(record.trialEndDate);
  const trial = trialEnd !== null && today <= trialEnd && (trialStart === null || today >= trialStart);
  if (life.terminatedOn && dayOf(life.terminatedOn) <= today) return "已终止";
  if (record.status === "cancelled") return "已取消";
  if (record.status === "completed") return "已完成";
  if (start !== null && start > today && !trial) return "待生效";
  if (life.entitlement === "expired" || (life.endsOn && today >= dayOf(life.endsOn) && !repeats(record))) return "已到期";
  if (billingIsPaused(record, today)) return "已暂停";
  return trial ? "免费试用" : "订阅中";
}

function billingSnapshot(record, date, today, review, payments = []) {
  const currency = review?.currencyCode || record.currencyCode;
  const amount = review?.amount ?? record.amount;
  let paid = 0n;
  let refunded = 0n;
  let received = false;
  for (const payment of payments) {
    if (payment.currencyCode !== currency || dayOf(payment.date) > today) continue;
    if (payment.kind === "refund") refunded += units(payment.amount);
    else {
      received = true;
      paid += units(payment.amount);
    }
  }
  let state = review?.state;
  const retainsReview = ["skipped", "voided", "disputed"].includes(state) || (state === "refundPending" && refunded === 0n);
  if (!retainsReview) {
    if (refunded > 0n && paid > 0n) state = refunded >= paid ? "refunded" : "partiallyRefunded";
    else if (refunded > 0n) state = "refundRecorded";
    else if (received && paid > 0n && paid < units(amount)) state = "partiallyPaid";
    else if (received && paid >= units(amount)) state = "paid";
    else if (!["failed", "retrying"].includes(state)) state = date > today ? "notDue" : "unconfirmed";
  }
  return { date, review, currency, amount, state, paid, refunded, label: apparentBills[state] };
}

function resolveLifecycle(record, today, bill, next) {
  const phase = subscriptionPhase(record, today);
  const life = record.lifecycle || {};
  const mode = renewalMode(record);
  const end = dayOf(life.endsOn);
  const terminated = dayOf(life.terminatedOn);
  const grace = dayOf(bill?.review?.graceEndsOn || life.graceEndsOn);
  const trial = dayOf(record.trialEndDate);
  let entitlement = life.entitlement || "unknown";
  let verification = life.verification || "unknown";
  if (entitlement === "grace" && grace !== null && grace < today) {
    entitlement = "unknown";
    verification = "unknown";
  } else if (entitlement === "unknown" && (phase === "免费试用" || (phase === "订阅中" && end !== null && end > today))) {
    entitlement = "valid";
    verification = "dateEstimate";
  }
  if (phase === "已到期" && entitlement !== "expired") {
    entitlement = "expired";
    verification = "dateEstimate";
  } else if (end !== null && end <= today && entitlement === "valid" && phase === "订阅中") {
    entitlement = "unknown";
    verification = "unknown";
  }
  const window = record.reminderDays ?? 3;
  const near = date => date !== null && date >= today && date - today <= window;
  const result = (primary, focus, focusLabel, tone = "normal") => ({ phase, primary, focus, focusLabel, tone, entitlement, verification, mode });
  if (phase === "已终止") return result(phase, terminated, "终止日期", "past");
  if (phase === "已取消" || phase === "已完成") return result(phase, phase === "已取消" ? end : null, "权益结束", "past");
  if (phase === "已到期") return result(verification === "userConfirmed" ? phase : "预计已到期", end, "权益结束", "past");
  if (phase === "待生效") return result(phase, dayOf(record.startsOn), "预计生效");
  if (exceptionBills.has(bill?.state)) {
    const retry = dayOf(bill.review?.retryOn);
    return result(bill.label, retry ?? bill.date, retry === null ? "账单日" : "预计重试", "attention");
  }
  if (entitlement === "grace" && near(grace)) return result("宽限期即将结束", grace, "宽限期结束", "notice");
  if (phase === "免费试用" && near(trial)) return result("试用即将结束", trial, "试用至", "notice");
  if (bill?.state === "unconfirmed" && (bill.date < today || bill.review)) return result(record.cycle === "once" ? "扣费待确认" : "续费待确认", bill.date, "账单日", "notice");
  if (next === today) return result(record.cycle === "once" ? "今日扣费" : "今日续费", next, "预计扣费", "notice");
  if (near(terminated ?? end)) return result("权益即将到期", terminated ?? end, terminated === null ? "权益结束" : "终止日期", "notice");
  if (near(next)) return result(record.cycle === "once" ? "即将扣费" : "即将续费", next, "预计扣费", "notice");
  if (phase === "已暂停") return result(phase, dayOf(life.resumesOn), "预计恢复", "past");
  if (phase === "免费试用") return result(phase, trial, "试用至");
  if (!repeats(record) && record.cycle !== "once") return result(mode === "disabled" ? "已关闭自动续费" : renewalModes[mode], end, "权益结束");
  return result(phase, next ?? end, next === null ? "权益结束" : "预计扣费");
}

if (typeof module !== "undefined") {
  module.exports = { serialDay, dateParts, dateString, parseDate, nextCharge, forecast, monthForecast, monthActuals, categorySpending, calendarMonth,
    trialsBetween, annualized, units, money, usableURL, readAmount, searchTerms, matchesSearch, findDuplicate, moveDeckCard, acceptsTuck,
    subscriptionPhase, billingSnapshot, resolveLifecycle, billKey, renewalMode };
}

if (typeof document !== "undefined") startApp();

function startApp() {
  const find = id => document.getElementById(id);
  const all = selector => Array.from(document.querySelectorAll(selector));
  const subscriptionForm = find("subscription-form");
  const subscriptionDialog = find("subscription-dialog");
  const paymentForm = find("payment-form");
  const paymentDialog = find("payment-dialog");
  const billingForm = find("billing-form");
  const billingDialog = find("billing-dialog");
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
  const deckCards = find("deck-cards");
  const deckDetail = find("deck-detail");
  const deckSearch = find("deck-search-field");
  const deckEntries = new Map();
  const deckAnimations = new Map();
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const listFilters = ["status-filter", "category-filter", "cycle-filter", "currency-filter", "type-filter"];
  const nameCollator = new Intl.Collator("zh-CN", { numeric: true, sensitivity: "base" });
  const characters = typeof Intl.Segmenter === "function" ? new Intl.Segmenter("zh-CN", { granularity: "grapheme" }) : null;
  const views = ["dashboard", "deck", "subscriptions", "calendar", "payments", "settings"];
  const empty = { subscriptions: [], budgets: {}, payments: [], billingReviews: [], lifecycleEvents: [] };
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
  let editingPayment = null;
  let paymentBaseline = "";
  let paymentScope = null;
  let editingBill = null;
  let billingBaseline = "";
  let reviewIndex = new Map();
  let linkedPayments = new Map();
  let reviewsBySubscription = new Map();
  let homeView = "dashboard";
  let userNavigated = false;
  let pendingBackup = null;
  let undoAvailable = false;
  let selectedDeckCard = null;
  let showArchived = false;
  let deckGesture = null;
  let suppressDeckClick = false;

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

  function navigate(view, { focus = true, subscription = null } = {}) {
    if (focus) userNavigated = true;
    if (deckGesture) releaseDeckGesture(deckGesture, true);
    for (const name of views) find(name).hidden = name !== view;
    for (const item of all(".nav-item")) {
      if (item.dataset.view === (view === "subscriptions" ? "deck" : view)) item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
    if (view === "calendar") renderCalendar();
    if (view === "deck") renderDeck();
    if (view === "payments") {
      paymentScope = subscription;
      renderPayments();
    }
    if (focus) {
      find(`${view}-title`).focus({ preventScroll: true });
      window.scrollTo(0, 0);
    }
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
    for (const form of [subscriptionForm, budgetForm, paymentForm, billingForm]) {
      for (const control of form.querySelectorAll("button, input, select, textarea")) control.disabled = busy;
    }
    for (const button of find("payment-list").querySelectorAll("button")) button.disabled = busy || storage !== "ready";
    for (const button of all(".billing-review-button")) button.disabled = busy || storage !== "ready";
    if (editingBill) find("billing-record-payment").disabled = busy || !paymentSubscriptions().has(editingBill.record.id.toLowerCase());
    find("payment-add").disabled = busy || storage !== "ready" || (!snapshot.subscriptions.length && !snapshot.payments.length);
    find("home-preference").disabled = busy || storage === "loading" || storage === "disconnected" || storage === "closed";
    for (const button of restoreDialog.querySelectorAll("button")) button.disabled = busy;
    restoreConfirm.disabled = busy || !pendingBackup;
    undoBackup.hidden = storage !== "ready" || !undoAvailable;
    undoBackup.disabled = busy;
    updateDeckControls();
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

  async function acceptLedger(response, beforeRender) {
    const data = await response.json();
    const revision = response.headers.get("ETag");
    const collections = [data.payments, data.billingReviews, data.lifecycleEvents];
    if (!Array.isArray(data.subscriptions) || !data.budgets || collections.some(value => value != null && !Array.isArray(value)) || !revision) {
      throw new Error("本机服务返回了无效的账本数据。");
    }
    snapshot = { ...empty, ...data, payments: data.payments ?? [], billingReviews: data.billingReviews ?? [], lifecycleEvents: data.lifecycleEvents ?? [] };
    etag = revision;
    undoAvailable = response.headers.get("X-Backup-Undo-Available") === "true";
    storage = "ready";
    beforeRender?.();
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

  async function saveLedger(next, beforeRender) {
    if (storage !== "ready" || !etag) throw new Error("请先重新读取账本。");
    await acceptLedger(await api("ledger", {
      method: "PUT",
      headers: { "Content-Type": "application/json", "If-Match": etag },
      body: JSON.stringify(next),
    }), beforeRender);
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

  function acceptHomePreference(preferences) {
    if (preferences.homeView !== "dashboard" && preferences.homeView !== "deck") throw new Error("无法读取启动页面设置。");
    homeView = preferences.homeView;
    find("home-preference").value = homeView;
  }

  async function loadHomePreference() {
    try {
      acceptHomePreference(await (await api("preferences")).json());
      if (!userNavigated) navigate(homeView, { focus: false });
    } catch {
      find("home-preference").value = homeView;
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

  function deckGroup() {
    return snapshot.subscriptions.filter(record => Boolean(record.archived) === showArchived);
  }

  function visibleDeckRecords() {
    const terms = searchTerms(deckSearch.value);
    return deckGroup().filter(record => matchesSearch(record, terms));
  }

  function changeArchiveMode(archived) {
    showArchived = archived;
    selectedDeckCard = null;
    find("deck-archive-toggle").setAttribute("aria-pressed", String(showArchived));
    renderDeck();
  }

  function toggleDeckSearch(open) {
    find("deck-search-row").hidden = !open;
    find("deck-search-toggle").setAttribute("aria-expanded", String(open));
    if (open) deckSearch.focus();
    else {
      deckSearch.value = "";
      renderDeck();
      find("deck-search-toggle").focus();
    }
  }

  function canReorderDeck() {
    return storage === "ready" && !busy && !searchTerms(deckSearch.value).length;
  }

  function updateDeckControls() {
    const unavailable = busy || storage !== "ready";
    const canMove = canReorderDeck() && deckCards.querySelectorAll("[data-card-id]").length > 1;
    for (const button of deckDetail.querySelectorAll("button")) {
      button.disabled = unavailable || button.dataset.orderBlocked === "true";
    }
    for (const { card, face, handle } of deckEntries.values()) {
      if (card.parentElement !== deckCards) continue;
      face.disabled = unavailable;
      handle.disabled = !canMove;
    }
  }

  function deckInitials(name) {
    const text = name.trim();
    const parts = text.split(/\s+/u);
    if (parts.length > 1 && /^[A-Za-z]/.test(parts[0])) return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
    const symbols = characters ? Array.from(characters.segment(text), part => part.segment) : Array.from(text);
    return symbols.slice(0, 2).join("").toUpperCase();
  }

  function buildDeckCard(record) {
    const card = node("div", "deck-card");
    card.dataset.cardId = record.id;
    const face = node("button", "deck-card-face");
    face.type = "button";
    face.setAttribute("aria-controls", "deck-detail");
    face.setAttribute("aria-keyshortcuts", "ArrowUp ArrowDown");
    const handle = node("button", "deck-drag-handle", "⠿");
    handle.type = "button";
    handle.setAttribute("aria-keyshortcuts", "ArrowUp ArrowDown");
    card.append(face, handle);
    const entry = { card, face, handle };
    deckEntries.set(record.id, entry);
    return entry;
  }

  function populateDeckCard(entry, record, isFront, selected) {
    const { card, face, handle } = entry;
    const tones = { entertainment: "copper", productivity: "teal", storage: "graphite", education: "indigo", health: "teal", utilities: "teal" };
    card.dataset.tone = tones[record.category] || "graphite";
    card.classList.toggle("is-front", isFront);
    card.classList.toggle("is-selected", selected);
    face.setAttribute("aria-expanded", String(selected));
    handle.setAttribute("aria-label", `调整 ${record.name} 的卡片顺序`);
    const logo = node("span", "deck-card-logo", deckInitials(record.name));
    logo.setAttribute("aria-hidden", "true");
    const amount = money(units(record.amount), record.currencyCode);
    const date = nextCharge(record, today, reviewIndex);
    const lifecycle = resolveLifecycle(record, today, relevantBill(record), date);
    const label = lifecycle.primary;
    card.dataset.lifecycleTone = lifecycle.tone;
    const focus = lifecycle.focus;
    const datePart = focus === null ? null : dateParts(focus);
    const timing = focus === null ? label : `${lifecycle.focusLabel} ${calendarDateLabel(focus)}`;
    const peek = datePart ? `${focus === today ? "今天" : `${datePart.month}月${datePart.day}日`}` : label;
    const secondary = lifecycle.tone === "normal" && label === "订阅中" ? peek
      : datePart ? `${label} · ${peek}` : label;
    const identity = node("span", "deck-card-identity");
    identity.append(node("span", "deck-card-name", record.name),
      node("span", "deck-card-meta", [record.planName, cycles[record.cycle], label].filter(Boolean).join(" · ")),
      node("span", "deck-card-peek-meta", `${cycles[record.cycle]} · ${secondary}`));
    const billing = node("span", "deck-card-billing");
    billing.append(node("span", "deck-card-price", amount), node("span", "deck-card-date", timing), node("span", "deck-card-peek-price", amount));
    face.setAttribute("aria-label", `${record.name}，${amount} ${record.currencyCode}，${cycles[record.cycle]}，${label}${timing === label ? "" : `，${timing}`}`);
    face.replaceChildren(logo, identity, billing);
  }

  function deckField(label, value) {
    const field = node("div", "deck-detail-field");
    field.append(node("dt", "muted", label), node("dd", "", value));
    return field;
  }

  function indexBills() {
    reviewIndex = new Map();
    reviewsBySubscription = new Map();
    linkedPayments = new Map();
    for (const review of snapshot.billingReviews) {
      const id = review.subscriptionID.toLowerCase();
      reviewIndex.set(billKey(id, dayOf(review.date)), review);
      if (!reviewsBySubscription.has(id)) reviewsBySubscription.set(id, []);
      reviewsBySubscription.get(id).push(review);
    }
    for (const payment of snapshot.payments) {
      if (!payment.billingDate) continue;
      const key = billKey(payment.subscriptionID, dayOf(payment.billingDate));
      if (!linkedPayments.has(key)) linkedPayments.set(key, []);
      linkedPayments.get(key).push(payment);
    }
  }

  function billAt(record, date) {
    const key = billKey(record.id, date);
    return billingSnapshot(record, date, today, reviewIndex.get(key), linkedPayments.get(key));
  }

  function relevantBills(record) {
    const dates = new Set((reviewsBySubscription.get(record.id.toLowerCase()) || []).map(review => dayOf(review.date)));
    for (const { date } of scheduledCharges([record], Math.max(firstSupportedDay, today - 30), today, reviewIndex)) dates.add(date);
    const next = nextCharge(record, today, reviewIndex);
    if (next !== null) dates.add(next);
    return [...dates].map(date => billAt(record, date)).sort((left, right) => right.date - left.date);
  }

  function needsAttention(bill) {
    return exceptionBills.has(bill.state) || (bill.date <= today && ["unconfirmed", "partiallyPaid", "refundRecorded"].includes(bill.state));
  }

  function relevantBill(record) {
    const bills = relevantBills(record);
    const past = bills.filter(bill => bill.date <= today && !["skipped", "voided"].includes(bill.state));
    return past.find(bill => exceptionBills.has(bill.state)) || past[0] || bills.find(bill => bill.date === nextCharge(record, today, reviewIndex));
  }

  function billingRow(record, date) {
    const bill = billAt(record, date);
    const wrapper = node("div", "billing-row");
    wrapper.append(recordRow(record, `${calendarDateLabel(date)} · ${bill.label}`, { showAmount: false }));
    const button = node("button", "text-button billing-review-button", "跟进");
    button.type = "button";
    button.disabled = busy || storage !== "ready";
    button.dataset.billingDate = dateString(date);
    button.dataset.subscriptionId = record.id;
    button.setAttribute("aria-label", `跟进 ${record.name} ${calendarDateLabel(date)}账单`);
    button.addEventListener("click", () => openBilling(record, date));
    const actions = node("div", "billing-row-actions");
    actions.append(node("span", "metric-amount", money(units(bill.amount), bill.currency)), button);
    wrapper.append(actions);
    return wrapper;
  }

  function showTimeline(record) {
    const details = node("details", "deck-timeline");
    details.id = "deck-lifecycle-timeline";
    details.append(node("summary", "", "生命周期记录"));
    const events = snapshot.lifecycleEvents.filter(event => event.subscriptionID.toLowerCase() === record.id.toLowerCase())
      .sort((left, right) => Date.parse(right.recordedAt) - Date.parse(left.recordedAt));
    if (!events.length) details.append(node("p", "muted", "暂无已记录的变化。"));
    else {
      const list = node("ol", "lifecycle-events");
      for (const event of events) {
        const entry = node("li");
        const recorded = new Date(event.recordedAt);
        const lines = [recorded.toLocaleString("zh-CN", { dateStyle: "medium", timeStyle: "short" }), event.source === "imported" ? "导入" : "用户记录"];
        if (event.effectiveOn) lines.push(`生效日 ${dateString(dayOf(event.effectiveOn))}`);
        entry.append(node("strong", "", eventKinds[event.kind]), node("span", "muted", lines.join(" · ")));
        if (event.before) entry.append(node("p", "muted", `原记录 ${event.before}`));
        if (event.after) entry.append(node("p", "muted", `变更后 ${event.after}`));
        if (event.note) entry.append(node("p", "", event.note));
        list.append(entry);
      }
      details.append(list);
    }
    return details;
  }

  function deckAction(id, label, action, style = "secondary", orderBlocked = false) {
    const button = node("button", style, label);
    button.type = "button";
    button.id = id;
    button.dataset.orderBlocked = String(orderBlocked);
    button.addEventListener("click", action);
    return button;
  }

  function renderDeckDetail(record, index, records) {
    if (!record) {
      deckDetail.hidden = true;
      deckDetail.replaceChildren();
      deckCards.parentElement.append(deckDetail);
      return;
    }
    deckDetail.hidden = false;
    const fields = node("dl", "deck-detail-layout");
    const date = nextCharge(record, today, reviewIndex);
    const bill = relevantBill(record);
    const lifecycle = resolveLifecycle(record, today, bill, date);
    const phase = lifecycle.phase;
    const life = record.lifecycle || {};
    const month = monthForecast([record], today, reviewIndex).totals.get(record.currencyCode) || 0n;
    fields.append(deckField("扣费金额", `${money(units(record.amount), record.currencyCode)} · ${cycles[record.cycle]}`),
      deckField("状态", statuses[record.status]), deckField("本月预计扣费", money(month, record.currencyCode)),
      deckField("下次预计扣费", date === null ? "无安排" : `${calendarDateLabel(date)}${date < today ? " · 已逾期" : ""}`),
      deckField("提醒", record.reminderDays == null ? "关闭" : record.reminderDays === 0 ? "扣费当天" : `提前 ${record.reminderDays} 天`));
    if (phase !== statuses[record.status]) fields.append(deckField("当前阶段", phase));
    if (record.trialEndDate) fields.append(deckField("试用到期", calendarDateLabel(serialDay(record.trialEndDate))));
    if (record.planName) fields.append(deckField("方案", record.planName));
    if (record.paymentMethod) fields.append(deckField("支付方式", record.paymentMethod));
    if (record.startsOn) fields.append(deckField("订阅开始日", calendarDateLabel(serialDay(record.startsOn))));
    fields.append(deckField("自动续费", renewalModes[renewalMode(record)]));
    const entitlement = entitlements[lifecycle.entitlement];
    const proof = verifications[lifecycle.verification];
    fields.append(deckField("权益记录", `${entitlement} · ${proof}`));
    for (const [key, label] of Object.entries(lifeDates)) {
      if (life[key]) fields.append(deckField(label, calendarDateLabel(dayOf(life[key]))));
    }
    if (life.trackingPaused) fields.append(deckField("账本提醒", "暂停追踪"));
    if (life.pausedOn) fields.append(deckField("暂停期间的扣费安排", life.pauseBilling === false ? "仍安排扣费" : "暂不安排扣费"));
    const billSection = node("div", "deck-bill");
    if (bill) {
      const line = `${calendarDateLabel(bill.date)} · ${bill.label} · ${money(units(bill.amount), bill.currency)}`;
      billSection.append(node("h3", "", "账单跟进"), node("p", "muted", line),
        deckAction("deck-billing-review", "查看及跟进账单", () => openBilling(record, bill.date)));
    }
    const actions = node("div", "deck-detail-actions");
    const menu = node("details", "deck-action-menu");
    const menuItems = node("div", "deck-menu-items");
    const orderBlocked = Boolean(searchTerms(deckSearch.value).length);
    actions.append(deckAction("deck-edit", "编辑订阅", () => openRecord(record), "primary"),
      deckAction("deck-payments", "付款记录", () => navigate("payments", { subscription: record.id })), menu);
    menu.append(node("summary", "secondary", "更多操作"), menuItems);
    menuItems.append(deckAction("deck-record-payment", "记录付款或退款", () => openPayment(null, record.id)),
      deckAction("deck-order-up", "上移卡片", () => shiftDeckCard(record.id, -1), "secondary", orderBlocked || index === 0),
      deckAction("deck-order-down", "下移卡片", () => shiftDeckCard(record.id, 1), "secondary", orderBlocked || index === records.length - 1),
      deckAction("deck-archive", record.archived ? "恢复卡片" : "归档卡片", () => archiveDeckCard(record)),
      deckAction("deck-delete", "删除订阅", () => deleteDeckCard(record), "danger"));
    const notes = node("div", "deck-detail-notes");
    if (record.notes) {
      notes.append(node("h3", "", "备注"), node("p", "", record.notes));
    }
    const url = usableURL(record.managementURL.trim());
    if (url) {
      const link = node("a", "secondary", "打开服务商管理页面");
      link.href = url.href;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      menuItems.append(link);
    }
    const heading = node("div", "section-header compact");
    heading.append(node("h2", "", record.name), deckAction("deck-close", "返回卡片", () => selectDeckCard(null, { focus: true }), "text-button"));
    deckDetail.replaceChildren(heading, fields, ...(bill ? [billSection] : []), ...(record.notes ? [notes] : []), showTimeline(record), actions);
    deckEntries.get(record.id).card.after(deckDetail);
  }

  function renderDeck() {
    const records = visibleDeckRecords();
    const selectedIndex = records.findIndex(record => record.id === selectedDeckCard);
    const selected = records[selectedIndex];
    const visibleOrder = selected ? records.filter(record => record !== selected).concat(selected) : records;
    const ids = new Set(records.map(record => record.id));
    for (const card of [...deckCards.children]) if (!ids.has(card.dataset.cardId)) card.remove();
    const present = new Set(snapshot.subscriptions.map(record => record.id));
    for (const id of deckEntries.keys()) if (!present.has(id)) deckEntries.delete(id);
    let position = deckCards.firstElementChild;
    for (const [index, record] of visibleOrder.entries()) {
      const entry = deckEntries.get(record.id) || buildDeckCard(record);
      populateDeckCard(entry, record, index === visibleOrder.length - 1, record === selected);
      if (entry.card !== position) deckCards.insertBefore(entry.card, position);
      position = entry.card.nextElementSibling;
    }
    if (!records.length) {
      const empty = storage === "loading" ? emptyPanel("正在读取卡片", "") : searchTerms(deckSearch.value).length
        ? emptyPanel("没有匹配的卡片", "试试其他关键词。")
        : showArchived ? emptyPanel("还没有归档卡片", "可以从卡片详情归档订阅。")
          : emptyPanel("还没有订阅卡片", "添加订阅后即可查看扣费和试用安排。");
      empty.classList.add("deck-empty");
      deckCards.append(empty);
    }
    find("deck-title").textContent = showArchived ? "归档卡片" : "订阅卡片";
    deckCards.setAttribute("aria-label", showArchived ? "归档卡片列表" : "订阅卡片列表");
    const status = `${records.length} 张${showArchived ? "归档" : ""}卡片${searchTerms(deckSearch.value).length ? " · 清除搜索后可排序" : ""}`;
    if (find("deck-status").textContent !== status) find("deck-status").textContent = status;
    renderDeckDetail(selected, selectedIndex, records);
    updateDeckControls();
  }

  function deckPositions() {
    const bounds = new Map();
    for (const card of deckCards.querySelectorAll("[data-card-id]")) bounds.set(card, card.getBoundingClientRect());
    return bounds;
  }

  // FLIP uses the same keyed card elements for the first and last positions.
  function animateDeck(firstPositions) {
    for (const [card, first] of firstPositions) {
      if (card.parentElement !== deckCards) continue;
      deckAnimations.get(card)?.cancel();
      deckAnimations.delete(card);
      if (reduceMotion.matches || typeof card.animate !== "function") continue;
      const last = card.getBoundingClientRect();
      const x = first.left - last.left;
      const y = first.top - last.top;
      if (Math.hypot(x, y) < 1) continue;
      const animation = card.animate([{ transform: `translate(${x}px, ${y}px)` }, { transform: "translate(0, 0)" }], {
        duration: 285, easing: "cubic-bezier(.2,.8,.25,1)",
      });
      deckAnimations.set(card, animation);
      animation.addEventListener("finish", () => {
        if (deckAnimations.get(card) === animation) deckAnimations.delete(card);
      });
    }
  }

  function selectDeckCard(id, { gesture, focus = false } = {}) {
    const previous = selectedDeckCard;
    const firstPositions = deckPositions();
    if (gesture) clearDeckTranslation(gesture);
    selectedDeckCard = id;
    renderDeck();
    animateDeck(firstPositions);
    const entry = deckEntries.get(id || previous);
    if (focus) entry?.face.focus({ preventScroll: true });
    if (id && entry) {
      const reveal = () => {
        if (selectedDeckCard === id && !find("deck").hidden) entry.card.scrollIntoView({ block: "nearest" });
      };
      const animation = deckAnimations.get(entry.card);
      if (animation) animation.addEventListener("finish", reveal, { once: true });
      else reveal();
    }
  }

  async function persistDeckMove(source, target, { gesture, focus = false } = {}) {
    const records = moveDeckCard(snapshot.subscriptions, source, target);
    if (!canReorderDeck() || records === snapshot.subscriptions) {
      if (gesture) clearDeckTranslation(gesture, true);
      return;
    }
    const firstPositions = deckPositions();
    await operation(async () => {
      await saveLedger({ ...snapshot, subscriptions: records }, () => {
        if (gesture) clearDeckTranslation(gesture);
      });
      animateDeck(firstPositions);
      notify("卡片顺序已保存。");
    }, message => {
      if (gesture) clearDeckTranslation(gesture, true);
      notify(message, true);
    });
    if (focus && !find("deck").hidden) deckEntries.get(source)?.face.focus({ preventScroll: true });
  }

  function shiftDeckCard(source, offset) {
    const records = visibleDeckRecords();
    const index = records.findIndex(record => record.id === source);
    if (index >= 0 && records[index + offset]) persistDeckMove(source, records[index + offset].id, { focus: true });
  }

  function clearDeckTranslation(gesture, animateReturn = false) {
    const positions = animateReturn ? deckPositions() : null;
    gesture.card.style.removeProperty("transform");
    gesture.card.classList.remove("is-dragging");
    gesture.target?.classList.remove("is-drop-target");
    if (positions) animateDeck(positions);
  }

  function releaseDeckGesture(gesture, cancel) {
    clearTimeout(gesture.hold);
    window.cancelAnimationFrame(gesture.frame);
    deckGesture = null;
    if (deckCards.hasPointerCapture(gesture.pointer)) deckCards.releasePointerCapture(gesture.pointer);
    if (gesture.mode !== "pending") suppressDeckClick = true;
    if (cancel) clearDeckTranslation(gesture, true);
  }

  function moveDeckGesture(gesture) {
    const distance = gesture.y - gesture.startY;
    if (gesture.mode === "tuck") {
      const down = Math.max(0, distance);
      gesture.card.style.transform = `translateY(${down}px) rotate(${Math.min(down / 130, 2)}deg)`;
      return;
    }
    const scrollChange = window.scrollY - gesture.startScroll;
    const translation = distance + scrollChange + gesture.orderOffset;
    gesture.card.style.transform = `translateY(${translation}px)`;
    const position = gesture.startTop + translation;
    let nearest;
    let gap = Infinity;
    for (const [card, top] of gesture.slots) {
      const separation = Math.abs(position - top);
      if (separation < gap) {
        nearest = card;
        gap = separation;
      }
    }
    if (nearest !== gesture.target) {
      gesture.target?.classList.remove("is-drop-target");
      gesture.target = nearest;
      if (nearest !== gesture.card) nearest?.classList.add("is-drop-target");
    }
  }

  function scrollDeckGesture(gesture) {
    if (deckGesture !== gesture || gesture.mode !== "sort") return;
    const edge = 64;
    const depth = gesture.y < edge ? gesture.y - edge : Math.max(0, gesture.y - (window.innerHeight - edge));
    if (depth) {
      const delta = Math.sign(depth) * Math.min(18, Math.max(2, Math.abs(depth) / 4));
      window.scrollBy(0, delta);
      moveDeckGesture(gesture);
    }
    gesture.frame = window.requestAnimationFrame(() => scrollDeckGesture(gesture));
  }

  function beginDeckGesture(gesture, mode) {
    if (deckGesture !== gesture || (mode === "sort" && !canReorderDeck())) return;
    clearTimeout(gesture.hold);
    gesture.mode = mode;
    for (const animation of deckAnimations.values()) animation.cancel();
    deckAnimations.clear();
    gesture.startScroll = window.scrollY;
    const oldTop = gesture.card.getBoundingClientRect().top + gesture.startScroll;
    if (mode === "sort" && selectedDeckCard) {
      selectedDeckCard = null;
      renderDeck();
    }
    gesture.slots = [...deckPositions()].map(([card, rect]) => [card, rect.top + gesture.startScroll]);
    gesture.startTop = gesture.slots.find(([card]) => card === gesture.card)?.[1] ?? 0;
    gesture.orderOffset = oldTop - gesture.startTop;
    gesture.card.classList.add("is-dragging");
    try { deckCards.setPointerCapture(gesture.pointer); } catch { /* Window events cover an uncaptured pointer. */ }
    if (mode === "sort") scrollDeckGesture(gesture);
    moveDeckGesture(gesture);
  }

  deckCards.addEventListener("pointerdown", event => {
    suppressDeckClick = false;
    const card = event.target.closest("[data-card-id]");
    const handle = event.target.closest(".deck-drag-handle");
    if (!event.isPrimary || event.button !== 0 || !card || deckGesture || busy || storage !== "ready") return;
    const expanded = card.classList.contains("is-selected");
    const sortable = !expanded && canReorderDeck() && visibleDeckRecords().length > 1;
    if ((!expanded && !sortable) || (event.pointerType !== "mouse" && !handle && !expanded)) return;
    const gesture = {
      card, pointer: event.pointerId, startX: event.clientX, startY: event.clientY,
      y: event.clientY, sampleTime: performance.now(), velocity: 0, mode: "pending",
    };
    deckGesture = gesture;
    if (sortable) gesture.hold = window.setTimeout(() => beginDeckGesture(gesture, "sort"), 390);
  });

  window.addEventListener("pointermove", event => {
    const gesture = deckGesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    const time = performance.now();
    const velocity = (event.clientY - gesture.y) / Math.max(1, time - gesture.sampleTime);
    // Coalesce samples to avoid a nearly simultaneous pixel of motion dominating the release velocity.
    gesture.velocity = .45 * gesture.velocity + .55 * velocity;
    gesture.sampleTime = time;
    gesture.y = event.clientY;
    if (gesture.mode === "pending") {
      const y = event.clientY - gesture.startY;
      const x = event.clientX - gesture.startX;
      if (Math.hypot(x, y) < 12) return;
      const expanded = gesture.card.classList.contains("is-selected");
      if (expanded && y > Math.abs(x) * 1.25) beginDeckGesture(gesture, "tuck");
      else {
        gesture.mode = "moved";
        releaseDeckGesture(gesture, true);
        return;
      }
    }
    event.preventDefault();
    moveDeckGesture(gesture);
  });

  window.addEventListener("pointerup", event => {
    const gesture = deckGesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    releaseDeckGesture(gesture, false);
    if (gesture.mode === "pending") return;
    const distance = event.clientY - gesture.startY;
    const velocity = performance.now() - gesture.sampleTime > 110 ? 0 : gesture.velocity;
    if (gesture.mode === "tuck" && acceptsTuck(distance, velocity)) {
      selectDeckCard(null, { gesture, focus: true });
      return;
    }
    if (gesture.mode === "sort" && gesture.target) persistDeckMove(gesture.card.dataset.cardId, gesture.target.dataset.cardId, { gesture });
    else clearDeckTranslation(gesture, true);
  });

  function cancelDeckPointer(event) {
    if (deckGesture?.pointer === event.pointerId) releaseDeckGesture(deckGesture, true);
  }

  window.addEventListener("pointercancel", cancelDeckPointer);
  deckCards.addEventListener("lostpointercapture", event => {
    if (event.target === deckCards) cancelDeckPointer(event);
  });

  deckCards.addEventListener("click", event => {
    if (suppressDeckClick && event.detail !== 0) {
      suppressDeckClick = false;
      return;
    }
    const card = event.target.closest("[data-card-id]");
    if (!card || storage !== "ready" || busy) return;
    selectDeckCard(selectedDeckCard === card.dataset.cardId ? null : card.dataset.cardId, { focus: true });
  });

  find("deck").addEventListener("keydown", event => {
    if (event.key === "Escape" && selectedDeckCard && !busy && !event.defaultPrevented) {
      event.preventDefault();
      const menu = event.target.closest(".deck-action-menu[open]");
      if (menu) {
        menu.open = false;
        menu.querySelector("summary").focus();
      } else selectDeckCard(null, { focus: true });
    }
  });

  deckCards.addEventListener("keydown", event => {
    if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return;
    const card = event.target.closest("[data-card-id]");
    if (!card || !canReorderDeck()) return;
    event.preventDefault();
    shiftDeckCard(card.dataset.cardId, event.key === "ArrowUp" ? -1 : 1);
  });

  async function archiveDeckCard(record) {
    await operation(async () => {
      const replacement = { ...record };
      if (record.archived) delete replacement.archived;
      else replacement.archived = true;
      await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.map(item => item.id === record.id ? replacement : item) });
      selectedDeckCard = null;
      notify(record.archived ? "已恢复到卡片。" : "卡片已归档。");
    }, message => notify(message, true));
    find("deck-archive-toggle").focus({ preventScroll: true });
  }

  async function deleteDeckCard(record) {
    if (!window.confirm(`删除订阅「${record.name}」？付款历史可在「付款记录」中查看。`)) return;
    await operation(async () => {
      await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.filter(item => item.id !== record.id) });
      selectedDeckCard = null;
      notify("订阅已删除。");
    }, message => notify(message, true));
    find("deck-add").focus({ preventScroll: true });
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
    const payments = preview.payments ?? 0;
    const reviews = preview.billingReviews ?? 0;
    const events = preview.lifecycleEvents ?? 0;
    if (![preview.subscriptions, preview.budgets, payments, reviews, events].every(validCount) || status === null || currencies === null) {
      throw new Error("本机服务返回了无效的备份预览。");
    }
    const before = storage === "ready"
      ? `${snapshot.subscriptions.length} 项订阅 · ${Object.keys(snapshot.budgets).length} 个预算 · ${snapshot.payments.length} 笔付款记录`
      : "无法读取";
    const rows = [metric("备份文件", filename), metric("当前账本", before),
      metric("备份订阅", `${preview.subscriptions} 项`), metric("备份预算", `${preview.budgets} 个`), metric("备份付款记录", `${payments} 笔`)];
    if (reviews) rows.push(metric("账单跟进", `${reviews} 笔`));
    if (events) rows.push(metric("生命周期记录", `${events} 项`));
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
    identity.append(node("span", "row-title", record.name), node("span", "row-meta", `${categories[record.category]} · ${cycles[record.cycle]} · ${record.currencyCode}${record.archived ? " · 已归档" : ""}`));
    const price = node("span", "row-cost");
    if (showAmount) price.append(node("span", "metric-amount", money(units(record.amount), record.currencyCode)));
    price.append(node("span", overdue ? "warning-text" : "row-meta", detail));
    button.append(identity, price);
    button.addEventListener("click", () => openRecord(record));
    return button;
  }

  function renderForecast() {
    const days = Number(forecastHorizon.value);
    const upcomingForecast = forecast(snapshot.subscriptions, today, today + days - 1, reviewIndex);
    find("forecast-title").textContent = `未来 ${days} 天`;
    find("forecast").replaceChildren(
      node("p", "muted", upcomingForecast.count ? `预计扣费 ${upcomingForecast.count} 笔` : "没有计划扣费"),
      ...[...upcomingForecast.totals].sort(([a], [b]) => a.localeCompare(b)).map(([code, total]) => metric(code, money(total, code))),
    );
  }

  function renderCategorySpending() {
    const totals = categorySpending(snapshot.subscriptions, today, reviewIndex);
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
    const monthly = monthForecast(snapshot.subscriptions, today, reviewIndex);
    const monthlyTotals = [...monthly.totals].sort(([left], [right]) => left.localeCompare(right));
    find("monthly-forecast").replaceChildren(...(monthlyTotals.length
      ? monthlyTotals.map(([code, amount]) => metric(code, money(amount, code)))
      : [node("p", "muted", "本月没有预计扣费。")]));
    const monthlyCount = find("monthly-forecast-count");
    monthlyCount.hidden = !monthly.count;
    monthlyCount.textContent = `本月计划 ${monthly.count} 笔扣费，各币种分别统计。`;
    const actual = [...monthActuals(snapshot.payments, today)].sort(([left], [right]) => left.localeCompare(right));
    const actualPanel = find("actual-spending");
    actualPanel.replaceChildren(...(actual.length ? actual.map(([code, totals]) => {
      const group = node("div", "actual-currency");
      group.append(metric(code, money(totals.paid - totals.refunded, code)),
        node("span", "muted actual-breakdown", `付款 ${money(totals.paid, code)} · 退款 ${money(totals.refunded, code)}`));
      return group;
    }) : [node("p", "muted", "本月还没有已记录的付款或退款。") ]));
    const annual = annualized(snapshot.subscriptions, today);
    const codes = [...annual.keys()].sort((a, b) => Number(b === "CNY") - Number(a === "CNY") || a.localeCompare(b));
    const spending = find("spending");
    if (codes.length) {
      spending.replaceChildren(...codes.map(code => {
        const yearly = annual.get(code);
        const average = (yearly + 6n) / 12n;
        const group = node("div", "hero-group");
        group.append(node("span", "currency-caption", code));
        group.append(metric("月均成本", money(average, code)));
        group.append(metric("年均成本", money(yearly, code)));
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
      const month = monthly.totals;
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

    const upcoming = snapshot.subscriptions.map(record => ({ record, date: nextCharge(record, today, reviewIndex) }))
      .filter(item => item.date !== null).sort(compareDates);
    find("upcoming").replaceChildren(...(upcoming.length ? upcoming.slice(0, 6).map(item => row(item.record, item.date))
      : [emptyPanel("没有待续费的订阅", "有效订阅的下次扣费会显示在这里。")]));

    const trials = trialsBetween(snapshot.subscriptions, today, today + 29).sort(compareDates);
    find("trial-agenda").replaceChildren(...(trials.length
      ? trials.map(({ record, date }) => recordRow(record, dueText(date, "试用到期"), { showAmount: false }))
      : [emptyPanel("未来 30 天没有试用到期", "为订阅填写试用结束日期后即可查看。")]));

    const reminders = [];
    for (const record of snapshot.subscriptions) {
      if (record.reminderDays == null || record.lifecycle?.trackingPaused || !canSchedule(record, today)) continue;
      const byDay = new Map();
      const add = (date, kind) => {
        if (date !== null && date >= today && date - today <= record.reminderDays && canSchedule(record, date)) {
          byDay.set(date, { record, date, kind });
        }
      };
      const next = nextCharge(record, today, reviewIndex);
      if (next !== null) {
        const bill = billAt(record, next);
        const settled = ["paid", "refunded", "partiallyRefunded"].includes(bill.state)
          || (bill.paid > 0n && bill.paid >= units(bill.amount));
        if (!settled) add(next, "续费");
      }
      add(dayOf(record.lifecycle?.endsOn), "权益到期");
      const trial = dayOf(record.trialEndDate);
      if (trial !== null && !billingIsPaused(record, trial)) add(trial, "试用到期");
      const focusBill = relevantBill(record);
      if (focusBill && ["failed", "retrying"].includes(focusBill.state)) {
        add(dayOf(focusBill.review?.retryOn), "预计重试");
        add(dayOf(focusBill.review?.graceEndsOn), "宽限期结束");
      }
      add(dayOf(record.lifecycle?.graceEndsOn), "宽限期结束");
      reminders.push(...byDay.values());
    }
    find("reminders-section").hidden = !reminders.length;
    find("reminders").replaceChildren(...reminders.sort(compareDates).map(item => row(item.record, item.date, item.kind)));
    const attention = snapshot.subscriptions.flatMap(record => relevantBills(record).filter(needsAttention).map(bill => ({ record, date: bill.date })));
    attention.sort((left, right) => right.date - left.date || compareRecords(left.record, right.record));
    find("billing-attention-section").hidden = !attention.length;
    const rows = document.createDocumentFragment();
    for (const { record, date } of attention) rows.append(billingRow(record, date));
    find("billing-attention").replaceChildren(rows);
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
    const sorted = matches.map(record => ({ record, date: nextCharge(record, today, reviewIndex) })).sort((a, b) => {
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
    const reviewCount = events?.reviews.length || 0;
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
    if (reviewCount) {
      description.push(`跟进记录 ${reviewCount} 笔`);
      marks.append(node("span", "calendar-mark review"));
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

  function calendarEventRows(events, date) {
    return [
      ...events.charges.sort(compareRecords).map(record => billingRow(record, date)),
      ...events.trials.sort(compareRecords).map(record => recordRow(record, "试用到期", { showAmount: false })),
      ...events.reviews.sort(compareRecords).map(record => billingRow(record, date)),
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
      agenda.append(heading, ...calendarEventRows(events, date));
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
    const schedule = calendarMonth(visibleRecords, calendarDay, kind, reviewIndex);
    find("calendar-charge-legend").hidden = kind === "trials";
    find("calendar-trial-legend").hidden = kind === "charges";
    find("calendar-review-legend").hidden = ![...schedule.days.values()].some(day => day.reviews.length);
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
    const details = events ? calendarEventRows(events, calendarDay) : [emptyPanel("当日没有计划事项", "选择其他日期或调整筛选条件。")];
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

  function paymentSubscriptions() {
    const choices = new Map();
    for (const payment of snapshot.payments) {
      const key = payment.subscriptionID.toLowerCase();
      if (!choices.has(key)) choices.set(key, {
        id: payment.subscriptionID, name: payment.subscriptionName, currencyCode: payment.currencyCode, paymentMethod: payment.paymentMethod, removed: true,
      });
    }
    for (const record of snapshot.subscriptions) choices.set(record.id.toLowerCase(), record);
    return choices;
  }

  function paymentRow(payment) {
    const refund = payment.kind === "refund";
    const button = node("button", "row payment-row");
    button.type = "button";
    button.disabled = busy || storage !== "ready";
    button.dataset.paymentId = payment.id;
    const identity = node("span", "row-identity");
    const date = serialDay(payment.date);
    const labels = [calendarDateLabel(date), refund ? "退款" : "付款"];
    if (payment.billingDate) labels.push(`账单日 ${dateString(dayOf(payment.billingDate))}`);
    if (payment.paymentMethod) labels.push(payment.paymentMethod);
    if (date > today) labels.push("未来日期");
    identity.append(node("span", "row-title", payment.subscriptionName), node("span", "row-meta", labels.join(" · ")));
    const amount = units(payment.amount);
    button.append(identity, node("span", `metric-amount${refund ? " refund" : ""}`, money(refund ? -amount : amount, payment.currencyCode)));
    button.addEventListener("click", () => openPayment(payment));
    return button;
  }

  function renderPayments() {
    const scope = paymentScope ? paymentSubscriptions().get(paymentScope.toLowerCase()) : null;
    if (!scope) paymentScope = null;
    find("payment-scope").hidden = !scope;
    find("payment-scope-name").textContent = scope ? scope.name : "";
    const payments = snapshot.payments.filter(payment => !paymentScope || payment.subscriptionID.toLowerCase() === paymentScope.toLowerCase())
      .sort((left, right) => serialDay(right.date) - serialDay(left.date) || left.id.localeCompare(right.id));
    find("payment-list-status").textContent = payments.length ? `${payments.length} 笔付款与退款` : "";
    const rows = document.createDocumentFragment();
    for (const payment of payments) rows.append(paymentRow(payment));
    if (!payments.length) rows.append(emptyPanel("还没有付款记录", snapshot.subscriptions.length
      ? "记录已经发生的付款或退款，即可查看实际支出。" : "添加订阅后即可记录付款或退款。"));
    find("payment-list").replaceChildren(rows);
  }

  function render() {
    indexBills();
    if (!find("deck").hidden) renderDeck();
    renderDashboard();
    renderSubscriptions();
    renderPayments();
    renderSettings();
    if (!find("calendar").hidden) renderCalendar();
  }

  function recordInput(name) { return subscriptionForm.elements.namedItem(name); }
  function budgetInput(name) { return budgetForm.elements.namedItem(name); }
  function paymentInput(name) { return paymentForm.elements.namedItem(name); }
  function billingInput(name) { return billingForm.elements.namedItem(name); }

  function updateManagementLink() {
    setLink("editor-link", recordInput("managementURL").value.trim());
  }

  function lifecycleFrom(values) {
    const lifecycle = {};
    for (const key of ["renewalMode", "entitlement", "verification"]) {
      if (values.get(key)) lifecycle[key] = values.get(key);
    }
    for (const key of Object.keys(lifeDates)) {
      if (values.get(key)) lifecycle[key] = parseDate(values.get(key));
    }
    if (values.has("trackingPaused")) lifecycle.trackingPaused = true;
    const pauseBilling = values.has("pauseBilling");
    if (lifecycle.pausedOn || !pauseBilling || editingRecord?.lifecycle?.pauseBilling != null) lifecycle.pauseBilling = pauseBilling;
    const trialEnd = values.get("trialEndDate");
    const startsOn = values.get("startsOn");
    if (trialEnd && lifecycle.trialStartsOn && dayOf(parseDate(trialEnd)) < dayOf(lifecycle.trialStartsOn)) throw new Error("试用结束日不能早于试用开始日。");
    if (startsOn && lifecycle.endsOn && dayOf(lifecycle.endsOn) < dayOf(parseDate(startsOn))) throw new Error("权益结束日不能早于订阅开始日。");
    if (lifecycle.resumesOn && (!lifecycle.pausedOn && values.get("status") !== "paused"
      || lifecycle.pausedOn && dayOf(lifecycle.resumesOn) <= dayOf(lifecycle.pausedOn))) {
      throw new Error("服务恢复日须晚于暂停日。");
    }
    return lifecycle;
  }

  function updateSubscriptionPlan() {
    const renewal = recordInput("renewalDate");
    const trial = recordInput("trialEndDate");
    const cycle = recordInput("cycle").value;
    const status = recordInput("status").value;
    find("align-trial-charge").hidden = !trial.value || !trial.validity.valid || trial.value === renewal.value;
    find("complete-one-time").hidden = cycle !== "once" || status !== "active";

    let message = "填写首个扣费日后查看预计扣费。";
    if (status === "cancelled" || status === "completed") message = "当前状态不安排扣费。";
    else if (renewal.value && renewal.validity.valid) {
      try {
        const lifecycle = lifecycleFrom(new FormData(subscriptionForm));
        const date = nextCharge({ id: editingRecord?.id, renewalDate: parseDate(renewal.value), cycle, status, lifecycle }, today, reviewIndex);
        if (date === null) message = "日期范围内没有下次预计扣费。";
        else message = `${date < today ? "计划扣费已逾期" : "下次预计扣费"} · ${calendarDateLabel(date)}`;
      } catch (error) {
        message = error.message;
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

  function paymentHasChanges() {
    return JSON.stringify([...new FormData(paymentForm)]) !== paymentBaseline;
  }

  function canCloseDialog(dialog) {
    if (busy) return false;
    if (dialog === paymentDialog) return !paymentHasChanges() || window.confirm("放弃尚未保存的付款记录更改？");
    if (dialog === billingDialog) {
      return JSON.stringify([...new FormData(billingForm)]) === billingBaseline || window.confirm("放弃尚未保存的账单跟进？");
    }
    if (dialog !== subscriptionDialog || !editorHasChanges()) return true;
    return window.confirm("放弃尚未保存的订阅更改？");
  }

  function openRecord(record = null, renewalDay = today) {
    if (storage !== "ready" || busy) return;
    editingRecord = record;
    originalManagementURL = record?.managementURL ?? null;
    copyDraft = false;
    const life = record?.lifecycle || {};
    const values = record ? {
      ...record,
      reminderDays: record.reminderDays ?? "",
      renewalDate: dateString(serialDay(record.renewalDate)),
      trialEndDate: record.trialEndDate ? dateString(serialDay(record.trialEndDate)) : "",
      startsOn: record.startsOn ? dateString(serialDay(record.startsOn)) : "",
      planName: record.planName ?? "",
      paymentMethod: record.paymentMethod ?? "",
    } : { name: "", amount: "", currencyCode: "CNY", category: "other", cycle: "monthly", status: "active",
      renewalDate: dateString(renewalDay), trialEndDate: "", reminderDays: 3, managementURL: "", notes: "",
      startsOn: "", planName: "", paymentMethod: "" };
    Object.assign(values, {
      renewalMode: record ? renewalMode(record) : "unknown", entitlement: life.entitlement || "", verification: life.verification || "",
      trackingPaused: Boolean(life.trackingPaused), pauseBilling: life.pauseBilling !== false,
    });
    for (const key of Object.keys(lifeDates)) if (life[key]) values[key] = dateString(dayOf(life[key]));
    for (const input of subscriptionForm.querySelectorAll("[name]")) {
      if (input.type === "checkbox") input.checked = Boolean(values[input.name]);
      else input.value = values[input.name] ?? "";
    }
    find("subscription-lifecycle").open = Object.keys(life).some(key => key !== "renewalMode");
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

  function openPayment(payment = null, subscription = paymentScope, bill = null) {
    if (busy || storage !== "ready") return;
    const choices = paymentSubscriptions();
    if (!choices.size) return;
    editingPayment = payment;
    const select = paymentInput("subscriptionID");
    const options = [...choices].sort(([, left], [, right]) => nameCollator.compare(left.name, right.name));
    select.replaceChildren(new Option("请选择订阅", ""), ...options.map(([key, record]) => new Option(
      `${record.name}${record.removed ? "（历史订阅）" : record.archived ? "（已归档）" : ""}`, key,
    )));
    const requested = payment?.subscriptionID || subscription || "";
    const key = requested.toLowerCase();
    select.value = choices.has(key) ? key : options.length === 1 ? options[0][0] : "";
    const record = choices.get(select.value);
    paymentInput("kind").value = payment?.kind || "paid";
    paymentInput("date").max = dateString(today);
    paymentInput("date").value = payment ? dateString(serialDay(payment.date)) : dateString(today);
    paymentInput("amount").value = payment?.amount ?? "";
    paymentInput("currencyCode").value = payment?.currencyCode || bill?.currency || record?.currencyCode || "";
    paymentInput("billingDate").value = payment?.billingDate ? dateString(dayOf(payment.billingDate)) : bill ? dateString(bill.date) : "";
    paymentInput("paymentMethod").value = payment ? payment.paymentMethod || "" : record?.paymentMethod || "";
    paymentBaseline = JSON.stringify([...new FormData(paymentForm)]);
    find("payment-editor-title").textContent = payment ? "编辑付款记录" : "记录付款或退款";
    find("delete-payment").hidden = !payment;
    formError("payment-error", "");
    paymentDialog.showModal();
    (select.value ? paymentInput("amount") : select).focus();
  }

  function openBilling(record, date) {
    if (busy || storage !== "ready") return;
    const bill = billAt(record, date);
    const review = bill.review;
    editingBill = { record, date, bill, review };
    const title = find("billing-editor-title");
    title.textContent = `${record.name} · 账单跟进`;
    const summary = find("billing-summary");
    summary.replaceChildren(metric("账单日", calendarDateLabel(date)), metric("计划金额", money(units(bill.amount), bill.currency)),
      metric("账单状态", bill.label), metric("已记录付款", money(bill.paid, bill.currency)), metric("已记录退款", money(bill.refunded, bill.currency)));
    billingInput("state").value = review?.state || "";
    for (const key of ["retryOn", "graceEndsOn"]) {
      billingInput(key).min = dateString(date);
      billingInput(key).value = review?.[key] ? dateString(dayOf(review[key])) : "";
    }
    billingInput("note").value = review?.note || "";
    find("delete-billing-review").hidden = !review;
    formError("billing-error", "");
    billingBaseline = JSON.stringify([...new FormData(billingForm)]);
    billingDialog.showModal();
    billingInput("state").focus();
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

  function ensurePaymentUnchanged() {
    if (editingPayment && JSON.stringify(snapshot.payments.find(payment => payment.id === editingPayment.id)) !== JSON.stringify(editingPayment)) {
      throw new Error("此付款记录已在其他窗口修改或删除。请关闭编辑框后重新打开记录。");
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

  function optionalLabel(text, label, isPaymentMethod = false) {
    const value = text.trim();
    if (exceedsTextLimit(value, 100)) throw new Error(`${label}最多 100 个字符。`);
    if (isPaymentMethod && /\p{Decimal_Number}{12}/u.test(value.replace(/[\p{White_Space}\p{Dash_Punctuation}]/gu, ""))) {
      throw new Error("支付方式请填写别名，例如“工资卡”。");
    }
    return value;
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
      if (editingRecord?.archived) record.archived = true;
      const plan = optionalLabel(values.get("planName"), "方案名称");
      const method = optionalLabel(values.get("paymentMethod"), "支付方式别名", true);
      if (plan) record.planName = plan;
      if (method) record.paymentMethod = method;
      if (values.get("startsOn")) record.startsOn = parseDate(values.get("startsOn"));
      record.lifecycle = lifecycleFrom(values);
      if (editingRecord?.autoRenew != null) record.autoRenew = editingRecord.autoRenew;
      const duplicate = findDuplicate(record, snapshot.subscriptions);
      if (duplicate && !window.confirm(`已有同名、同币种订阅「${duplicate.name}」（${duplicate.currencyCode}）。仍要保存？`)) return;
      const subscriptions = editingRecord ? snapshot.subscriptions.map(item => item.id === record.id ? record : item)
        : [...snapshot.subscriptions, record];
      const changeReason = values.get("changeReason").trim();
      if (exceedsTextLimit(changeReason, 500)) throw new Error("变更原因最多 500 个字符。");
      const showNewCard = !editingRecord && !find("deck").hidden;
      const next = { ...snapshot, subscriptions };
      if (changeReason) next.changeReason = changeReason;
      await saveLedger(next, () => {
        if (showNewCard) {
          showArchived = false;
          selectedDeckCard = record.id;
          find("deck-archive-toggle").setAttribute("aria-pressed", "false");
          deckSearch.value = "";
        }
      });
      subscriptionDialog.close();
      notify("订阅已保存。");
    }, message => formError("subscription-error", message));
  });

  find("delete-subscription").addEventListener("click", () => {
    if (!editingRecord || !window.confirm(`删除订阅「${editingRecord.name}」？付款历史可在「付款记录」中查看。`)) return;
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

  paymentInput("subscriptionID").addEventListener("change", () => {
    const record = paymentSubscriptions().get(paymentInput("subscriptionID").value);
    paymentInput("currencyCode").value = record?.currencyCode || "";
    paymentInput("paymentMethod").value = record?.paymentMethod || "";
    paymentInput("billingDate").value = "";
  });

  paymentForm.addEventListener("submit", event => {
    event.preventDefault();
    const values = new FormData(paymentForm);
    operation(async () => {
      ensurePaymentUnchanged();
      const record = paymentSubscriptions().get(values.get("subscriptionID"));
      if (!record) throw new Error("请选择关联订阅。");
      const date = parseDate(values.get("date"));
      if (serialDay(date) > today) throw new Error("付款日期不能晚于今天。");
      const sameSubscription = editingPayment?.subscriptionID.toLowerCase() === record.id.toLowerCase();
      const payment = {
        id: editingPayment?.id || uniqueID(), subscriptionID: sameSubscription ? editingPayment.subscriptionID : record.id,
        subscriptionName: sameSubscription ? editingPayment.subscriptionName : record.name,
        kind: values.get("kind"), date, amount: readAmount(values.get("amount")),
        currencyCode: values.get("currencyCode").trim().toUpperCase(),
      };
      const method = optionalLabel(values.get("paymentMethod"), "支付方式别名", true);
      if (method) payment.paymentMethod = method;
      if (values.get("billingDate")) payment.billingDate = parseDate(values.get("billingDate"));
      if (!editingPayment && snapshot.payments.some(existing => existing.subscriptionID.toLowerCase() === payment.subscriptionID.toLowerCase()
        && dayOf(existing.date) === dayOf(payment.date) && dayOf(existing.billingDate) === dayOf(payment.billingDate)
        && existing.kind === payment.kind && existing.currencyCode === payment.currencyCode && existing.amount === payment.amount)
        && !window.confirm("已有相同日期和金额的付款记录。仍要保存这笔交易？")) return;
      const payments = editingPayment ? snapshot.payments.map(entry => entry.id === payment.id ? payment : entry) : [...snapshot.payments, payment];
      await saveLedger({ ...snapshot, payments });
      paymentDialog.close();
      notify("付款记录已保存。");
    }, message => formError("payment-error", message));
  });

  find("delete-payment").addEventListener("click", () => {
    if (!editingPayment || !window.confirm("删除这笔付款或退款记录？")) return;
    operation(async () => {
      ensurePaymentUnchanged();
      await saveLedger({ ...snapshot, payments: snapshot.payments.filter(payment => payment.id !== editingPayment.id) });
      paymentDialog.close();
      notify("付款记录已删除。");
    }, message => formError("payment-error", message));
  });

  function ensureBillUnchanged() {
    const { record, date, review } = editingBill;
    const current = reviewIndex.get(billKey(record.id, date));
    const owner = snapshot.subscriptions.find(entry => entry.id === record.id);
    if (JSON.stringify(current) !== JSON.stringify(review) || !owner || (!review && JSON.stringify(owner) !== JSON.stringify(record))) {
      throw new Error("订阅或账单跟进已更新。请关闭后重新打开账单。");
    }
  }

  billingForm.addEventListener("submit", event => {
    event.preventDefault();
    if (!editingBill) return;
    const values = new FormData(billingForm);
    operation(async () => {
      ensureBillUnchanged();
      const { record, date, bill } = editingBill;
      const state = values.get("state");
      if (!Object.hasOwn(billingStates, state)) throw new Error("请选择账单跟进状态。");
      const entry = { subscriptionID: record.id, date: dateParts(date), amount: bill.amount, currencyCode: bill.currency, state };
      for (const field of ["retryOn", "graceEndsOn"]) {
        if (!values.get(field)) continue;
        entry[field] = parseDate(values.get(field));
        if (dayOf(entry[field]) < date) throw new Error("重试和宽限日期不能早于账单日。");
      }
      const note = values.get("note").trim();
      if (exceedsTextLimit(note, 2000)) throw new Error("跟进备注最多 2,000 个字符。");
      if (note) entry.note = note;
      const key = billKey(record.id, date);
      const billingReviews = snapshot.billingReviews.filter(item => billKey(item.subscriptionID, dayOf(item.date)) !== key);
      await saveLedger({ ...snapshot, billingReviews: [...billingReviews, entry] });
      billingDialog.close();
      notify("账单跟进已保存。");
    }, message => formError("billing-error", message));
  });

  find("delete-billing-review").addEventListener("click", () => {
    if (!editingBill?.review || !window.confirm("清除这笔账单的手动跟进状态？")) return;
    operation(async () => {
      ensureBillUnchanged();
      const key = billKey(editingBill.record.id, editingBill.date);
      const billingReviews = snapshot.billingReviews.filter(item => billKey(item.subscriptionID, dayOf(item.date)) !== key);
      await saveLedger({ ...snapshot, billingReviews });
      billingDialog.close();
      notify("已清除账单跟进。");
    }, message => formError("billing-error", message));
  });

  find("billing-record-payment").addEventListener("click", () => {
    if (!editingBill || !canCloseDialog(billingDialog)) return;
    const { record, bill } = editingBill;
    billingDialog.close();
    openPayment(null, record.id, bill);
  });
  billingDialog.addEventListener("close", () => { editingBill = null; });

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
  optionList(recordInput("renewalMode"), renewalModes);
  optionList(recordInput("entitlement"), entitlements, "未填写");
  optionList(recordInput("verification"), verifications, "未填写");
  optionList(billingInput("state"), billingStates, "请选择状态");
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
  find("deck-archive-toggle").addEventListener("click", () => changeArchiveMode(!showArchived));
  find("deck-search-toggle").addEventListener("click", () => toggleDeckSearch(find("deck-search-row").hidden));
  deckSearch.addEventListener("input", renderDeck);
  deckSearch.addEventListener("keydown", event => {
    if (event.key === "Escape") {
      event.preventDefault();
      toggleDeckSearch(false);
    }
  });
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
  for (const dialog of [subscriptionDialog, paymentDialog, billingDialog, budgetDialog, restoreDialog]) dialog.addEventListener("cancel", event => {
    if (!canCloseDialog(dialog)) event.preventDefault();
  });
  window.addEventListener("beforeunload", event => {
    const draft = (subscriptionDialog.open && (busy || editorHasChanges())) || (paymentDialog.open && (busy || paymentHasChanges()))
      || (billingDialog.open && (busy || JSON.stringify([...new FormData(billingForm)]) !== billingBaseline));
    if (!draft) return;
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
  for (const field of ["startsOn", "renewalDate", "trialEndDate", "cycle", "status", "renewalMode", "entitlement", "verification", "pauseBilling", ...Object.keys(lifeDates)]) {
    recordInput(field).addEventListener("input", updateSubscriptionPlan);
  }
  find("payment-add").addEventListener("click", () => openPayment());
  find("payment-show-all").addEventListener("click", () => navigate("payments"));
  find("home-preference").addEventListener("change", event => {
    const selected = event.target.value;
    operation(async () => {
      const response = await api("preferences", {
        method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ homeView: selected }),
      });
      acceptHomePreference(await response.json());
      notify("启动页面已更新。");
    }, message => {
      find("home-preference").value = homeView;
      notify(message, true);
    });
  });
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
    if (paymentDialog.open) paymentInput("date").max = dateString(today);
  }

  window.setInterval(refreshDate, 30000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) refreshDate(); });
  updateControls();
  render();
  Promise.all([refresh(), loadStatus(), loadCurrencies(), loadHomePreference()]);
}
