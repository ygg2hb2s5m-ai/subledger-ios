"use strict";

const ui = typeof window !== "undefined" ? window.LedgerI18n : null;
const t = (key, values) => ui ? ui.t(key, values) : key;
const uiNumber = (value, options) => ui ? ui.number(value, options) : String(value);
const editableAmount = value => uiNumber(value, { useGrouping: false, maximumFractionDigits: 4 });
const uiDate = (value, options) => ui ? ui.date(value, options) : new Intl.DateTimeFormat("zh-Hans", { calendar: "gregory", ...options }).format(value);
const uiCompare = (first, second) => ui ? ui.compare(first, second) : first.localeCompare(second, "zh-Hans", { numeric: true, sensitivity: "base" });

function localizedLabels(source) {
  const labels = {};
  for (const [key, phrase] of Object.entries(source)) {
    Object.defineProperty(labels, key, { enumerable: true, get: () => t(phrase) });
  }
  return labels;
}

function localizeServiceMessage(message) {
  const recovered = /^账本已恢复。原文件已另存为 (.+)。$/u.exec(message || "");
  return recovered ? t("账本已恢复。原文件已另存为 {file}。", { file: recovered[1] }) : t(message);
}

const categories = localizedLabels({
  entertainment: "影音娱乐", productivity: "效率办公", storage: "云存储", education: "学习教育",
  health: "健康运动", utilities: "生活服务", other: "其他",
});
const cycles = localizedLabels({ weekly: "每周", biweekly: "每两周", monthly: "每月", quarterly: "每季度", semiannual: "每半年", yearly: "每年", once: "仅一次" });
const statuses = localizedLabels({ active: "订阅中", paused: "已暂停", cancelled: "已取消", completed: "已完成" });
const renewalModes = localizedLabels({ unknown: "未确认", enabled: "开启", disabled: "已关闭", manual: "手动续费", pendingCancellation: "待关闭", notApplicable: "不适用" });
const entitlements = localizedLabels({ unknown: "未知", valid: "有效", grace: "宽限期有效", limited: "部分受限", suspended: "暂停使用", expired: "已失效" });
const verifications = localizedLabels({ unknown: "未确认", userConfirmed: "用户确认", dateEstimate: "日期推算" });
const billingStateNames = {
  pending: "待确认", failed: "扣款失败", retrying: "重新扣款中", skipped: "已跳过", voided: "已作废",
  refundPending: "退款处理中", disputed: "存在争议",
};
const billingStates = localizedLabels(billingStateNames);
const apparentBills = localizedLabels({
  ...billingStateNames, notDue: "尚未到期", unconfirmed: "待确认", paid: "已支付",
  partiallyPaid: "部分支付", partiallyRefunded: "部分退款", refunded: "已退款", refundRecorded: "已记录退款",
});
const exceptionBills = new Set(["failed", "retrying", "refundPending", "disputed"]);
const settledChargeStates = new Set(["paid", "skipped", "voided", "refunded", "partiallyRefunded"]);
const actionKinds = localizedLabels({
  trialEnding: "试用即将结束", billUnconfirmed: "账单待确认", paymentIssue: "扣款异常",
  budgetExceeded: "本月预算超出", missingDetails: "订阅资料待补充", backupIssue: "备份需要检查",
});
const backupKinds = localizedLabels({ daily: "每日自动备份", manual: "手动备份", upgrade: "升级前备份" });
const eventKinds = localizedLabels({ created: "建立订阅", edited: "更新订阅", reviewed: "更新账单跟进", paid: "记录付款", refund: "记录退款",
  tracking: "调整追踪", archived: "调整归档", removed: "移除记录", restored: "恢复订阅", priceChanged: "调整价格",
  planChanged: "变更套餐", paymentMethodChanged: "变更支付方式", renewalChanged: "调整续费", lifecycleChanged: "更新生命周期" });
const lifeDates = localizedLabels({ endsOn: "权益结束", trialStartsOn: "试用开始", pausedOn: "服务暂停", resumesOn: "服务恢复", terminatedOn: "确认终止", graceEndsOn: "宽限期结束" });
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
  if (!match) throw new Error(t("请输入有效的日期。"));
  const [, year, month, day] = match.map(Number);
  const result = { year, month, day };
  if (year < 1 || dateString(serialDay(result)) !== value) throw new Error(t("请输入有效的日期。"));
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
  const earliest = Math.max(dayOf(record.startsOn) ?? firstSupportedDay, dayOf(record.trialEndDate) ?? firstSupportedDay);
  const start = Math.max(from, earliest);
  if (!canSchedule(record, start)) return null;
  let date = baseCharge(record, start);
  while (date !== null && date >= earliest && canSchedule(record, date)) {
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

function calendarMonth(subscriptions, selectedDay, kind = "", reviews, payments = []) {
  const { first, last } = monthBounds(selectedDay);
  const days = new Map();
  const totals = new Map();

  function add(date, kind, record) {
    if (!days.has(date)) days.set(date, { charges: [], trials: [], reviews: [], payments: [] });
    days.get(date)[kind].push(record);
  }

  if (!kind || kind === "charges") {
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
  if (!kind || kind === "trials") {
    for (const { record, date } of trialsBetween(subscriptions, first, last)) add(date, "trials", record);
  }
  if (!kind || kind === "payments") {
    for (const payment of payments) {
      const date = serialDay(payment.date);
      if (date >= first && date <= last) add(date, "payments", payment);
    }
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
  const language = ui?.locale || "zh-Hans";
  const key = `${language}:${currency}`;
  if (!amountFormatters.has(key)) {
    const native = new Intl.NumberFormat(language, { style: "currency", currency });
    const numbers = new Intl.NumberFormat(language, { useGrouping: false });
    amountFormatters.set(key, {
      minimum: native.resolvedOptions().minimumFractionDigits,
      digits: Array.from({ length: 10 }, (_, value) => numbers.format(value)),
      byFraction: new Map(),
    });
  }
  const cache = amountFormatters.get(key);
  const absolute = amount < 0n ? -amount : amount;
  const fraction = (absolute % scale).toString().padStart(4, "0").replace(/0+$/, "");
  const precision = Math.max(cache.minimum, fraction.length);
  if (!cache.byFraction.has(precision)) {
    cache.byFraction.set(precision, new Intl.NumberFormat(language, {
      style: "currency", currency, minimumFractionDigits: precision, maximumFractionDigits: precision,
    }));
  }
  const whole = absolute / scale;
  const integer = amount < 0n ? (whole === 0n ? -0 : -whole) : whole;
  return cache.byFraction.get(precision).formatToParts(integer).map(part => {
    if (part.type !== "fraction") return part.value;
    return fraction.padEnd(precision, "0").replace(/[0-9]/g, digit => cache.digits[digit]);
  }).join("");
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

const amountSeparators = new Map();

function readAmount(value) {
  const locale = ui?.locale || "zh-Hans";
  if (!amountSeparators.has(locale)) {
    amountSeparators.set(locale, new Intl.NumberFormat(locale).formatToParts(1.1).find(part => part.type === "decimal")?.value || ".");
  }
  const normalized = value.trim().normalize("NFKC").replace(/[٠-٩۰-۹]/gu, digit => String(digit.charCodeAt(0) & 15))
    .replaceAll("٫", ".").replaceAll(amountSeparators.get(locale), ".");
  if (!/^(?:\d+(?:\.\d{1,4})?|\.\d{1,4})$/.test(normalized) || Number(normalized) > 999999999) {
    throw new Error(t("金额须介于 0 和 999,999,999 之间，最多 4 位小数。"));
  }
  return Number(normalized);
}

function foldedSearch(text) {
  return text.normalize("NFKD").replace(/\p{Mark}/gu, "").toLowerCase();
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
  return distance >= 120 || (distance >= 34 && velocity >= .8);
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
  const appearanceDialog = find("appearance-dialog");
  const appearanceForm = find("appearance-form");
  const backupPasswordDialog = find("backup-password-dialog");
  const backupPasswordForm = find("backup-password-form");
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
  const deckStage = find("deck-stage");
  const deckInspector = find("deck-inspector");
  const deckPreview = find("deck-preview");
  const undoDeleteToast = find("deck-undo-toast");
  const deckQuery = find("deck-query");
  const deckSearchToggle = find("deck-search-toggle");
  const deckSearchRow = find("deck-search-row");
  const deckSearch = find("deck-search-field");
  const deckSearchClear = find("deck-search-clear");
  const deckViewMenu = find("deck-view-menu");
  const deckSort = find("deck-sort");
  const deckEntries = new Map();
  const deckAnimations = new Map();
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const systemAppearance = window.matchMedia("(prefers-color-scheme: dark)");
  const wideDeck = window.matchMedia("(min-width: 68rem)");
  const listFilters = ["status-filter", "category-filter", "cycle-filter", "currency-filter", "type-filter"];
  const characters = typeof Intl.Segmenter === "function" ? new Intl.Segmenter(undefined, { granularity: "grapheme" }) : null;
  const views = ["dashboard", "actions", "deck", "subscriptions", "calendar", "bills", "payments", "settings", "data-manager"];
  const primaryView = { actions: "dashboard", subscriptions: "deck", bills: "calendar", payments: "calendar", "data-manager": "settings" };
  const empty = { subscriptions: [], budgets: {}, payments: [], billingReviews: [], lifecycleEvents: [], recentlyDeleted: [] };
  let snapshot = empty;
  let etag = null;
  let storage = "loading";
  let busy = false;
  let today = todaySerial();
  let calendarDay = today;
  let editingRecord = null;
  let originalManagementURL = null;
  let originalCardTheme = null;
  let recordAppearance = null;
  let recordAppearanceBaseline = null;
  let appearanceSession = null;
  let appearancePreviewEntry = null;
  let appearanceImporting = false;
  let editorBaseline = "";
  let copyDraft = false;
  let editingBudget = null;
  let budgetBaseline = "";
  let editingPayment = null;
  let paymentBaseline = "";
  let paymentFocus = null;
  let paymentScope = null;
  let editingBill = null;
  let billingBaseline = "";
  let reviewIndex = new Map();
  let linkedPayments = new Map();
  let reviewsBySubscription = new Map();
  let paymentsBySubscription = new Map();
  let displayPreferencesLoading = true;
  let homeView = "dashboard";
  let appearanceMode = "system";
  let appLanguage = "system";
  let languageReady = false;
  let cardDensity = "standard";
  const cardPreferenceDefaults = {
    cardDefaultPreset: "", cardDynamicBackgrounds: true, cardGloss: true, cardTilt: true, cardParallax: true,
    cardHaptics: true, cardReduceOnLowPower: true, cardSounds: false, cardDeleteEffect: "shred", cardAnimationSpeed: "standard",
  };
  let cardPreferences = { ...cardPreferenceDefaults };
  let lowBattery = false;
  let userNavigated = false;
  let pendingBackup = null;
  let lockedBackup = null;
  let actionCenter = null;
  let actionCenterRevision = null;
  let actionLoadID = 0;
  let actionLoadError = "";
  let rulesDirty = false;
  let billLedger = null;
  let billLedgerIndex = new Map();
  let billRange = null;
  let billLoadID = 0;
  let billLoadError = "";
  let backupCenter = null;
  let backupLoadID = 0;
  let backupLoadError = "";
  let backupSettingsDirty = false;
  let dataIntegrity = null;
  let undoAvailable = false;
  let selectedDeckCard = null;
  let showArchived = false;
  let deckSearchOrigin = null;
  let deckGesture = null;
  let suppressDeckClick = false;
  let deckOrigin = null;
  let deckTransition = 0;
  let deckDetailAnimation = null;
  let deckStackAnimation = null;
  let arrivingDeckCard = null;
  let deckRemoval = null;
  let undoDeletedCard = null;
  let undoDeleteTimer = 0;

  function node(tag, className, text) {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text !== undefined) element.textContent = text;
    return element;
  }

  function optionList(select, entries, blank) {
    const current = select.value;
    const options = Object.entries(entries).map(([value, label]) => new Option(label, value));
    if (blank) options.unshift(new Option(blank, ""));
    select.replaceChildren(...options);
    if (options.some(option => option.value === current)) select.value = current;
  }

  function updateCurrencyOptions(select) {
    const currencies = new Set(snapshot.subscriptions.map(record => record.currencyCode));
    if (select === calendarCurrency) for (const payment of snapshot.payments) currencies.add(payment.currencyCode);
    const codes = [...currencies].sort();
    const options = [...select.options].slice(1).map(option => option.value);
    if (select.options[0]?.text === t("全部币种") && codes.length === options.length && codes.every((code, index) => code === options[index])) return;
    const selected = select.value;
    select.replaceChildren(new Option(t("全部币种"), ""), ...codes.map(code => new Option(code, code)));
    select.value = codes.includes(selected) ? selected : "";
  }

  function navigate(view, { focus = true, subscription = null } = {}) {
    if (focus) userNavigated = true;
    if (deckGesture) releaseDeckGesture(deckGesture, true);
    if (view !== "deck") {
      finishDeckEffect();
      finishDeckTransition();
    }
    find("startup-status").hidden = true;
    for (const name of views) find(name).hidden = name !== view;
    for (const item of all(".nav-item")) {
      if (item.dataset.view === (primaryView[view] || view)) item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
    if (view === "calendar") renderCalendar();
    if (view === "deck") renderDeck();
    if (view === "actions") {
      renderActionCenter();
      if (actionCenterRevision !== etag || actionLoadError) void loadActionCenter();
    }
    if (view === "bills") {
      renderBillLedger();
      void loadBillLedger();
    }
    if (view === "data-manager") {
      renderBackupCenter();
      void loadBackupCenter();
    }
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
    for (const id of ["refresh-ledger", "download-diagnostics", "download-original", "quit"]) {
      find(id).disabled = busy || storage === "loading" || storage === "closed";
    }
    for (const button of all("[data-import-backup]")) button.disabled = busy || !["ready", "unreadable"].includes(storage);
    find("download-original").hidden = storage !== "unreadable";
    for (const form of [subscriptionForm, budgetForm, paymentForm, billingForm, backupPasswordForm, appearanceForm]) {
      for (const control of form.querySelectorAll("button, input, select, textarea")) control.disabled = busy;
    }
    find("appearance-save").disabled = busy || appearanceImporting;
    find("appearance-photo").disabled = busy || appearanceImporting;
    find("deck-undo-delete").disabled = busy || storage !== "ready";
    updatePaymentControls();
    for (const button of all(".billing-review-button")) button.disabled = busy || storage !== "ready";
    if (editingBill) find("billing-record-payment").disabled = busy || !paymentSubscriptions().has(editingBill.record.id.toLowerCase());
    const displayDisabled = displayPreferencesLoading || busy || storage === "loading" || storage === "disconnected" || storage === "closed";
    for (const control of all("[data-appearance-pref], #default-card-appearance, #app-language, #appearance-mode, #home-preference, #deck-density, #card-density-preference")) {
      control.disabled = displayDisabled;
    }
    for (const button of restoreDialog.querySelectorAll("button")) button.disabled = busy;
    restoreConfirm.disabled = busy || !pendingBackup;
    for (const undo of all("[data-undo-backup]")) {
      undo.hidden = storage !== "ready" || !undoAvailable;
      undo.disabled = busy;
    }
    updateDeckControls();
    updateOperationControls();
    find("main").setAttribute("aria-busy", String(storage === "loading" || busy));
    const local = find("device-status");
    local.textContent = { loading: t("正在连接账本"), ready: t("账本保存在本机"), unreadable: t("账本需要恢复"), disconnected: t("本机服务连接中断"), closed: t("应用已退出") }[storage];
    local.parentElement.classList.toggle("warn", storage !== "ready" && storage !== "loading");
  }

  async function api(path, options) {
    const response = await fetch(`./api/${path}`, { cache: "no-store", ...options });
    if (response.ok) return response;
    const body = await response.json().catch(() => ({}));
    const error = new Error(typeof body.message === "string" ? localizeServiceMessage(body.message) : t("本机服务无法完成操作。"));
    error.status = response.status;
    throw error;
  }

  async function download(path, filename, stream = false) {
    const response = await api(path, stream ? { headers: { Range: "bytes=0-0" } } : undefined);
    if (!stream) return saveBlob(await response.blob(), filename);
    // Check access first, then let the browser stream the original to disk.
    await response.body?.cancel();
    const link = node("a");
    link.href = `./api/${path}`;
    link.download = filename;
    document.body.append(link);
    link.click();
    link.remove();
  }

  async function acceptLedger(response, beforeRender) {
    const data = await response.json();
    const revision = response.headers.get("ETag");
    const collections = [data.payments, data.billingReviews, data.lifecycleEvents, data.recentlyDeleted];
    if (!Array.isArray(data.subscriptions) || !data.budgets || collections.some(value => value != null && !Array.isArray(value)) || !revision) {
      throw new Error(t("本机服务返回了无效的账本数据。"));
    }
    snapshot = { ...empty, ...data, payments: data.payments ?? [], billingReviews: data.billingReviews ?? [],
      lifecycleEvents: data.lifecycleEvents ?? [], recentlyDeleted: data.recentlyDeleted ?? [] };
    etag = revision;
    undoAvailable = response.headers.get("X-Backup-Undo-Available") === "true";
    storage = "ready";
    billLedgerIndex.clear();
    beforeRender?.();
    render();
    void loadActionCenter();
    if (!find("bills").hidden) void loadBillLedger();
    if (!find("data-manager").hidden) void loadBackupCenter();
  }

  async function refresh(reloadDisk = false) {
    try {
      const response = reloadDisk ? await api("reload", { method: "POST" }) : await api("ledger");
      await acceptLedger(response);
      find("storage-message").hidden = true;
    } catch (error) {
      etag = null;
      storage = error.status === 409 ? "unreadable" : "disconnected";
      actionCenter = null;
      actionCenterRevision = null;
      billLedger = null;
      billLedgerIndex.clear();
      if (storage === "unreadable") snapshot = empty;
      const message = storage === "unreadable" ? t("{message} 可在设置中恢复备份。", { message: error.message }) : t("无法连接本机账本。请确认应用仍在运行，然后重新读取。");
      find("storage-message").textContent = message;
      find("storage-message").hidden = false;
      notify(message, true);
      render();
      if (!find("data-manager").hidden) void loadBackupCenter();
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
        ? t("账本在另一个窗口发生了变化。已重新读取，请核对后再提交。")
        : error instanceof TypeError ? t("本机服务连接中断，请重新读取账本。") : error.message;
      onError(message, error);
    } finally {
      busy = false;
      updateControls();
    }
  }

  async function saveLedger(next, beforeRender) {
    if (storage !== "ready" || !etag) throw new Error(t("请先重新读取账本。"));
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

  async function chooseLanguage(preference, force = false) {
    if (!ui) return;
    if (!force && languageReady && preference === appLanguage) return;
    appLanguage = preference;
    await ui.use(preference);
    languageReady = true;
    find("app-language").value = preference;
    ui.apply();
    populateLocalizedOptions();
    initialiseAppearanceFields();
    displayCardPreferences();
    finishDeckEffect();
    if (undoDeletedCard) find("deck-undo-message").textContent = t("{name} 已移入最近删除。", { name: undoDeletedCard.name });
    notify("");
    render();
    updateControls();
  }

  function displayAppAppearance() {
    find("appearance-mode").value = appearanceMode;
    const systemMode = systemAppearance.matches ? "dark" : "light";
    document.documentElement.dataset.appearance = appearanceMode === "system" ? systemMode : appearanceMode;
  }

  async function acceptDisplayPreferences(preferences) {
    if (!["dashboard", "deck", "calendar"].includes(preferences.homeView)) throw new Error(t("无法读取启动页面设置。"));
    homeView = preferences.homeView;
    find("home-preference").value = homeView;
    appearanceMode = ["light", "dark"].includes(preferences.appearanceMode) ? preferences.appearanceMode : "system";
    displayAppAppearance();
    if (["compact", "standard", "spacious"].includes(preferences.cardDensity)) cardDensity = preferences.cardDensity;
    find("deck").dataset.density = cardDensity;
    find("deck-density").value = find("card-density-preference").value = cardDensity;
    cardPreferences = { ...cardPreferenceDefaults };
    for (const [key, fallback] of Object.entries(cardPreferenceDefaults)) {
      if (typeof preferences[key] === typeof fallback) cardPreferences[key] = preferences[key];
    }
    const preference = Object.hasOwn(ui?.languages || {}, preferences.appLanguage) ? preferences.appLanguage : "system";
    await chooseLanguage(preference);
    displayCardPreferences();
    refreshArtwork();
  }

  async function loadDisplayPreferences() {
    try {
      await acceptDisplayPreferences(await (await api("preferences")).json());
    } catch {
      find("home-preference").value = homeView;
      await chooseLanguage("system");
      displayCardPreferences();
    } finally {
      if (!userNavigated) navigate(homeView, { focus: false });
      displayPreferencesLoading = false;
      updateControls();
    }
  }

  function displayCardPreferences() {
    const preset = window.CardAppearance?.presets.find(item => item.id === cardPreferences.cardDefaultPreset);
    find("card-default-current").textContent = preset ? t("默认主题 {name}", { name: t(preset.name) }) : t("默认随订阅分类配色");
    for (const control of all("[data-appearance-pref]")) {
      const value = cardPreferences[control.dataset.appearancePref];
      if (control.type === "checkbox") control.checked = value;
      else control.value = value;
    }
  }

  async function writeDisplayPreference(field, value) {
    const response = await api("preferences", {
      method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ [field]: value }),
    });
    const before = deckPositions();
    await acceptDisplayPreferences(await response.json());
    animateDeck(before, { duration: 245 });
  }

  async function updateDisplayPreference(control, field, value, message) {
    const hadFocus = document.activeElement === control;
    await operation(async () => {
      await writeDisplayPreference(field, value);
      if (message) notify(message);
    }, error => {
      find("home-preference").value = homeView;
      find("app-language").value = appLanguage;
      find("deck-density").value = find("card-density-preference").value = cardDensity;
      displayAppAppearance();
      displayCardPreferences();
      notify(error, true);
    });
    if (hadFocus && document.activeElement === document.body && control.isConnected && !control.disabled && !control.closest("[hidden]")) {
      control.focus({ preventScroll: true });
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

  function operationMetric(label, value) {
    const group = node("div", "operation-metric");
    group.append(node("dt", "", label), node("dd", "", value));
    return group;
  }

  function operationButton(label, action, style = "secondary") {
    const button = node("button", style, label);
    button.type = "button";
    button.addEventListener("click", action);
    return button;
  }

  function operationDate(value) {
    if (!value) return null;
    try {
      const day = serialDay(typeof value === "string" ? parseDate(value) : value);
      return Number.isInteger(day) && day >= firstSupportedDay && day <= lastSupportedDay ? day : null;
    } catch {
      return null;
    }
  }

  function formatOperationDate(value) {
    const day = operationDate(value);
    return day === null ? "" : calendarDateLabel(day);
  }

  function subscriptionByID(id) {
    if (typeof id !== "string") return null;
    return snapshot.subscriptions.find(item => item.id.toLowerCase() === id.toLowerCase());
  }

  function updateOperationControls() {
    const canAct = !busy && storage === "ready" && actionCenterRevision === etag && Boolean(actionCenter);
    const canRead = !busy && ["ready", "unreadable"].includes(storage);
    for (const control of all("#action-rules input, #save-action-rules, #action-list button")) control.disabled = !canAct;
    for (const button of all("#bill-ledger-list button, #deleted-subscriptions button")) button.disabled = busy || storage !== "ready";
    for (const control of all("#backup-settings-form input, #backup-settings-form select, #save-backup-settings")) {
      control.disabled = !canRead || !backupCenter;
    }
    for (const button of all("#backup-history button, #check-integrity")) button.disabled = !canRead;
    find("refresh-actions").disabled = !canRead || storage !== "ready";
  }

  async function loadActionCenter() {
    const request = ++actionLoadID;
    const startingRevision = etag;
    if (storage !== "ready") return;
    try {
      const response = await api("action-center");
      const data = await response.json();
      if (request !== actionLoadID || etag !== startingRevision) return;
      if (!data.settings || (data.items != null && !Array.isArray(data.items))) throw new Error(t("无法读取本机待办。"));
      actionCenter = { ...data, items: data.items || [] };
      actionCenterRevision = response.headers.get("ETag") || startingRevision;
      actionLoadError = "";
    } catch (error) {
      if (request !== actionLoadID || etag !== startingRevision) return;
      actionCenter = null;
      actionCenterRevision = null;
      actionLoadError = error.message;
    }
    renderActionCenter();
    updateOperationControls();
  }

  function openActionSource(task) {
    const record = subscriptionByID(task.subscriptionID);
    const due = operationDate(task.billingDate || task.date);
    if (["billUnconfirmed", "paymentIssue"].includes(task.kind) && record && due !== null) openBilling(record, due);
    else if (record) openRecord(record);
    else if (task.kind === "budgetExceeded") {
      navigate("settings");
      if (task.currencyCode && Object.hasOwn(snapshot.budgets, task.currencyCode)) openBudget(task.currencyCode);
    } else if (task.kind === "backupIssue") navigate("data-manager");
  }

  function actionTitleForRule(kind) {
    return actionKinds[kind] || t("订阅待办");
  }

  function amountFromService(value, currency) {
    const [whole, fraction = ""] = value.split(".");
    return money(BigInt(whole) * scale + BigInt(fraction.padEnd(4, "0")), currency);
  }

  function actionDisplay(task) {
    const title = task.title || actionTitleForRule(task.kind);
    const detail = task.detail || "";
    if (task.kind === "billUnconfirmed" || task.kind === "paymentIssue") {
      const quoted = /^(.*?) · 账单金额 ([A-Z]{3}) (\d+(?:\.\d{1,4})?)$/u.exec(detail);
      return [title, quoted ? t("{state} · 账单金额 {amount}", { state: t(quoted[1]), amount: amountFromService(quoted[3], quoted[2]) }) : detail];
    }
    if (task.kind === "budgetExceeded" && task.currencyCode) {
      const quoted = /^当月计划扣费预计超出 ([A-Z]{3}) (\d+(?:\.\d{1,4})?)。$/u.exec(detail);
      return [t("{currency} 预算预计超支", { currency: task.currencyCode }),
        quoted ? t("当月计划扣费预计超出 {amount}。", { amount: amountFromService(quoted[2], quoted[1]) }) : detail];
    }
    return [task.kind === "backupIssue" ? t(title) : title, task.kind === "backupIssue" ? localizeServiceMessage(detail) : t(detail)];
  }

  function rememberedAction(id, disposition) {
    const [kind, subject, date] = id.split(":");
    const record = subscriptionByID(subject);
    const currencyCode = /^[A-Z]{3}$/.test(subject) ? subject : null;
    const due = operationDate(date) !== null ? date : operationDate(subject) !== null ? subject : null;
    return { id, kind, title: actionTitleForRule(kind), detail: record?.name || currencyCode || "",
      subscriptionID: record?.id, currencyCode, date: due, billingDate: due };
  }

  function submitActionSettings(settings, message) {
    if (!actionCenter || !etag || actionCenterRevision !== etag) return;
    operation(async () => {
      await api("action-center", { method: "PUT", headers: { "Content-Type": "application/json", "If-Match": etag },
        body: JSON.stringify(settings) });
      rulesDirty = false;
      // The Action Center write has its own settings response; get the new ledger and ETag together.
      await acceptLedger(await api("ledger"));
      notify(message);
    }, error => notify(error, true));
  }

  function changeDisposition(task, status, days = 0) {
    const settings = actionCenter.settings;
    const dispositions = { ...settings.dispositions };
    if (status) dispositions[task.id] = { status, date: dateString(today), ...(days ? { until: dateString(Math.min(lastSupportedDay, today + days)) } : {}) };
    else delete dispositions[task.id];
    const messages = { handled: t("已标为处理完成。"), ignored: t("已忽略本次待办。"), snoozed: t("待办将在所选日期重新显示。") };
    submitActionSettings({ ...settings, dispositions }, messages[status] || t("已恢复待办。"));
  }

  function toggleActionKind(kind, enabled) {
    const settings = actionCenter.settings;
    const disabledKinds = new Set(settings.disabledKinds || []);
    if (enabled) disabledKinds.delete(kind);
    else disabledKinds.add(kind);
    submitActionSettings({ ...settings, disabledKinds: [...disabledKinds] }, enabled ? t("已启用此类待办。") : t("已关闭同类待办。可在本地规则中重新启用。"));
  }

  function actionTaskRow(task, disposition = null) {
    const row = node("article", "operation-row");
    row.dataset.taskId = task.id;
    row.dataset.kind = task.kind;
    const copy = node("div", "operation-copy");
    const heading = node("div", "operation-meta");
    heading.append(node("span", task.priority === "high" ? "operation-pill priority" : "operation-pill",
      task.priority === "high" ? t("优先") : actionTitleForRule(task.kind)));
    const date = formatOperationDate(task.date);
    if (date) heading.append(node("span", "", date));
    const [title, detail] = disposition ? [task.title, task.detail] : actionDisplay(task);
    copy.append(heading, node("h3", "", title));
    if (detail) copy.append(node("p", "muted", detail));
    if (disposition) {
      const until = formatOperationDate(disposition.until);
      const completed = formatOperationDate(disposition.date);
      copy.append(node("p", "muted", disposition.status === "snoozed" && until ? t("稍后处理至 {until}", { until: until }) : completed));
    }
    const controls = node("div", "operation-actions");
    const source = subscriptionByID(task.subscriptionID) || ["budgetExceeded", "backupIssue"].includes(task.kind);
    if (source) {
      const sourceLabel = ["billUnconfirmed", "paymentIssue"].includes(task.kind) ? t("跟进账单")
        : task.kind === "backupIssue" ? t("检查备份") : task.kind === "budgetExceeded" ? t("查看预算") : t("查看订阅");
      controls.append(operationButton(sourceLabel, () => openActionSource(task)));
    }
    if (disposition) controls.append(operationButton(t("恢复为待办"), () => changeDisposition(task, null), "text-button"));
    else {
      const menu = node("details", "operation-menu");
      const options = node("div", "operation-menu-items");
      menu.append(node("summary", "secondary", t("处理方式")), options);
      options.append(operationButton(t("标为已处理"), () => changeDisposition(task, "handled"), "text-button"),
        operationButton(t("稍后 1 天"), () => changeDisposition(task, "snoozed", 1), "text-button"),
        operationButton(t("稍后 3 天"), () => changeDisposition(task, "snoozed", 3), "text-button"),
        operationButton(t("稍后 7 天"), () => changeDisposition(task, "snoozed", 7), "text-button"),
        operationButton(t("忽略本次"), () => changeDisposition(task, "ignored"), "text-button"),
        operationButton(t("关闭同类提醒"), () => toggleActionKind(task.kind, false), "text-button"));
      controls.append(menu);
    }
    row.append(copy, controls);
    return row;
  }

  function renderActionRules(settings) {
    const container = find("action-rule-list");
    if (rulesDirty) return;
    container.replaceChildren();
    if (!settings) return;
    for (const [kind, title] of Object.entries(actionKinds)) {
      const toggle = node("label", "check-field");
      const checkbox = node("input");
      checkbox.name = "enabledKinds";
      checkbox.value = kind;
      checkbox.type = "checkbox";
      checkbox.checked = !(settings.disabledKinds || []).includes(kind);
      toggle.append(checkbox, node("span", "", title));
      const row = node("div", "operation-row");
      row.append(toggle);
      container.append(row);
    }
    const days = node("div", "operation-rules-days");
    for (const [key, label, minimum, maximum, defaultValue] of [
      ["trialLeadDays", t("试用提前提醒天数"), 0, 30, 7],
      ["billLookbackDays", t("账单回查天数"), 1, 365, 30],
    ]) {
      const field = node("label", "", label);
      const input = node("input");
      input.type = "number";
      input.name = key;
      input.min = String(minimum);
      input.max = String(maximum);
      input.required = true;
      input.value = settings[key] ?? defaultValue;
      field.append(input);
      days.append(field);
    }
    container.append(days);
  }

  function renderActionCenter() {
    const overview = find("action-overview-content");
    const metrics = find("action-metrics");
    const list = find("action-list");
    if (!actionCenter) {
      const message = actionLoadError || (storage === "ready" || storage === "loading" ? t("正在检查本机待办…") : t("打开账本后可查看待办。"));
      overview.replaceChildren(node("span", "muted", message));
      if (find("actions").hidden) return;
      metrics.replaceChildren();
      list.replaceChildren(node("p", "operation-empty", message));
      renderActionRules(null);
      return;
    }
    const counts = [[t("待处理"), actionCenter.pending], [t("即将发生"), actionCenter.upcoming], [t("本月已处理"), actionCenter.handledThisMonth]];
    const headline = node("strong", "", t("{value1} 项待处理", { value1: actionCenter.pending ?? 0 }));
    overview.replaceChildren(headline, node("span", "muted", t("{value1} 项即将发生", { value1: actionCenter.upcoming ?? 0 })));
    find("billing-attention-section").hidden = true;
    if (find("actions").hidden) return;
    metrics.replaceChildren(...counts.map(([label, count]) => operationMetric(label, String(count ?? 0))));
    const filter = find("action-filter").value;
    const result = [];
    if (filter === "open") {
      const urgent = actionCenter.items.filter(task => task.priority === "high");
      const other = actionCenter.items.filter(task => task.priority !== "high");
      for (const [label, tasks] of [[t("需要优先处理"), urgent], [t("其他待办"), other]]) {
        if (tasks.length) result.push(node("p", "operation-group-title", label), ...tasks.map(task => actionTaskRow(task)));
      }
    } else {
      const current = dateString(today), month = current.slice(0, 7);
      const status = filter === "done" ? "handled" : filter;
      const remembered = Object.entries(actionCenter.settings.dispositions || {}).filter(([, item]) => item?.status === status
        && (status !== "handled" || (item.date?.startsWith(month) && item.date <= current)) && (status !== "snoozed" || item.until > current));
      for (const [id, disposition] of remembered.sort(([, a], [, b]) => (b.date || "").localeCompare(a.date || ""))) {
        result.push(actionTaskRow(rememberedAction(id), disposition));
      }
    }
    list.replaceChildren(...(result.length ? result : [node("p", "operation-empty", filter === "open" ? t("没有需要处理的事项。") : t("没有符合条件的事项。"))]));
    renderActionRules(actionCenter.settings);
  }

  async function loadBillLedger() {
    const request = ++billLoadID;
    const startingRevision = etag;
    if (storage !== "ready") return;
    try {
      const query = billRange ? `?${new URLSearchParams(billRange)}` : "";
      const data = await (await api(`bills${query}`)).json();
      if (request !== billLoadID || etag !== startingRevision || storage !== "ready") return;
      if (data.bills != null && !Array.isArray(data.bills)) throw new Error(t("无法读取本机账单台账。"));
      billLedger = { ...data, bills: data.bills || [] };
      billLedgerIndex = new Map(billLedger.bills.filter(item => operationDate(item.date) !== null)
        .map(item => [billKey(item.subscriptionID, operationDate(item.date)), item]));
      billLoadError = "";
    } catch (error) {
      if (request !== billLoadID || etag !== startingRevision || storage !== "ready") return;
      billLoadError = error.message;
    }
    renderBillLedger();
    updateOperationControls();
  }

  function billLedgerRow(item) {
    const row = node("article", "operation-row");
    row.dataset.billId = item.id;
    const state = item.state || "unconfirmed";
    const copy = node("div", "operation-copy");
    const heading = node("div", "operation-meta");
    const status = apparentBills[state] || t("待确认");
    heading.append(node("span", exceptionBills.has(state) ? "operation-pill priority" : "operation-pill", status),
      node("span", "", formatOperationDate(item.date)));
    copy.append(heading, node("h3", "", item.subscriptionName || t("历史订阅")));
    const controls = node("div", "operation-actions");
    controls.append(node("strong", "metric-amount", money(units(item.amount), item.currencyCode)));
    const record = subscriptionByID(item.subscriptionID);
    if (record) controls.append(operationButton(t("跟进账单"), () => openBilling(record, operationDate(item.date)), "text-button"));
    row.append(copy, controls);
    return row;
  }

  function renderBillLedger() {
    const list = find("bill-ledger-list");
    if (!billLedger || billLoadError) {
      find("bill-ledger-window").textContent = "";
      const message = billLoadError || (storage === "ready" || storage === "loading" ? t("正在生成本机账单…") : t("打开账本后可查看台账。"));
      list.replaceChildren(node("p", "operation-empty", message));
      return;
    }
    const filter = find("bill-ledger-filter").value;
    const settled = new Set(["paid", "skipped", "voided", "partiallyRefunded", "refunded", "refundRecorded"]);
    const attention = new Set(["unconfirmed", "pending", "partiallyPaid", ...exceptionBills]);
    let bills = billLedger.bills.filter(item => item.subscriptionID && operationDate(item.date) !== null
      && Number.isFinite(item.amount) && /^[A-Z]{3}$/.test(item.currencyCode));
    if (filter === "attention") bills = bills.filter(item => attention.has(item.state) && (item.state !== "pending" || operationDate(item.date) <= today));
    if (filter === "upcoming") bills = bills.filter(item => item.scheduled && !item.excluded && operationDate(item.date) > today && !settled.has(item.state));
    if (filter === "settled") bills = bills.filter(item => settled.has(item.state) || item.excluded);
    const period = billRange ? [formatOperationDate(billRange.from), formatOperationDate(billRange.through)].filter(Boolean).join(" – ")
      : t("近 30 天与未来 30 天，含历史跟进");
    find("bill-ledger-window").textContent = [period, t("{length} 笔账单", { length: bills.length })].filter(Boolean).join(" · ");
    list.replaceChildren(...(bills.length ? bills.map(billLedgerRow) : [node("p", "operation-empty", t("没有符合条件的账单。"))]));
  }

  function formatBackupTime(value) {
    if (typeof value !== "string") return "";
    const time = new Date(value);
    return Number.isFinite(time.getTime()) ? uiDate(time, { dateStyle: "medium", timeStyle: "short" }) : "";
  }

  function formatFileSize(bytes) {
    if (!Number.isFinite(bytes) || bytes < 0) return "—";
    if (bytes < 1024) return `${uiNumber(bytes)} B`;
    const precision = { minimumFractionDigits: 1, maximumFractionDigits: 1 };
    if (bytes < 1024 * 1024) return `${uiNumber(bytes / 1024, precision)} KB`;
    return `${uiNumber(bytes / (1024 * 1024), precision)} MB`;
  }

  function acceptBackupCenter(data) {
    if (!data.settings || (data.entries != null && !Array.isArray(data.entries))) throw new Error(t("无法读取本机备份版本。"));
    backupCenter = { ...data, entries: data.entries || [] };
    backupLoadError = "";
    dataIntegrity = data.integrity || null;
    renderBackupCenter();
    updateOperationControls();
  }

  async function loadBackupCenter() {
    const request = ++backupLoadID;
    if (!["ready", "unreadable"].includes(storage)) return;
    try {
      const data = await (await api("backup-center")).json();
      if (request === backupLoadID) acceptBackupCenter(data);
    } catch (error) {
      if (request !== backupLoadID) return;
      backupLoadError = error.message;
      renderBackupCenter();
      updateOperationControls();
    }
  }

  function writeBackupCenter(path, data, message) {
    operation(async () => {
      const options = data ? { method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify(data) } : { method: "POST" };
      const updated = await (await api(`backup-center/${path}`, options)).json();
      ++backupLoadID;
      if (path === "settings") backupSettingsDirty = false;
      acceptBackupCenter(updated);
      void loadActionCenter();
      notify(message);
    }, error => notify(error, true));
  }

  function backupHistoryRow(entry) {
    const row = node("article", "operation-row");
    row.dataset.backupId = entry.id;
    const label = backupKinds[entry.kind] || t("本机备份");
    const time = formatBackupTime(entry.createdAt);
    const copy = node("div", "operation-copy");
    copy.append(node("h3", "", label), node("p", "muted", [time, formatFileSize(entry.bytes)].filter(Boolean).join(" · ")));
    const endpoint = `backup-center/entries/${encodeURIComponent(entry.id)}`;
    const controls = node("div", "operation-actions");
    const exportButton = operationButton(t("下载"), () => operation(
      () => download(endpoint, `SubLedger-${entry.id}.json`), error => notify(error, true),
    ));
    controls.append(exportButton, operationButton(t("预览并恢复"), () => operation(async () => {
      const revision = storage === "unreadable" ? "*" : etag;
      const raw = await (await api(endpoint)).arrayBuffer();
      await previewRestore(raw, `${label} · ${time}`, revision);
    }, error => notify(error, true))));
    row.append(copy, controls);
    return row;
  }

  function renderRecentDeletes() {
    const list = find("deleted-subscriptions");
    const items = snapshot.recentlyDeleted.filter(item => item?.subscription?.id && operationDate(item.deletedOn) !== null
      && operationDate(item.deletedOn) > today - 30);
    if (!items.length) {
      list.replaceChildren(node("p", "operation-empty", t("没有最近删除的订阅。")));
      return;
    }
    const rows = [...items].sort((a, b) => String(b.deletedOn).localeCompare(String(a.deletedOn))).map(item => {
      const record = item.subscription;
      const row = node("article", "operation-row");
      row.dataset.deletedId = record.id;
      const copy = node("div", "operation-copy");
      copy.append(node("h3", "", record.name), node("p", "muted", t("删除于 {date}", { date: formatOperationDate(item.deletedOn) })));
      const controls = node("div", "operation-actions");
      controls.append(operationButton(t("恢复订阅"), () => changeDeletedRecord(record, false)),
        operationButton(t("永久清除"), () => changeDeletedRecord(record, true), "danger"));
      row.append(copy, controls);
      return row;
    });
    list.replaceChildren(...rows);
  }

  function changeDeletedRecord(record, purge) {
    if (!etag || storage !== "ready") return;
    if (purge && !window.confirm(t("永久清除「{name}」？已记录的付款和退款仍会保留。", { name: record.name }))) return;
    operation(async () => {
      await acceptLedger(await api(purge ? "deleted/purge" : "deleted/restore", {
        method: "POST", headers: { "Content-Type": "application/json", "If-Match": etag }, body: JSON.stringify({ id: record.id }),
      }));
      notify(purge ? t("已永久清除订阅。") : t("订阅已恢复。"));
    }, error => notify(error, true));
  }

  function renderBackupCenter() {
    const list = find("backup-history");
    const status = find("backup-status");
    const integrity = find("integrity-result");
    if (!backupCenter || backupLoadError) {
      const message = backupLoadError || (storage === "loading" || storage === "ready" || storage === "unreadable"
        ? t("正在读取本机备份…") : t("连接本机服务后可查看备份。"));
      status.textContent = message;
      list.replaceChildren(node("p", "operation-empty", message));
    } else {
      const settings = backupCenter.settings;
      const last = formatBackupTime(backupCenter.lastAutomaticAt);
      status.textContent = [settings.enabled ? t("已启用每日检查") : t("自动备份已关闭"), last ? t("最近自动备份 {last}", { last: last }) : t("还没有自动备份"), localizeServiceMessage(backupCenter.message)]
        .filter(Boolean).join(" · ");
      status.classList.toggle("warning-text", Boolean(backupCenter.message));
      if (!backupSettingsDirty) {
        find("backup-auto-enabled").checked = Boolean(settings.enabled);
        find("backup-retention").value = String(settings.retention);
      }
      list.replaceChildren(...(backupCenter.entries.length ? backupCenter.entries.map(backupHistoryRow) :
        [node("p", "operation-empty", t("还没有本机备份版本。"))]));
    }

    const checked = formatBackupTime(dataIntegrity?.checkedAt);
    const ready = storage === "ready" && dataIntegrity?.state !== "unreadable";
    const size = dataIntegrity?.bytes ?? backupCenter?.ledgerBytes;
    const metrics = [
      [t("订阅记录"), ready ? String(dataIntegrity?.subscriptions ?? snapshot.subscriptions.length) : "—"],
      [t("付款和退款"), ready ? String(dataIntegrity?.payments ?? snapshot.payments.length) : "—"],
      [t("数据占用"), formatFileSize(size)],
    ];
    find("data-metrics").replaceChildren(...metrics.map(([title, amount]) => operationMetric(title, amount)));
    if (dataIntegrity?.state === "ready") {
      const details = [t("账本可读取"), checked && t("检查于 {checked}", { checked: checked })];
      if (dataIntegrity.detachedPayments) details.push(t("{detachedPayments} 笔付款属于已移除的订阅，历史仍保留", { detachedPayments: dataIntegrity.detachedPayments }));
      if (dataIntegrity.missingReviewSubscriptions) details.push(t("{missingReviewSubscriptions} 笔账单跟进对应历史订阅", { missingReviewSubscriptions: dataIntegrity.missingReviewSubscriptions }));
      if (dataIntegrity.missingLinkedPayments) details.push(t("{missingLinkedPayments} 条时间轴引用已不在当前付款列表中", { missingLinkedPayments: dataIntegrity.missingLinkedPayments }));
      integrity.textContent = details.filter(Boolean).join(" · ");
    } else if (dataIntegrity?.state === "unreadable" || storage === "unreadable") {
      integrity.textContent = [t("账本无法读取"), checked && t("检查于 {checked}", { checked: checked }), t("可从备份恢复")].filter(Boolean).join(" · ");
    } else integrity.textContent = t("检查本机账本及历史记录的关联。");
    integrity.classList.toggle("warning-text", dataIntegrity?.state === "unreadable" || storage === "unreadable");
    renderRecentDeletes();
  }

  function deckGroup() {
    return snapshot.subscriptions.filter(record => Boolean(record.archived) === showArchived);
  }

  function visibleDeckRecords() {
    const terms = searchTerms(deckSearch.value);
    const records = deckGroup().filter(record => matchesSearch(record, terms));
    if (deckSort.value === "name") return records.sort((a, b) => uiCompare(a.name, b.name));
    if (deckSort.value === "renewal") {
      const dates = new Map(records.map(record => [record.id, nextPendingCharge(record) ?? Infinity]));
      return records.sort((a, b) => dates.get(a.id) - dates.get(b.id) || uiCompare(a.name, b.name));
    }
    return records;
  }

  function changeArchiveMode(archived) {
    finishDeckEffect();
    if (deckGesture) releaseDeckGesture(deckGesture, true);
    showArchived = archived;
    selectedDeckCard = null;
    deckOrigin = null;
    finishDeckTransition();
    find("deck-archive-toggle").setAttribute("aria-pressed", String(showArchived));
    renderDeck();
  }

  function toggleDeckSearch(open, { reveal = false } = {}) {
    if (open && deckSearchRow.hidden) deckSearchOrigin = { x: window.scrollX, y: window.scrollY, deck: deckCards.scrollTop };
    deckSearchRow.hidden = !open;
    deckQuery.toggleAttribute("data-open", open);
    deckSearchToggle.setAttribute("aria-expanded", String(open));
    if (open) {
      if (reveal) deckQuery.scrollIntoView({ block: "nearest" });
      deckSearch.focus({ preventScroll: true });
      return;
    }
    if (deckSearch.value) {
      deckSearch.value = "";
      deckSearch.dispatchEvent(new Event("input"));
    }
    deckSearchToggle.focus({ preventScroll: true });
    if (deckSearchOrigin) {
      window.scrollTo(deckSearchOrigin.x, deckSearchOrigin.y);
      deckCards.scrollTop = deckSearchOrigin.deck;
      deckSearchOrigin = null;
    }
  }

  function canReorderDeck() {
    return storage === "ready" && !busy && !selectedDeckCard && deckSort.value === "custom" && !searchTerms(deckSearch.value).length;
  }

  function updateDeckControls() {
    const unavailable = busy || storage !== "ready";
    const canMove = canReorderDeck() && deckCards.querySelectorAll("[data-card-id]").length > 1;
    for (const button of deckDetail.querySelectorAll("button, select")) {
      button.disabled = unavailable || button.dataset.orderBlocked === "true";
    }
    for (const { card, face, handle } of deckEntries.values()) {
      if (!card.isConnected) continue;
      face.disabled = unavailable;
      handle.hidden = !canMove;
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

  const artworkEntries = new WeakMap();
  const artworkVisibility = typeof IntersectionObserver === "function" ? new IntersectionObserver(changes => {
    for (const change of changes) {
      const entry = artworkEntries.get(change.target);
      if (!entry) continue;
      entry.visible = change.isIntersecting;
      updateCardArtwork(entry);
    }
  }) : null;

  function subduedCardMotion() {
    return reduceMotion.matches || (cardPreferences.cardReduceOnLowPower && lowBattery);
  }

  function effectiveArtwork(record, scope) {
    const selected = record.appearance;
    if (scope === "default" || selected?.preset || selected?.imageData || record.cardTheme || !cardPreferences.cardDefaultPreset) return selected;
    return { ...selected, preset: cardPreferences.cardDefaultPreset };
  }

  function updateCardArtwork(entry) {
    if (!entry.record) return;
    const { card } = entry;
    const shown = entry.visible !== false && !document.hidden && card.isConnected;
    const selected = card.classList.contains("is-selected") || card.classList.contains("is-front");
    const active = shown && selected && !card.classList.contains("is-removal-source") && !card.classList.contains("is-art-entrance");
    const motion = !subduedCardMotion();
    card.classList.toggle("with-art-gloss", active && motion && cardPreferences.cardGloss);
    card.classList.toggle("with-art-tilt", active && motion && cardPreferences.cardTilt && !entry.previewScope);
    const art = effectiveArtwork(entry.record, entry.previewScope);
    if (art && Object.keys(art).length) {
      window.CardAppearance?.apply(card, art, { active, motion, dynamic: cardPreferences.cardDynamicBackgrounds,
        parallax: cardPreferences.cardParallax });
      entry.hasArtwork = true;
    } else if (entry.hasArtwork) {
      window.CardAppearance?.dispose(card);
      entry.hasArtwork = false;
    }
  }

  function refreshArtwork() {
    for (const entry of deckEntries.values()) updateCardArtwork(entry);
    if (appearancePreviewEntry) updateCardArtwork(appearancePreviewEntry);
  }

  function pointArtwork(entry, event) {
    const { card } = entry;
    if (event.pointerType !== "mouse" || subduedCardMotion()) return;
    const bounds = card.getBoundingClientRect();
    if (!bounds.width || !bounds.height) return;
    const x = Math.max(0, Math.min(1, (event.clientX - bounds.left) / bounds.width));
    const y = Math.max(0, Math.min(1, (event.clientY - bounds.top) / bounds.height));
    card.style.setProperty("--art-pointer-x", `${x * 100}%`);
    card.style.setProperty("--art-pointer-y", `${y * 100}%`);
    card.style.setProperty("--art-tilt-x", `${(y - .5) * -5}deg`);
    card.style.setProperty("--art-tilt-y", `${(x - .5) * 5}deg`);
  }

  const deckTones = { entertainment: "copper", productivity: "teal", storage: "graphite", education: "indigo", health: "sage", utilities: "amber", other: "plum" };

  function buildDeckCard(record, previewScope = null) {
    const card = node("div", "deck-card");
    if (!previewScope) card.dataset.cardId = record.id;
    const face = node("button", "deck-card-face");
    face.type = "button";
    face.setAttribute("aria-controls", "deck-inspector");
    face.setAttribute("aria-keyshortcuts", "Shift+F10");
    const logo = node("span", "deck-card-logo");
    logo.setAttribute("aria-hidden", "true");
    const identity = node("span", "deck-card-identity");
    const name = node("span", "deck-card-name");
    const context = node("span", "deck-card-context");
    identity.append(name, context);
    const billing = node("span", "deck-card-billing");
    const price = node("span", "deck-card-price");
    const cycle = node("span", "deck-card-cycle");
    billing.append(price, cycle);
    const subtitle = node("span", "deck-card-subtitle");
    const caption = node("span", "deck-card-caption");
    const date = node("span", "deck-card-date");
    const badge = node("span", "deck-card-badge");
    subtitle.append(caption, date);
    const header = node("span", "deck-card-top");
    header.append(logo, identity, billing);
    face.append(header, subtitle, badge);
    const handle = node("button", "deck-drag-handle", "⠿");
    handle.type = "button";
    handle.setAttribute("aria-keyshortcuts", "ArrowUp ArrowDown");
    card.append(face, handle);
    const entry = { card, face, handle, logo, name, context, price, cycle, caption, date, badge, previewScope };
    artworkEntries.set(card, entry);
    artworkVisibility?.observe(card);
    card.addEventListener("pointermove", event => pointArtwork(entry, event), { passive: true });
    if (previewScope) {
      handle.hidden = true;
      face.tabIndex = -1;
      face.setAttribute("aria-hidden", "true");
    } else deckEntries.set(record.id, entry);
    return entry;
  }

  function populateDeckCard(entry, record, selected) {
    const { card, face, handle, logo, name, context, price, cycle, caption, date, badge } = entry;
    card.classList.toggle("is-selected", selected);
    face.setAttribute("aria-expanded", String(selected));
    if (entry.record === record && entry.day === today && entry.reviews === reviewIndex && entry.locale === ui?.locale) return;
    entry.locale = ui?.locale;
    entry.record = record;
    entry.day = today;
    entry.reviews = reviewIndex;
    card.dataset.tone = deckTones[record.cardTheme || record.category] || "graphite";
    handle.setAttribute("aria-label", t("调整 {name} 的卡片顺序", { name: record.name }));
    const next = nextPendingCharge(record);
    const lifecycle = resolveLifecycle(record, today, relevantBill(record), next);
    const trial = lifecycle.phase === "免费试用";
    const actual = trial ? recordedTrialCost(record) : null;
    const amount = money(actual ?? units(record.amount), record.currencyCode);
    card.dataset.lifecycleTone = lifecycle.tone;
    const focus = lifecycle.focus;
    const when = focus === null ? "" : focus === today ? t("今天") : calendarDateLabel(focus, { month: "short", day: "numeric" });
    const focusLabel = t(lifecycle.focusLabel);
    const primary = t(lifecycle.primary);
    const shortDate = when && focusLabel ? `${focusLabel} ${when}` : "";
    const shortStatus = [primary, shortDate].filter((part, index) => part && (index === 0 || part !== primary)).join(" · ");
    logo.textContent = deckInitials(record.name);
    name.textContent = record.name;
    context.textContent = shortStatus || categories[record.category];
    price.textContent = amount;
    cycle.textContent = trial ? `${actual === null ? t("试用后") : t("试用实付")} · ${cycles[record.cycle]}` : cycles[record.cycle];
    caption.textContent = focus === null ? (record.planName || categories[record.category]) : focusLabel;
    date.textContent = focus === null ? t(lifecycle.phase) : calendarDateLabel(focus);
    badge.textContent = primary;
    face.setAttribute("aria-label", [record.name, amount, cycle.textContent, shortStatus].filter(Boolean).join(" · "));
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
    paymentsBySubscription = new Map();
    for (const review of snapshot.billingReviews) {
      const id = review.subscriptionID.toLowerCase();
      reviewIndex.set(billKey(id, dayOf(review.date)), review);
      if (!reviewsBySubscription.has(id)) reviewsBySubscription.set(id, []);
      reviewsBySubscription.get(id).push(review);
    }
    for (const payment of snapshot.payments) {
      const id = payment.subscriptionID.toLowerCase();
      if (!paymentsBySubscription.has(id)) paymentsBySubscription.set(id, []);
      paymentsBySubscription.get(id).push(payment);
      if (!payment.billingDate) continue;
      const key = billKey(payment.subscriptionID, dayOf(payment.billingDate));
      if (!linkedPayments.has(key)) linkedPayments.set(key, []);
      linkedPayments.get(key).push(payment);
    }
  }

  function billAt(record, date) {
    const key = billKey(record.id, date);
    const planned = billLedgerIndex.get(key);
    const quote = planned ? { ...record, amount: planned.amount, currencyCode: planned.currencyCode } : record;
    return billingSnapshot(quote, date, today, reviewIndex.get(key), linkedPayments.get(key));
  }

  function nextPendingCharge(record) {
    let date = nextCharge(record, today, reviewIndex);
    while (date !== null && settledChargeStates.has(billAt(record, date).state)) {
      const next = nextCharge(record, date + 1, reviewIndex);
      if (next === null || next <= date) return null;
      date = next;
    }
    return date;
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
    const button = node("button", "text-button billing-review-button", t("跟进"));
    button.type = "button";
    button.disabled = busy || storage !== "ready";
    button.dataset.billingDate = dateString(date);
    button.dataset.subscriptionId = record.id;
    button.setAttribute("aria-label", t("跟进 {name} {date}账单", { name: record.name, date: calendarDateLabel(date) }));
    button.addEventListener("click", () => openBilling(record, date));
    const actions = node("div", "billing-row-actions");
    actions.append(node("span", "metric-amount", money(units(bill.amount), bill.currency)), button);
    wrapper.append(actions);
    return wrapper;
  }

  function showTimeline(record) {
    const details = node("details", "deck-timeline");
    details.id = "deck-lifecycle-timeline";
    details.append(node("summary", "", t("生命周期记录")));
    const subscriptionID = record.id.toLowerCase();
    const payments = paymentsBySubscription.get(subscriptionID) || [];
    const totals = new Map();
    for (const payment of payments) {
      if (payment.kind === "paid" && dayOf(payment.date) <= today) increment(totals, payment.currencyCode, units(payment.amount));
    }
    if (totals.size) {
      const values = [...totals].sort(([a], [b]) => a.localeCompare(b)).map(([code, amount]) => `${code} ${money(amount, code)}`);
      details.append(node("p", "muted", t("累计确认付款 {value1}", { value1: values.join(" · ") })));
    }
    const events = snapshot.lifecycleEvents.filter(event => event.subscriptionID.toLowerCase() === subscriptionID)
      .sort((left, right) => Date.parse(right.recordedAt) - Date.parse(left.recordedAt));
    if (!events.length) details.append(node("p", "muted", t("暂无已记录的变化。")));
    else {
      const list = node("ol", "lifecycle-events");
      for (const event of events) {
        const entry = node("li");
        const recorded = new Date(event.recordedAt);
        const lines = [uiDate(recorded, { dateStyle: "medium", timeStyle: "short" }), event.source === "imported" ? t("导入") : t("用户记录")];
        if (event.effectiveOn) lines.push(t("生效日 {date}", { date: calendarDateLabel(dayOf(event.effectiveOn)) }));
        entry.append(node("strong", "", eventKinds[event.kind] || t("记录变更")), node("span", "muted", lines.join(" · ")));
        if (event.before) entry.append(node("p", "muted", t("原记录 {before}", { before: event.before })));
        if (event.after) entry.append(node("p", "muted", t("变更后 {after}", { after: event.after })));
        if (event.note) entry.append(node("p", "", event.note));
        if (event.linkedPaymentID) {
          const linked = payments.find(payment => payment.id.toLowerCase() === event.linkedPaymentID.toLowerCase());
          if (linked) entry.append(operationButton(t("查看相关付款"), () => openPayment(linked), "text-button"));
        }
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

  function deckSection(title, ...content) {
    const section = node("section", "deck-detail-section");
    section.append(node("h3", "", title), ...content);
    return section;
  }

  function replaceDeckRecord(record, replacement, message) {
    operation(async () => {
      await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.map(item => item.id === record.id ? replacement : item) });
      notify(message);
    }, error => notify(error, true));
  }

  function manageDeckSubscription(record) {
    const url = usableURL(record.managementURL.trim());
    if (!url) {
      return deckAction("deck-management", t("设置管理网址"), () => {
        openRecord(record);
        recordInput("managementURL").focus();
      });
    }
    const link = node("a", "secondary", t("管理订阅 ↗"));
    link.id = "deck-management";
    link.href = url.href;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    return link;
  }

  const imageAdjustments = [
    ["zoom", t("缩放"), 1, 3, .01, 1],
    ["panX", t("横向位置"), -1, 1, .01, 0],
    ["panY", t("纵向位置"), -1, 1, .01, 0],
    ["rotation", t("旋转"), -180, 180, 1, 0, "°"],
    ["brightness", t("亮度"), -.35, .35, .01, 0],
    ["contrast", t("对比度"), .7, 1.4, .01, 1],
    ["saturation", t("饱和度"), 0, 1.6, .01, 1],
    ["blur", t("模糊"), 0, 12, .1, 0, " px"],
    ["overlayOpacity", t("遮罩强度"), 0, .8, .01, .24],
  ];
  const appearanceRanges = new Map();

  function initialiseAppearanceFields() {
    appearanceRanges.clear();
    find("appearance-sliders").replaceChildren();
    for (const [key, title, min, max, step, fallback, unit = ""] of imageAdjustments) {
      const field = node("label");
      const input = node("input");
      const heading = node("span");
      const value = node("output");
      input.id = `appearance-${key}`;
      input.type = "range";
      Object.assign(input, { min, max, step, value: fallback });
      value.htmlFor = input.id;
      heading.append(node("span", "", t(title)), value);
      field.append(heading, input);
      find("appearance-sliders").append(field);
      appearanceRanges.set(key, { input, value, fallback, unit });
      input.addEventListener("input", () => {
        if (!appearanceSession) return;
        appearanceSession.draft[key] = Number(input.value);
        value.textContent = `${input.value}${unit}`;
        updateAppearancePreview();
      });
    }
    const library = window.CardAppearance;
    if (!library) return;
    const groups = find("appearance-group");
    optionList(groups, { recommended: t("推荐"), all: t("全部主题"), ...Object.fromEntries(library.groups.map(group => [group.id, t(group.name)])) });
  }

  function appearanceTitle(appearance, legacyTheme) {
    const preset = window.CardAppearance?.presets.find(item => item.id === appearance?.preset);
    if (appearance?.imageData) return t("本地封面");
    if (preset) return t(preset.name);
    return legacyTheme ? categories[legacyTheme] : t("随默认主题");
  }

  function updateEditorArtworkLabel() {
    find("editor-appearance-summary").textContent = appearanceTitle(recordAppearance, originalCardTheme);
  }

  function editorArtworkRecord() {
    const value = key => recordInput(key).value;
    const date = key => {
      try { return value(key) ? parseDate(value(key)) : null; } catch { return null; }
    };
    let amount = editingRecord?.amount || 0;
    try { amount = readAmount(value("amount")); } catch { /* keep the last usable quote in the preview */ }
    return {
      ...editingRecord, id: editingRecord?.id || "preview-new", name: value("name").trim() || t("新订阅"), amount,
      currencyCode: /^[A-Za-z]{3}$/.test(value("currencyCode")) ? value("currencyCode").toUpperCase() : "CNY",
      category: value("category") || "other", cycle: value("cycle") || "monthly", status: value("status") || "active",
      renewalDate: date("renewalDate") || dateParts(today), trialEndDate: date("trialEndDate"), startsOn: date("startsOn"),
      appearance: recordAppearance, cardTheme: originalCardTheme,
    };
  }

  function openAppearance(record, scope = "card") {
    if (busy || !window.CardAppearance) return;
    appearanceSession = { record, scope, draft: { ...record.appearance }, legacyTheme: record.cardTheme };
    const group = find("appearance-group");
    group.value = "recommended";
    find("appearance-custom").hidden = scope === "default";
    find("appearance-title").textContent = scope === "default" ? t("默认卡片主题") : t("卡片外观");
    find("appearance-photo").value = "";
    formError("appearance-error", "");
    appearancePreviewEntry = buildDeckCard(record, scope);
    appearancePreviewEntry.card.classList.add("is-front");
    find("appearance-preview").replaceChildren(appearancePreviewEntry.card);
    populateDeckCard(appearancePreviewEntry, record, false);
    appearanceDialog.showModal();
    syncAppearanceEditor(true);
  }

  function renderAppearanceChoices() {
    const { draft } = appearanceSession;
    const library = window.CardAppearance;
    const group = find("appearance-group").value;
    const featured = ["graphite", "ivory", "alpine", "sunset", "geometry", "titanium", "marble", "ocean", "flow-motion", "stars-motion"];
    const entries = group === "all" ? library.presets
      : group === "recommended" ? featured.map(id => library.presets.find(item => item.id === id)).filter(Boolean)
        : library.presets.filter(item => item.group === group);
    const choices = [{ id: "", name: appearanceSession.scope === "default" ? t("随分类配色") : t("随默认主题") }, ...entries];
    const grid = find("appearance-grid");
    grid.replaceChildren(...choices.map(preset => {
      const tile = node("button", "appearance-choice");
      tile.type = "button";
      tile.dataset.appearancePreset = preset.id;
      tile.setAttribute("aria-pressed", String(!draft.imageData && (draft.preset || "") === preset.id && (preset.id !== "" || !appearanceSession.legacyTheme)));
      const artwork = preset.id && library.thumbnail(preset.id);
      const display = artwork ? node("img") : node("span", "appearance-swatch");
      if (artwork) {
        display.src = artwork;
        display.alt = "";
        display.loading = "lazy";
      }
      tile.append(display, node("span", "appearance-choice-title", t(preset.name)));
      tile.addEventListener("click", () => {
        const textTone = appearanceSession.draft.textTone;
        appearanceSession.draft = { ...(preset.id ? { preset: preset.id } : {}), ...(textTone ? { textTone } : {}) };
        appearanceSession.legacyTheme = null;
        syncAppearanceEditor();
        if (cardPreferences.cardHaptics && !find("card-haptics-pref").hidden && !subduedCardMotion()) navigator.vibrate?.(7);
        for (const button of grid.querySelectorAll("button")) {
          button.setAttribute("aria-pressed", String(button === tile));
        }
      });
      return tile;
    }));
  }

  function updateAppearancePreview() {
    if (!appearanceSession || !appearancePreviewEntry) return;
    const { draft, legacyTheme, record } = appearanceSession;
    const entry = appearancePreviewEntry;
    entry.record = { ...record, appearance: draft, cardTheme: legacyTheme };
    entry.card.dataset.tone = deckTones[legacyTheme || record.category] || "graphite";
    updateCardArtwork(entry);
  }

  function syncAppearanceEditor(rebuildChoices = false) {
    if (!appearanceSession) return;
    const { draft } = appearanceSession;
    const image = Boolean(draft.imageData);
    find("appearance-image-controls").hidden = !image;
    find("appearance-remove-image").hidden = !image;
    find("appearance-mask-control").hidden = !image;
    find("appearance-text-tone").value = draft.textTone || "auto";
    find("appearance-overlay").value = draft.overlay || "dark";
    for (const [key, { input, value, fallback, unit }] of appearanceRanges) {
      input.value = draft[key] ?? fallback;
      value.textContent = `${input.value}${unit}`;
    }
    if (rebuildChoices) renderAppearanceChoices();
    else {
      for (const tile of find("appearance-grid").querySelectorAll(".appearance-choice")) {
        const id = tile.dataset.appearancePreset;
        tile.setAttribute("aria-pressed", String(!image && (draft.preset || "") === id && (id !== "" || !appearanceSession.legacyTheme)));
      }
    }
    updateAppearancePreview();
  }

  function revertCustomImage(remove = false) {
    if (!appearanceSession) return;
    for (const [field] of imageAdjustments) delete appearanceSession.draft[field];
    delete appearanceSession.draft.overlay;
    if (remove) delete appearanceSession.draft.imageData;
    syncAppearanceEditor();
  }

  function onAppearanceImage(event) {
    const file = event.target.files[0];
    const session = appearanceSession;
    event.target.value = "";
    if (!file || !session) return;
    if (file.size > 24 * 1024 * 1024) {
      formError("appearance-error", t("请选择 24 MB 以内的图片。"));
      return;
    }
    (async () => {
      appearanceImporting = true;
      updateControls();
      formError("appearance-error", "");
      try {
        const head = new Uint8Array(await file.slice(0, 24).arrayBuffer());
        const jpeg = head[0] === 255 && head[1] === 216 && head[2] === 255;
        const png = [137, 80, 78, 71, 13, 10, 26, 10].every((byte, index) => head[index] === byte);
        const heic = String.fromCharCode(...head.slice(4, 8)) === "ftyp" && /^(heic|heix|hevc|hevx|heim|heis|hevm|hevs|mif1|msf1)$/.test(String.fromCharCode(...head.slice(8, 12)));
        if (!jpeg && !png && !heic) throw new Error(t("请选择 JPEG、PNG 或受支持的 HEIC 图片。"));
        const imageData = await window.CardAppearance.importImage(file);
        if (appearanceSession !== session) return;
        revertCustomImage();
        session.draft.imageData = imageData;
        syncAppearanceEditor();
      } catch (error) {
        if (appearanceSession === session) {
          const heic = /\.(heic|heif)$/i.test(file.name);
          formError("appearance-error", heic ? t("当前浏览器无法打开此 HEIC 图片。可在照片应用中另存为 JPEG 或 PNG。") : error.message || t("无法读取此 JPEG 或 PNG 图片。"));
        }
      } finally {
        if (appearanceSession === session) {
          appearanceImporting = false;
          updateControls();
        }
      }
    })();
  }

  function saveAppearance(event) {
    event.preventDefault();
    const session = appearanceSession;
    if (!session || busy || appearanceImporting) return;
    const appearance = Object.keys(session.draft).length ? { ...session.draft } : null;
    if (session.scope === "editor") {
      recordAppearance = appearance;
      originalCardTheme = session.legacyTheme;
      updateEditorArtworkLabel();
      appearanceDialog.close();
      return;
    }
    operation(async () => {
      if (session.scope === "default") await writeDisplayPreference("cardDefaultPreset", appearance?.preset || "");
      else {
        const record = subscriptionByID(session.record.id);
        if (!record) throw new Error(t("找不到此订阅，请重新打开卡片。"));
        const updated = { ...record };
        if (appearance) updated.appearance = appearance;
        else delete updated.appearance;
        if (session.legacyTheme) updated.cardTheme = session.legacyTheme;
        else delete updated.cardTheme;
        await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.map(item => item.id === updated.id ? updated : item) });
      }
      appearanceDialog.close();
      notify(session.scope === "default" ? t("默认卡片主题已保存。") : t("卡片外观已保存。"));
    }, error => formError("appearance-error", error));
  }

  function recordedTrialCost(record) {
    const start = dayOf(record.lifecycle?.trialStartsOn || record.startsOn);
    if (start === null) return null;
    const through = Math.min(today, dayOf(record.trialEndDate) ?? today);
    const id = record.id.toLowerCase();
    return (paymentsBySubscription.get(id) || []).filter(payment => payment.kind === "paid" && payment.currencyCode === record.currencyCode
      && dayOf(payment.date) >= start && dayOf(payment.date) <= through)
      .reduce((total, payment) => total + units(payment.amount), 0n);
  }

  function renderDeckDetail(record) {
    if (!record) {
      deckDetail.replaceChildren();
      return;
    }
    const date = nextPendingCharge(record);
    const bill = relevantBill(record);
    const lifecycle = resolveLifecycle(record, today, bill, date);
    const life = record.lifecycle || {};
    const payments = paymentsBySubscription.get(record.id.toLowerCase()) || [];
    const actions = node("div", "deck-detail-actions");
    const menu = node("details", "deck-action-menu");
    menu.id = "deck-action-menu";
    const menuItems = node("div", "deck-menu-items");
    actions.append(deckAction("deck-edit", t("编辑订阅"), () => openRecord(record), "primary"), manageDeckSubscription(record), menu);
    menu.append(node("summary", "secondary", t("更多")), menuItems);
    menuItems.append(
      deckAction("deck-copy", t("复制订阅"), () => {
        openRecord(record);
        find("copy-subscription").click();
      }),
      deckAction("deck-tracking", life.trackingPaused ? t("恢复追踪") : t("暂停追踪"), () => {
        const replacement = { ...record, lifecycle: { ...life, trackingPaused: !life.trackingPaused } };
        replaceDeckRecord(record, replacement, t("追踪设置已保存。"));
      }),
      deckAction("deck-archive", record.archived ? t("恢复卡片") : t("归档卡片"), () => archiveDeckCard(record)),
      deckAction("deck-delete", t("删除订阅"), () => deleteDeckCard(record), "danger"),
      deckAction("deck-appearance", t("编辑外观"), () => { menu.open = false; openAppearance(record); }),
    );

    const fields = node("dl", "deck-detail-layout");
    fields.append(
      deckField(t("当前阶段"), t(lifecycle.phase)),
      deckField(t("下次预计扣费"), date === null ? t("无安排") : calendarDateLabel(date)),
      deckField(t("自动续费"), renewalModes[renewalMode(record)]),
      deckField(t("权益记录"), `${entitlements[lifecycle.entitlement]} · ${verifications[lifecycle.verification]}`),
      deckField(t("提醒"), life.trackingPaused ? t("暂停追踪") : record.reminderDays == null ? t("已关闭") : record.reminderDays === 0 ? t("扣费当天") : t("提前 {reminderDays} 天", { reminderDays: record.reminderDays })),
      deckField(t("套餐"), record.planName || cycles[record.cycle]),
    );
    if (lifecycle.phase === "免费试用") {
      const actual = recordedTrialCost(record);
      fields.append(deckField(t("试用期间已记实付"), actual === null ? t("未记录试用起始日") : money(actual, record.currencyCode)),
        deckField(t("试用后预计费用"), `${money(units(record.amount), record.currencyCode)} · ${cycles[record.cycle]}`));
    }
    if (record.trialEndDate) fields.append(deckField(t("试用到期"), calendarDateLabel(serialDay(record.trialEndDate))));
    if (record.paymentMethod) fields.append(deckField(t("支付方式"), record.paymentMethod));
    if (record.startsOn) fields.append(deckField(t("订阅开始日"), calendarDateLabel(serialDay(record.startsOn))));
    for (const [key, label] of Object.entries(lifeDates)) {
      if (life[key]) fields.append(deckField(label, calendarDateLabel(dayOf(life[key]))));
    }
    const rightsEnd = dayOf(life.endsOn);
    if (rightsEnd !== null && rightsEnd >= today && !repeats(record) && record.cycle !== "once") {
      fields.append(deckField(t("剩余有效期"), rightsEnd === today ? t("今天结束") : t("{value1} 天", { value1: rightsEnd - today })));
    }
    if (life.pausedOn) fields.append(deckField(t("服务暂停期间"), life.pauseBilling === false ? t("仍安排扣费") : t("暂不安排扣费")));
    const information = deckSection(t("订阅信息"), fields);
    if (record.notes) {
      const notes = node("div", "deck-detail-notes");
      notes.append(node("h4", "", t("备注")), node("p", "", record.notes));
      information.append(notes);
    }

    const expenses = node("dl", "deck-detail-layout");
    const month = monthForecast([record], today, reviewIndex).totals.get(record.currencyCode) || 0n;
    const annual = forecast([record], today, today + 364, reviewIndex).totals.get(record.currencyCode) || 0n;
    const actuals = monthActuals(payments, today);
    expenses.append(deckField(t("本月预计扣费"), money(month, record.currencyCode)),
      deckField(t("未来 365 天预计扣费"), money(annual, record.currencyCode)));
    for (const [currency, amount] of actuals) {
      expenses.append(deckField(t("本月净支出 · {currency}", { currency: currency }), money(amount.paid - amount.refunded, currency)));
    }
    if (actuals.size === 0) expenses.append(deckField(t("本月支付记录"), t("尚未记录")));
    const analysis = deckSection(t("费用分析"), expenses);

    if (bill) {
      const line = `${calendarDateLabel(bill.date)} · ${bill.label} · ${money(units(bill.amount), bill.currency)}`;
      analysis.append(node("p", "muted", line), deckAction("deck-billing-review", t("查看及跟进账单"), () => openBilling(record, bill.date)));
    }

    const recent = node("ul", "deck-recent-payments");
    for (const payment of [...payments].sort((a, b) => serialDay(b.date) - serialDay(a.date)).slice(0, 3)) {
      const row = node("li");
      row.append(node("span", "muted", `${calendarDateLabel(serialDay(payment.date))} · ${payment.kind === "refund" ? t("退款") : t("付款")}`),
        node("strong", "", money(units(payment.amount), payment.currencyCode)));
      recent.append(row);
    }
    const paymentActions = node("div", "actions");
    paymentActions.append(
      deckAction("deck-payments", t("查看付款记录"), () => navigate("payments", { subscription: record.id })),
      deckAction("deck-record-payment", t("记录付款或退款"), () => openPayment(null, record.id)),
    );
    const history = deckSection(t("支付历史"), recent.children.length ? recent : node("p", "muted", t("尚未记录付款或退款。")), paymentActions);
    deckDetail.replaceChildren(actions, information, analysis, history, showTimeline(record));
  }

  const deckPlaceholder = node("div", "deck-card-placeholder", t("正在查看"));
  deckPlaceholder.setAttribute("aria-hidden", "true");

  function paintDeckOrder(records, selected = null) {
    const cards = records.map((record, index) => {
      const entry = deckEntries.get(record.id) || buildDeckCard(record);
      if (arrivingDeckCard === record.id) entry.card.classList.add("is-art-entrance");
      populateDeckCard(entry, record, record === selected);
      entry.card.classList.toggle("is-front", index === records.length - 1 && record !== selected);
      if (record !== selected) return entry.card;
      deckPlaceholder.classList.toggle("is-front", index === records.length - 1);
      return deckPlaceholder;
    });
    const active = new Set(cards);
    for (const child of [...deckCards.children]) {
      if (!active.has(child)) child.remove();
    }
    let position = deckCards.firstElementChild;
    for (const card of cards) {
      if (card !== position) deckCards.insertBefore(card, position);
      position = card.nextElementSibling;
    }
    const hero = selected && deckEntries.get(selected.id)?.card;
    if (hero && hero.parentElement !== deckPreview) deckPreview.replaceChildren(hero);
    else if (!hero) deckPreview.replaceChildren();
    deckStage.classList.toggle("has-selection", Boolean(hero));
    deckInspector.hidden = !hero;
    for (const record of records) updateCardArtwork(deckEntries.get(record.id));
  }

  function renderDeck() {
    if (deckRemoval) return;
    deckPlaceholder.textContent = t("正在查看");
    const records = visibleDeckRecords();
    const selected = records.find(record => record.id === selectedDeckCard);
    if (!selected && selectedDeckCard) {
      selectedDeckCard = null;
      deckOrigin = null;
      finishDeckTransition();
    }
    if (!selected && deckStackAnimation) clearDeckDeparture();
    paintDeckOrder(records, selected);
    const present = new Set(snapshot.subscriptions.map(record => record.id));
    for (const [id, entry] of deckEntries) if (!present.has(id)) {
      artworkVisibility?.unobserve(entry.card);
      window.CardAppearance?.dispose(entry.card);
      deckEntries.delete(id);
    }
    if (!records.length) {
      const empty = storage === "loading" ? emptyPanel(t("正在读取卡片"), "") : searchTerms(deckSearch.value).length
        ? emptyPanel(t("没有匹配的卡片"), t("试试其他关键词。"))
        : showArchived ? emptyPanel(t("还没有归档卡片"), t("可以从卡片详情归档订阅。"))
          : emptyPanel(t("还没有订阅卡片"), t("添加订阅后即可查看扣费和试用安排。"));
      empty.classList.add("deck-empty");
      deckCards.append(empty);
    }
    find("deck-title").textContent = showArchived ? t("归档卡片") : t("订阅卡片");
    deckCards.setAttribute("aria-label", showArchived ? t("归档卡片列表") : t("订阅卡片列表"));
    const restriction = searchTerms(deckSearch.value).length ? t(" · 搜索结果仅供查看") : deckSort.value !== "custom" ? t(" · 自定义排序后可拖动") : "";
    const status = t("卡片 · {length}{restriction}", { length: records.length, restriction: restriction });
    if (find("deck-status").textContent !== status) find("deck-status").textContent = status;
    renderDeckDetail(selected);
    if (selected) {
      const entry = deckEntries.get(selected.id);
      find("deck-inspector-summary").replaceChildren(node("span", "deck-inspector-initials", deckInitials(selected.name)),
        node("span", "deck-inspector-label", `${selected.name} · ${entry.price.textContent}`));
      syncInspectorTitle();
    }
    updateDeckControls();
  }

  function deckPositions() {
    const bounds = new Map();
    for (const card of deckStage.querySelectorAll("[data-card-id]")) {
      const rect = card.getBoundingClientRect();
      if (rect.width && rect.height) bounds.set(card, rect);
    }
    return bounds;
  }

  function revealInsertedCard(id) {
    arrivingDeckCard = null;
    const entry = deckEntries.get(id);
    if (!entry?.card.classList.contains("is-art-entrance")) return;
    const finish = () => {
      entry.card.classList.remove("is-art-entrance");
      updateCardArtwork(entry);
    };
    if (subduedCardMotion() || document.hidden) return finish();
    const animation = entry.card.animate([{ opacity: .2, transform: "translateY(11px)" }, { opacity: 1, transform: "none" }],
      { duration: 270, easing: "cubic-bezier(.2,.82,.21,1)" });
    animation.finished.then(finish, finish);
  }

  function cancelDeckAnimations() {
    for (const [card, { animation }] of deckAnimations) {
      animation.cancel();
      card.classList.remove("is-moving", "is-moving-strip", "is-settling");
    }
    deckAnimations.clear();
  }

  function canAnimateDeck() {
    return !subduedCardMotion() && !document.hidden && typeof deckCards.animate === "function";
  }

  function deckSpring(initial, velocity, duration) {
    // A critically damped spring starts at the current pose and carries the release velocity.
    const speed = 8.4;
    const momentum = initial * speed + velocity * duration;
    const rest = (initial + momentum) * Math.exp(-speed);
    return progress => {
      const settled = progress * progress * progress * (10 + progress * (-15 + 6 * progress));
      return (initial + momentum * progress) * Math.exp(-speed * progress) - rest * settled;
    };
  }

  function deckVelocity(movement) {
    if (!movement || typeof movement.animation.currentTime !== "number") return [0, 0];
    const time = movement.animation.currentTime;
    const start = Math.max(0, time - 8);
    const end = Math.min(movement.duration, time + 8);
    if (end <= start) return [0, 0];
    return [movement.x, movement.y].map(value => (value(end / movement.duration) - value(start / movement.duration)) / (end - start));
  }

  function animateDeck(firstPositions, { hero = null, omit = null, duration = wideDeck.matches ? 385 : 465,
    releaseY = null, stackOpacity = 1, reorder = false } = {}) {
    const velocity = new Map();
    for (const [card, movement] of deckAnimations) velocity.set(card, deckVelocity(movement));
    cancelDeckAnimations();
    if (!canAnimateDeck()) return null;
    duration *= { simple: .77, standard: 1, immersive: 1.14 }[cardPreferences.cardAnimationSpeed] || 1;
    const cards = stackOpacity < 1 ? new Set([...firstPositions.keys(), ...deckCards.querySelectorAll("[data-card-id]")]) : firstPositions.keys();
    for (const card of cards) {
      if (!card.isConnected || card === omit || typeof card.animate !== "function") continue;
      card.classList.add("is-settling");
      const last = card.getBoundingClientRect();
      if (!last.width || !last.height) {
        card.classList.remove("is-settling");
        continue;
      }
      const first = firstPositions.get(card) ?? last;
      const opacity = hero !== card && deckCards.contains(card) ? stackOpacity : 1;
      const dx = first.left - last.left, dy = first.top - last.top;
      const sx = first.width / last.width, sy = first.height / last.height;
      if (Math.hypot(dx, dy) < .5 && Math.abs(1 - sx) + Math.abs(1 - sy) < .004 && opacity === 1) {
        card.classList.remove("is-settling");
        continue;
      }
      if (hero === card) {
        card.classList.add("is-moving");
        if (reorder && !card.classList.contains("is-front")) card.classList.add("is-moving-strip");
      }
      const clampSpeed = speed => Math.max(-2.25, Math.min(2.25, speed));
      const [previousX, previousY] = velocity.get(card) ?? [0, 0];
      const x = deckSpring(dx, clampSpeed(previousX), duration);
      const y = deckSpring(dy, clampSpeed(hero === card && releaseY !== null ? releaseY : previousY), duration);
      const scaleX = deckSpring(sx - 1, 0, duration);
      const scaleY = deckSpring(sy - 1, 0, duration);
      const frames = Array.from({ length: 25 }, (_, i) => {
        const p = i / 24;
        return { offset: p, transform: p === 1 ? "none" : `translate(${x(p)}px,${y(p)}px) scale(${1 + scaleX(p)},${1 + scaleY(p)})`,
          ...(opacity < 1 ? { opacity: opacity + (1 - opacity) * (1 - (1 - p) ** 3) } : {}) };
      });
      const animation = card.animate(frames, { duration });
      const movement = { animation, x, y, duration };
      deckAnimations.set(card, movement);
      animation.addEventListener("finish", () => {
        if (deckAnimations.get(card) !== movement) return;
        deckAnimations.delete(card);
        card.classList.remove("is-moving", "is-moving-strip", "is-settling");
      }, { once: true });
    }
    return deckAnimations.get(hero)?.animation || null;
  }

  function clearDeckDeparture() {
    deckStackAnimation?.cancel();
    deckStackAnimation = null;
    deckCards.classList.remove("is-departing");
    deckCards.inert = false;
    for (const property of ["left", "top", "width"]) deckCards.style.removeProperty(property);
  }

  function animateDeckDeparture(bounds, opacity, duration) {
    Object.assign(deckCards.style, { left: `${bounds.left}px`, top: `${bounds.top}px`, width: `${bounds.width}px` });
    deckCards.classList.add("is-departing");
    deckCards.inert = true;
    const animation = deckCards.animate([{ opacity }, { opacity: 0 }], { duration, fill: "forwards", easing: "ease-out" });
    deckStackAnimation = animation;
    animation.addEventListener("finish", () => {
      if (deckStackAnimation === animation) clearDeckDeparture();
    }, { once: true });
  }

  function finishDeckTransition() {
    ++deckTransition;
    cancelDeckAnimations();
    clearDeckDeparture();
    deckDetailAnimation?.cancel();
    deckStage.dataset.interaction = selectedDeckCard ? "expanded" : "stacked";
  }

  function syncInspectorTitle() {
    if (deckInspector.hidden) return;
    const bar = find("deck-inspector-bar").getBoundingClientRect();
    deckInspector.classList.toggle("is-scrolled", deckPreview.getBoundingClientRect().bottom < bar.bottom + 3);
  }

  function selectDeckCard(id, { gesture, focus = false, openMenu = false } = {}) {
    if (deckRemoval) finishDeckEffect();
    const previous = selectedDeckCard;
    const origin = deckOrigin;
    if (id === previous && !openMenu) return;
    const firstPositions = deckPositions();
    const stackBounds = deckCards.getBoundingClientRect();
    const stackOpacity = stackBounds.width ? Number(getComputedStyle(deckCards).opacity) : 0;
    const epoch = ++deckTransition;
    clearDeckDeparture();
    deckDetailAnimation?.cancel();
    if (!previous && id) deckOrigin = { page: window.scrollY, stack: deckCards.scrollTop, id };
    if (gesture) clearDeckTranslation(gesture);
    selectedDeckCard = id;
    deckStage.dataset.interaction = !id ? "collapsing" : previous && id !== previous ? "switching" : "expanding";
    renderDeck();
    if (id && id !== previous) {
      deckInspector.scrollTop = 0;
      const stageTop = deckStage.getBoundingClientRect().top;
      if (!wideDeck.matches || (!previous && stageTop < 12)) window.scrollTo(0, Math.max(0, stageTop + window.scrollY - 12));
    }
    if (!id && deckOrigin) {
      deckCards.scrollTop = deckOrigin.stack;
      window.scrollTo(0, deckOrigin.page);
    }
    const entry = deckEntries.get(id || previous);
    const compact = !wideDeck.matches;
    if (compact && id && !previous && stackBounds.width && canAnimateDeck()) {
      const fade = { simple: 150, standard: 190, immersive: 220 }[cardPreferences.cardAnimationSpeed] || 190;
      animateDeckDeparture(stackBounds, stackOpacity, fade);
    }
    const hero = animateDeck(firstPositions, { hero: entry?.card, releaseY: gesture?.velocity ?? null,
      stackOpacity: compact && !id ? stackOpacity : 1 });
    const settle = () => {
      if (epoch === deckTransition && ["expanding", "switching", "collapsing"].includes(deckStage.dataset.interaction)) {
        deckStage.dataset.interaction = selectedDeckCard ? "expanded" : "stacked";
      }
    };
    if (hero) {
      hero.addEventListener("finish", settle, { once: true });
      hero.addEventListener("cancel", settle, { once: true });
    }
    else settle();
    if (id && id !== previous && canAnimateDeck()) {
      deckDetailAnimation = deckDetail.animate([{ opacity: 0, transform: "translateY(10px)" }, { opacity: 1, transform: "none" }],
        { duration: wideDeck.matches ? 255 : 315, delay: wideDeck.matches ? 22 : 48, fill: "backwards", easing: "ease-out" });
    }
    if (!id) deckOrigin = null;
    if (openMenu) {
      const menu = find("deck-action-menu");
      if (menu) {
        menu.open = true;
        menu.querySelector("summary").focus({ preventScroll: true });
      }
    } else if (focus) {
      if (id) find("deck-close").focus({ preventScroll: true });
      else (deckEntries.get(origin?.id) || entry)?.face.focus({ preventScroll: true });
    }
    syncInspectorTitle();
  }

  async function persistDeckMove(source, target, { gesture, focus = false } = {}) {
    const records = moveDeckCard(snapshot.subscriptions, source, target);
    if (!canReorderDeck() || records === snapshot.subscriptions) {
      if (gesture) clearDeckTranslation(gesture, true);
      return;
    }
    const firstPositions = deckPositions();
    if (gesture) {
      clearDeckTranslation(gesture);
      animateDeck(firstPositions, { hero: deckEntries.get(source)?.card, duration: 325, releaseY: gesture.velocity, reorder: true });
    }
    await operation(async () => {
      let inFlight = firstPositions;
      await saveLedger({ ...snapshot, subscriptions: records }, () => {
        if (gesture) inFlight = deckPositions();
      });
      find("deck-status").textContent += t(" · 顺序已保存");
      animateDeck(inFlight, { hero: deckEntries.get(source)?.card, duration: 295, reorder: true });
    }, message => {
      const current = deckPositions();
      renderDeck();
      notify(message, true);
      animateDeck(current);
    });
    if (focus && !find("deck").hidden) deckEntries.get(source)?.handle.focus({ preventScroll: true });
  }

  function shiftDeckCard(source, offset) {
    const records = visibleDeckRecords();
    const index = records.findIndex(record => record.id === source);
    if (index >= 0 && records[index + offset]) persistDeckMove(source, records[index + offset].id, { focus: true });
  }

  function clearDeckTranslation(gesture, animateReturn = false) {
    const positions = animateReturn ? deckPositions() : null;
    const detailOpacity = gesture.mode === "tuck" && animateReturn ? Number(getComputedStyle(deckDetail).opacity) : 1;
    gesture.card.style.removeProperty("transform");
    gesture.card.classList.remove("is-dragging", "is-dragging-strip");
    deckDetail.style.removeProperty("opacity");
    if (positions) {
      if (gesture.mode === "sort") paintDeckOrder(gesture.records);
      animateDeck(positions, { hero: gesture.card, duration: 340, releaseY: gesture.velocity, reorder: gesture.mode === "sort" });
      if (detailOpacity < 1 && canAnimateDeck()) {
        deckDetailAnimation = deckDetail.animate([{ opacity: detailOpacity }, { opacity: 1 }], { duration: 230, easing: "ease-out" });
      }
      updateDeckControls();
    }
    deckStage.dataset.interaction = selectedDeckCard ? "expanded" : "stacked";
  }

  function releaseDeckGesture(gesture, cancel) {
    clearTimeout(gesture.hold);
    window.cancelAnimationFrame(gesture.frame);
    deckGesture = null;
    if (deckStage.hasPointerCapture(gesture.pointer)) deckStage.releasePointerCapture(gesture.pointer);
    if (gesture.mode !== "pressed") suppressDeckClick = true;
    if (cancel) clearDeckTranslation(gesture, true);
  }

  function placeDeckDrag(gesture) {
    const top = gesture.y + window.scrollY - gesture.grabOffset;
    const offset = top - gesture.baseTop;
    const lift = subduedCardMotion() ? "" : " scale(1.02)";
    gesture.card.style.transform = `translateY(${offset}px)${lift}`;
  }

  function moveDeckGesture(gesture) {
    const distance = gesture.y - gesture.startY;
    if (gesture.mode === "tuck") {
      const down = Math.max(0, distance - gesture.tuckStart);
      const progress = Math.min(1, down / 165);
      if (!subduedCardMotion()) {
        const x = gesture.tuckX * (1 - progress);
        const y = gesture.tuckY + down;
        gesture.card.style.transform = `translate(${x}px,${y}px) scale(${gesture.tuckScale * (1 - progress * .045)})`;
        deckDetail.style.opacity = String(gesture.detailOpacity * (1 - .63 * progress));
      }
      return;
    }
    if (gesture.mode !== "sort") return;
    placeDeckDrag(gesture);
    const position = gesture.y + window.scrollY - gesture.grabOffset;
    let target = gesture.target;
    let currentGap = Infinity;
    let gap = Infinity;
    for (const slot of gesture.slots) {
      const separation = Math.abs(position - slot.top);
      if (slot.id === gesture.target) currentGap = separation;
      if (separation < gap) {
        target = slot.id;
        gap = separation;
      }
    }
    // A small dead band prevents a neighbour repeatedly swapping near a slot boundary.
    if (target === gesture.target || gap + 6 >= currentGap) return;
    const from = deckPositions();
    const preview = moveDeckCard(gesture.records, gesture.id, target);
    gesture.target = target;
    gesture.card.style.removeProperty("transform");
    paintDeckOrder(preview);
    gesture.baseTop = gesture.card.getBoundingClientRect().top + window.scrollY;
    placeDeckDrag(gesture);
    animateDeck(from, { omit: gesture.card, duration: 265 });
  }

  function scheduleDeckGesture(gesture) {
    if (gesture.frame) return;
    gesture.frame = window.requestAnimationFrame(time => {
      gesture.frame = 0;
      if (deckGesture !== gesture) return;
      const elapsed = Math.min(32, time - (gesture.frameTime ?? time - 16));
      gesture.frameTime = time;
      const edge = 64;
      const depth = gesture.mode === "sort" ? (gesture.y < edge ? gesture.y - edge : Math.max(0, gesture.y - (window.innerHeight - edge))) : 0;
      if (depth) window.scrollBy(0, Math.sign(depth) * Math.min(1.05, Math.max(.12, Math.abs(depth) / 67)) * elapsed);
      moveDeckGesture(gesture);
      if (depth) scheduleDeckGesture(gesture);
    });
  }

  function beginDeckGesture(gesture, mode) {
    if (deckGesture !== gesture || (mode === "sort" && !canReorderDeck())) return;
    clearTimeout(gesture.hold);
    gesture.mode = mode;
    const from = deckPositions();
    const visual = from.get(gesture.card);
    const previous = deckAnimations.get(gesture.card);
    previous?.animation.cancel();
    deckAnimations.delete(gesture.card);
    gesture.card.classList.remove("is-moving", "is-moving-strip", "is-settling");
    gesture.card.classList.add("is-dragging");
    gesture.card.classList.toggle("is-dragging-strip", mode === "sort" && !gesture.card.classList.contains("is-front"));
    const rest = gesture.card.getBoundingClientRect();
    gesture.baseTop = rest.top + window.scrollY;
    gesture.grabOffset = gesture.startY - (visual?.top ?? gesture.startY);
    if (mode === "sort") {
      gesture.records = visibleDeckRecords();
      gesture.slots = gesture.records.map(record => ({ id: record.id, top: deckEntries.get(record.id).card.offsetTop + deckCards.getBoundingClientRect().top + window.scrollY }));
      gesture.target = gesture.id;
    } else {
      gesture.tuckStart = previous ? gesture.y - gesture.startY : 0;
      gesture.tuckX = visual ? visual.left - rest.left : 0;
      gesture.tuckY = visual ? visual.top - rest.top : 0;
      gesture.tuckScale = visual && rest.width ? visual.width / rest.width : 1;
      gesture.detailOpacity = Number(getComputedStyle(deckDetail).opacity);
      deckDetailAnimation?.cancel();
    }
    deckStage.dataset.interaction = mode === "sort" ? "reordering" : "interactiveCollapse";
    try { deckStage.setPointerCapture(gesture.pointer); } catch { /* Window events cover an uncaptured pointer. */ }
    moveDeckGesture(gesture);
    scheduleDeckGesture(gesture);
  }

  function openDeckContext(card) {
    if (busy || storage !== "ready") return;
    selectDeckCard(card.dataset.cardId, { openMenu: true });
  }

  deckStage.addEventListener("pointerdown", event => {
    suppressDeckClick = false;
    const card = event.target.closest("[data-card-id]");
    const handle = event.target.closest(".deck-drag-handle");
    if (!event.isPrimary || event.button !== 0 || !card || deckGesture || busy || storage !== "ready") return;
    const expanded = card.classList.contains("is-selected");
    const tuck = expanded && Boolean(event.target.closest(".deck-card-top"));
    const sortable = !expanded && canReorderDeck() && visibleDeckRecords().length > 1;
    const gesture = {
      card, id: card.dataset.cardId, pointer: event.pointerId, startX: event.clientX, startY: event.clientY,
      y: event.clientY, sampleTime: performance.now(), velocity: 0, mode: "pressed",
      sortByMotion: sortable && Boolean(handle || event.pointerType === "mouse"), tuck,
    };
    deckGesture = gesture;
    if (!["expanding", "switching", "collapsing"].includes(deckStage.dataset.interaction)) deckStage.dataset.interaction = "pressed";
    if (!expanded && (handle || event.pointerType !== "mouse")) {
      gesture.hold = window.setTimeout(() => {
        if (handle && sortable) beginDeckGesture(gesture, "sort");
        else {
          gesture.mode = "context";
          releaseDeckGesture(gesture, false);
          openDeckContext(card);
        }
      }, 410);
    }
  });

  window.addEventListener("pointermove", event => {
    const gesture = deckGesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    const time = performance.now();
    const velocity = (event.clientY - gesture.y) / Math.max(1, time - gesture.sampleTime);
    gesture.velocity = .45 * gesture.velocity + .55 * velocity;
    gesture.sampleTime = time;
    gesture.y = event.clientY;
    if (gesture.mode === "pressed") {
      const y = event.clientY - gesture.startY, x = event.clientX - gesture.startX;
      if (Math.hypot(x, y) < 10) return;
      if (gesture.tuck && y > Math.abs(x) * 1.25) beginDeckGesture(gesture, "tuck");
      else if (gesture.sortByMotion && Math.abs(y) > Math.abs(x) * .8) beginDeckGesture(gesture, "sort");
      else {
        gesture.mode = "moved";
        releaseDeckGesture(gesture, true);
        return;
      }
    }
    event.preventDefault();
    scheduleDeckGesture(gesture);
  });

  window.addEventListener("pointerup", event => {
    const gesture = deckGesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    gesture.y = event.clientY;
    if (gesture.mode === "sort" || gesture.mode === "tuck") moveDeckGesture(gesture);
    releaseDeckGesture(gesture, false);
    if (gesture.mode === "pressed") {
      if (deckStage.dataset.interaction === "pressed") deckStage.dataset.interaction = selectedDeckCard ? "expanded" : "stacked";
      return;
    }
    const distance = event.clientY - gesture.startY;
    const velocity = performance.now() - gesture.sampleTime > 110 ? 0 : gesture.velocity;
    gesture.velocity = velocity;
    if (gesture.mode === "tuck" && acceptsTuck(distance, velocity)) {
      selectDeckCard(null, { gesture, focus: true });
      return;
    }
    const bounds = deckCards.getBoundingClientRect();
    const validDrop = event.clientX >= bounds.left - 12 && event.clientX <= bounds.right + 12
      && event.clientY >= Math.max(0, bounds.top - 16) && event.clientY <= Math.min(window.innerHeight, bounds.bottom + 16);
    if (gesture.mode === "sort" && validDrop && gesture.target !== gesture.id) {
      persistDeckMove(gesture.id, gesture.target, { gesture, focus: true });
    } else clearDeckTranslation(gesture, true);
  });

  function cancelDeckPointer(event) {
    if (deckGesture?.pointer === event.pointerId) releaseDeckGesture(deckGesture, true);
  }

  window.addEventListener("pointercancel", cancelDeckPointer);
  window.addEventListener("blur", () => { if (deckGesture) releaseDeckGesture(deckGesture, true); });
  deckStage.addEventListener("lostpointercapture", event => {
    if (event.target === deckStage) cancelDeckPointer(event);
  });
  deckStage.addEventListener("contextmenu", event => {
    const card = event.target.closest("[data-card-id]");
    if (!card || busy) return;
    event.preventDefault();
    if (deckGesture) releaseDeckGesture(deckGesture, true);
    openDeckContext(card);
  });

  deckStage.addEventListener("click", event => {
    const card = event.target.closest("[data-card-id]");
    if (!card || !event.target.closest(".deck-card-face")) return;
    if (suppressDeckClick && event.detail !== 0) {
      suppressDeckClick = false;
      return;
    }
    if (storage !== "ready" || busy) return;
    selectDeckCard(selectedDeckCard === card.dataset.cardId ? null : card.dataset.cardId, { focus: true });
  });

  find("deck-close").addEventListener("click", () => selectDeckCard(null, { focus: true }));
  deckInspector.addEventListener("scroll", syncInspectorTitle, { passive: true });
  window.addEventListener("scroll", syncInspectorTitle, { passive: true });
  for (const displayMode of [wideDeck, reduceMotion]) displayMode.addEventListener("change", () => {
    if (deckGesture) releaseDeckGesture(deckGesture, true);
    if (displayMode === reduceMotion && subduedCardMotion()) finishDeckEffect();
    finishDeckTransition();
    syncInspectorTitle();
    refreshArtwork();
  });
  find("deck").addEventListener("keydown", event => {
    if (event.defaultPrevented) return;
    if (event.key === "Escape") {
      const menu = event.target.closest("details[open]");
      if (deckGesture) releaseDeckGesture(deckGesture, true);
      else if (menu) {
        menu.open = false;
        menu.querySelector("summary").focus();
      } else if (selectedDeckCard) selectDeckCard(null, { focus: true });
      else return;
      event.preventDefault();
      return;
    }
    const card = event.target.closest("[data-card-id]");
    if (!card) return;
    if (event.key === "ContextMenu" || (event.shiftKey && event.key === "F10")) {
      event.preventDefault();
      openDeckContext(card);
      return;
    }
    if ((event.key === "ArrowUp" || event.key === "ArrowDown") && canReorderDeck()
        && (event.target.closest(".deck-drag-handle") || event.altKey)) {
      event.preventDefault();
      shiftDeckCard(card.dataset.cardId, event.key === "ArrowUp" ? -1 : 1);
    }
  });

  let activeDeckEffect = null;

  function captureCardEffect(record) {
    const entry = deckEntries.get(record.id);
    if (!entry?.card.isConnected || find("deck").hidden || !window.CardAppearance || document.hidden) return null;
    const bounds = entry.card.getBoundingClientRect();
    if (!bounds.width || !bounds.height || bounds.bottom <= 0 || bounds.top >= innerHeight) return null;
    try {
      const texture = window.CardAppearance.snapshot(entry.card);
      return texture ? { texture, bounds, entry } : null;
    } catch {
      return null;
    }
  }

  function releaseCardSlots(removal) {
    if (deckRemoval !== removal) return;
    const first = deckPositions();
    removal.entry.card.classList.remove("is-removal-source");
    deckInspector.inert = false;
    deckRemoval = null;
    if (!find("deck").hidden) {
      renderDeck();
      animateDeck(first, { duration: 325 });
      if (document.activeElement === document.body) find("deck-add").focus({ preventScroll: true });
    }
  }

  function finishDeckEffect() {
    activeDeckEffect?.();
    if (deckRemoval) releaseCardSlots(deckRemoval);
  }

  function playCardEffect(effect, type, sound = null) {
    if (!effect || type === "none" || !window.CardShred) {
      sound?.dispose();
      return;
    }
    finishDeckEffect();
    const isDeletion = type !== "archive";
    const reduced = subduedCardMotion();
    const deck = find("deck");
    const focused = type === "shred" && !reduced;
    if (isDeletion) {
      deckRemoval = effect;
      effect.entry.card.classList.add("is-removal-source");
      updateCardArtwork(effect.entry);
      deckInspector.inert = true;
    }
    const stop = window.CardShred.play(effect.texture, effect.bounds, {
      type, speed: cardPreferences.cardAnimationSpeed, reduced,
      deckBounds: focused ? deck.getBoundingClientRect() : undefined,
      onRelease: isDeletion ? () => releaseCardSlots(effect) : undefined,
      onFinish: () => {
        if (activeDeckEffect === stop) activeDeckEffect = null;
        if (focused) {
          deck.inert = false;
          if (!deck.hidden && document.activeElement === document.body) find("deck-add").focus({ preventScroll: true });
        }
      },
    });
    if (!stop) {
      if (isDeletion) releaseCardSlots(effect);
      sound?.dispose();
      return;
    }
    activeDeckEffect = stop;
    if (focused) deck.inert = true;
    if (isDeletion && !reduced) {
      if (cardPreferences.cardHaptics && !find("card-haptics-pref").hidden) navigator.vibrate?.(12);
      sound?.play();
    } else sound?.dispose();
  }

  function hideDeleteUndo() {
    window.clearTimeout(undoDeleteTimer);
    undoDeletedCard = null;
    undoDeleteToast.hidden = true;
  }

  function scheduleDeleteUndoTimeout() {
    window.clearTimeout(undoDeleteTimer);
    undoDeleteTimer = window.setTimeout(hideDeleteUndo, 9500);
  }

  function showDeleteUndo(record) {
    hideDeleteUndo();
    undoDeletedCard = record;
    find("deck-undo-message").textContent = t("{name} 已移入最近删除。", { name: record.name });
    undoDeleteToast.hidden = false;
    scheduleDeleteUndoTimeout();
  }

  async function undoCardDeletion() {
    const record = undoDeletedCard;
    if (!record || !etag || storage !== "ready") return;
    const cameFromToast = undoDeleteToast.contains(document.activeElement);
    finishDeckEffect();
    const first = deckPositions();
    let restored = false;
    await operation(async () => {
      await acceptLedger(await api("deleted/restore", {
        method: "POST", headers: { "Content-Type": "application/json", "If-Match": etag }, body: JSON.stringify({ id: record.id }),
      }));
      restored = true;
      hideDeleteUndo();
      animateDeck(first, { duration: 325 });
      const card = deckEntries.get(record.id)?.card;
      if (card?.isConnected && !subduedCardMotion()) card.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 220, easing: "ease-out" });
      notify(t("订阅已恢复。"));
    }, error => notify(error, true));
    const focus = document.activeElement;
    if (restored && cameFromToast && (focus === document.body || undoDeleteToast.contains(focus))) {
      const activeView = views.find(view => !find(view).hidden);
      const face = deckEntries.get(record.id)?.face;
      const target = activeView === "deck" && face?.isConnected ? face : find(`${activeView}-title`);
      target?.focus();
    }
  }

  async function archiveDeckCard(record) {
    const effect = captureCardEffect(record);
    const first = deckPositions();
    await operation(async () => {
      const replacement = { ...record };
      if (record.archived) delete replacement.archived;
      else replacement.archived = true;
      await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.map(item => item.id === record.id ? replacement : item) }, () => {
        selectedDeckCard = null;
      });
      playCardEffect(effect, "archive");
      animateDeck(first, { duration: 325 });
      find("deck-status").textContent += record.archived ? t(" · 已恢复") : t(" · 已归档");
    }, message => notify(message, true));
    find("deck-archive-toggle").focus({ preventScroll: true });
  }

  async function deleteDeckCard(record, fromEditor = false) {
    if (busy || !window.confirm(t("删除订阅「{name}」？实际订阅请通过服务商管理。此卡片可在数据与备份中恢复，付款和退款会保留。", { name: record.name }))) return;
    const effect = cardPreferences.cardDeleteEffect === "none" ? null : captureCardEffect(record);
    const sound = effect && cardPreferences.cardSounds && !subduedCardMotion() ? window.CardShred?.prepareSound() : null;
    await operation(async () => {
      if (fromEditor) ensureRecordUnchanged();
      await saveLedger({ ...snapshot, subscriptions: snapshot.subscriptions.filter(item => item.id !== record.id) }, () => {
        if (fromEditor) subscriptionDialog.close();
        playCardEffect(effect, cardPreferences.cardDeleteEffect, sound);
      });
      showDeleteUndo(record);
      if (!deckRemoval && !find("deck").hidden) find("deck-add").focus({ preventScroll: true });
    }, message => {
      sound?.dispose();
      if (fromEditor) formError("subscription-error", message);
      else notify(message, true);
    });
  }

  function restorePreviewRows(preview, filename, backup) {
    const validCount = count => Number.isSafeInteger(count) && count >= 0;
    const group = (counts, labelFor) => {
      if (!counts || typeof counts !== "object" || Array.isArray(counts)) return null;
      const entries = Object.entries(counts);
      if (entries.some(([key, count]) => !labelFor(key) || !validCount(count))
        || entries.reduce((sum, [, count]) => sum + count, 0) !== preview.subscriptions) return null;
      return entries.filter(([, count]) => count > 0).map(([key, count]) => t("{labelFor} {count} 项", { labelFor: labelFor(key), count: count })).join(" · ");
    };
    const status = group(preview.statusCounts, key => Object.hasOwn(statuses, key) ? statuses[key] : null);
    const currencies = group(preview.currencyCounts, key => /^[A-Z]{3}$/.test(key) ? key : null);
    const payments = preview.payments ?? 0;
    const reviews = preview.billingReviews ?? 0;
    const events = preview.lifecycleEvents ?? 0;
    if (![preview.subscriptions, preview.budgets, payments, reviews, events].every(validCount) || status === null || currencies === null) {
      throw new Error(t("本机服务返回了无效的备份预览。"));
    }
    const before = storage === "ready"
      ? t("{length} 项订阅 · {lengthValue} 个预算 · {lengthValueValue} 笔付款记录", { length: snapshot.subscriptions.length, lengthValue: Object.keys(snapshot.budgets).length, lengthValueValue: snapshot.payments.length })
      : t("无法读取");
    const rows = [metric(t("备份文件"), filename), metric(t("当前账本"), before),
      metric(t("备份订阅"), t("{subscriptions} 项", { subscriptions: preview.subscriptions })), metric(t("备份预算"), t("{budgets} 个", { budgets: preview.budgets })), metric(t("备份付款记录"), t("{payments} 笔", { payments: payments }))];
    if (reviews) rows.push(metric(t("账单跟进"), t("{reviews} 笔", { reviews: reviews })));
    if (events) rows.push(metric(t("生命周期记录"), t("{events} 项", { events: events })));
    if (Array.isArray(backup.recentlyDeleted) && backup.recentlyDeleted.length) rows.push(metric(t("最近删除"), t("{length} 项", { length: backup.recentlyDeleted.length })));
    const changes = preview.changes;
    if (storage === "ready" && changes) {
      const collections = [["subscriptions", t("订阅变化")], ["payments", t("付款和退款变化")], ["budgets", t("预算变化")],
        ["billingReviews", t("账单跟进"), true], ["lifecycleEvents", t("生命周期记录"), true],
        ["recentlyDeleted", t("最近删除"), true], ["actionCenter", t("待办中心"), true]];
      for (const [key, label, changesOnly] of collections) {
        const delta = changes[key];
        const counts = delta && [delta.added, delta.updated, delta.removed];
        if (counts && counts.every(validCount) && (!changesOnly || counts.some(count => count > 0))) {
          rows.push(metric(label, t("新增 {added} · 更新 {updated} · 移除 {removed}", { added: delta.added, updated: delta.updated, removed: delta.removed })));
        }
      }
    }
    if (status) rows.push(metric(t("订阅状态"), status));
    if (currencies) rows.push(metric(t("订阅币种"), currencies));
    return rows;
  }

  async function previewRestore(body, filename, revision, { afterPreview, backup } = {}) {
    if (!revision) throw new Error(t("请先重新读取账本。"));
    const preview = await (await api("backup/preview", {
      method: "POST", headers: { "Content-Type": "application/json" }, body,
    })).json();
    const contents = backup ?? JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body));
    const rows = restorePreviewRows(preview, filename, contents);
    pendingBackup = { body, revision };
    find("restore-summary").replaceChildren(...rows);
    formError("restore-error", "");
    afterPreview?.();
    restoreDialog.showModal();
  }

  function openBackupPassword(importing) {
    backupPasswordForm.reset();
    find("backup-password-title").textContent = importing ? t("解锁加密备份") : t("导出加密备份");
    find("backup-password-hint").textContent = importing ? t("输入此备份的密码，解锁后先核对内容。") : t("请妥善保管独立的备份密码，恢复时需要输入。");
    find("backup-password-confirmation").hidden = importing;
    find("backup-password-submit").textContent = importing ? t("解锁并核对") : t("导出加密备份");
    formError("backup-password-error", "");
    backupPasswordDialog.showModal();
    backupPasswordForm.elements.namedItem("password").focus();
  }

  function saveBlob(blob, filename) {
    const address = URL.createObjectURL(blob);
    const link = node("a");
    link.href = address;
    link.download = filename;
    document.body.append(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(address), 1000);
  }

  function dueText(day, label) {
    const difference = day - today;
    if (difference < 0) return t("{label}逾期 {value2} 天", { label: label, value2: -difference });
    if (difference === 0) return t("今天{label}", { label: label });
    if (difference === 1) return t("明天{label}", { label: label });
    if (difference <= 6) return t("{difference} 天后{label}", { difference: difference, label: label });
    return `${calendarDateLabel(day)} · ${label}`;
  }

  function compareRecords(first, second) {
    return uiCompare(first.name, second.name) || first.id.localeCompare(second.id);
  }

  function compareDates(first, second) {
    return first.date - second.date || compareRecords(first.record, second.record);
  }

  function row(record, date, kind = t("续费")) {
    const detail = date === null ? statuses[record.status] : dueText(date, kind);
    return recordRow(record, detail, { overdue: date !== null && date < today });
  }

  function recordRow(record, detail, { overdue = false, showAmount = true } = {}) {
    const button = node("button", "row");
    button.type = "button";
    button.disabled = storage !== "ready";
    const identity = node("span", "row-identity");
    identity.append(node("span", "row-title", record.name), node("span", "row-meta", `${categories[record.category]} · ${cycles[record.cycle]} · ${record.currencyCode}${record.archived ? t(" · 已归档") : ""}`));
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
    find("forecast-title").textContent = t("未来 {days} 天", { days: days });
    find("forecast").replaceChildren(
      node("p", "muted", upcomingForecast.count ? t("预计扣费 {count} 笔", { count: upcomingForecast.count }) : t("没有计划扣费")),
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
      report.replaceChildren(node("p", "muted", t("本月没有预计扣费。")));
      return;
    }
    const amounts = [...totals.get(currency)];
    const total = amounts.reduce((sum, [, amount]) => sum + amount, 0n);
    amounts.sort(([leftCategory, left], [rightCategory, right]) => left === right
      ? uiCompare(categories[leftCategory], categories[rightCategory]) : left > right ? -1 : 1);
    report.replaceChildren(
      metric(t("预计扣费合计（{currency}）", { currency: currency }), money(total, currency)),
      ...amounts.map(([category, amount]) => metric(categories[category], money(amount, currency))),
    );
  }

  function renderDashboard() {
    const monthly = monthForecast(snapshot.subscriptions, today, reviewIndex);
    const monthlyTotals = [...monthly.totals].sort(([left], [right]) => left.localeCompare(right));
    find("monthly-forecast").replaceChildren(...(monthlyTotals.length
      ? monthlyTotals.map(([code, amount]) => metric(code, money(amount, code)))
      : [node("p", "muted", t("本月没有预计扣费。"))]));
    const monthlyCount = find("monthly-forecast-count");
    monthlyCount.hidden = !monthly.count;
    monthlyCount.textContent = t("本月计划 {count} 笔扣费，各币种分别统计。", { count: monthly.count });
    const actual = [...monthActuals(snapshot.payments, today)].sort(([left], [right]) => left.localeCompare(right));
    const actualPanel = find("actual-spending");
    actualPanel.replaceChildren(...(actual.length ? actual.map(([code, totals]) => {
      const group = node("div", "actual-currency");
      group.append(metric(code, money(totals.paid - totals.refunded, code)),
        node("span", "muted actual-breakdown", t("付款 {amount} · 退款 {amountValue}", { amount: money(totals.paid, code), amountValue: money(totals.refunded, code) })));
      return group;
    }) : [node("p", "muted", t("本月还没有已记录的付款或退款。")) ]));
    const annual = annualized(snapshot.subscriptions, today);
    const codes = [...annual.keys()].sort((a, b) => Number(b === "CNY") - Number(a === "CNY") || a.localeCompare(b));
    const spending = find("spending");
    if (codes.length) {
      spending.replaceChildren(...codes.map(code => {
        const yearly = annual.get(code);
        const average = (yearly + 6n) / 12n;
        const group = node("div", "hero-group");
        group.append(node("span", "currency-caption", code));
        group.append(metric(t("月均成本"), money(average, code)));
        group.append(metric(t("年均成本"), money(yearly, code)));
        return group;
      }), node("p", "muted", t("按有效的定期订阅估算")));
    } else {
      spending.replaceChildren(node("strong", "", t("暂无定期支出")), node("p", "muted", t("添加定期订阅后，即可查看月均和年均支出。")));
    }

    renderForecast();
    renderCategorySpending();

    const budgets = Object.keys(snapshot.budgets).sort();
    const budgetPanel = find("budget-progress");
    if (budgets.length) {
      const month = monthly.totals;
      budgetPanel.replaceChildren(node("p", "muted", t("本月预计扣费 / 预算")), ...budgets.map(code => {
        const amount = month.get(code) || 0n;
        const limit = units(snapshot.budgets[code]);
        const group = node("div", "budget-row");
        const chart = node("progress", amount > limit ? "over" : "");
        chart.max = 1;
        chart.value = amount >= limit ? Number(amount > 0n || limit > 0n) : Number(amount) / Number(limit);
        chart.setAttribute("aria-label", t("{code} 本月预计扣费占预算比例", { code: code }));
        group.append(metric(code, `${money(amount, code)} / ${money(limit, code)}`), chart);
        if (amount > limit) group.append(node("span", "warning-text", t("预计超预算 {amount}", { amount: money(amount - limit, code) })));
        else group.append(node("span", "muted", t("预计剩余 {amount}", { amount: money(limit - amount, code) })));
        return group;
      }));
    } else {
      budgetPanel.replaceChildren(node("p", "muted", t("可在设置中按币种添加预算。")));
    }

    const upcoming = snapshot.subscriptions.map(record => ({ record, date: nextPendingCharge(record) }))
      .filter(item => item.date !== null).sort(compareDates);
    find("upcoming").replaceChildren(...(upcoming.length ? upcoming.slice(0, 6).map(item => row(item.record, item.date))
      : [emptyPanel(t("没有待续费的订阅"), t("有效订阅的下次扣费会显示在这里。"))]));

    const trials = trialsBetween(snapshot.subscriptions, today, today + 29).sort(compareDates);
    find("trial-agenda").replaceChildren(...(trials.length
      ? trials.map(({ record, date }) => recordRow(record, dueText(date, t("试用到期")), { showAmount: false }))
      : [emptyPanel(t("未来 30 天没有试用到期"), t("为订阅填写试用结束日期后即可查看。"))]));

    const reminders = [];
    for (const record of snapshot.subscriptions) {
      if (record.reminderDays == null || record.lifecycle?.trackingPaused || !canSchedule(record, today)) continue;
      const byDay = new Map();
      const add = (date, kind) => {
        if (date !== null && date >= today && date - today <= record.reminderDays && canSchedule(record, date)) {
          byDay.set(date, { record, date, kind });
        }
      };
      add(nextPendingCharge(record), t("续费"));
      add(dayOf(record.lifecycle?.endsOn), t("权益到期"));
      const trial = dayOf(record.trialEndDate);
      if (trial !== null && !billingIsPaused(record, trial)) add(trial, t("试用到期"));
      const focusBill = relevantBill(record);
      if (focusBill && ["failed", "retrying"].includes(focusBill.state)) {
        add(dayOf(focusBill.review?.retryOn), t("预计重试"));
        add(dayOf(focusBill.review?.graceEndsOn), t("宽限期结束"));
      }
      add(dayOf(record.lifecycle?.graceEndsOn), t("宽限期结束"));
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
    const sorted = matches.map(record => ({ record, date: nextPendingCharge(record) })).sort((a, b) => {
      if (sort === "name") return compareRecords(a.record, b.record);
      if (sort === "price") {
        return a.record.currencyCode.localeCompare(b.record.currencyCode) || b.record.amount - a.record.amount
          || compareRecords(a.record, b.record);
      }
      return (a.date ?? Infinity) - (b.date ?? Infinity) || compareRecords(a.record, b.record);
    });
    find("list-count").textContent = filtered ? t("显示 {length} / {lengthValue} 项", { length: sorted.length, lengthValue: snapshot.subscriptions.length }) : t("共 {length} 项", { length: sorted.length });
    const rows = document.createDocumentFragment();
    let groupCurrency;
    for (const { record, date } of sorted) {
      if (sort === "price" && !currency && record.currencyCode !== groupCurrency) {
        groupCurrency = record.currencyCode;
        rows.append(node("h2", "row-group-title", groupCurrency));
      }
      rows.append(row(record, date));
    }
    if (!sorted.length) rows.append(snapshot.subscriptions.length ? emptyPanel(t("没有匹配的订阅"), t("试试其他关键词或清除筛选条件。"))
      : emptyPanel(t("还没有订阅"), t("添加第一个订阅，记录价格和下次扣费日期。")));
    find("subscription-list").replaceChildren(rows);
  }

  function calendarDateLabel(day, options = { year: "numeric", month: "long", day: "numeric" }) {
    return uiDate(new Date(day * dayMilliseconds), { timeZone: "UTC", ...options });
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
    const paymentCount = events?.payments.length || 0;
    const description = [calendarDateLabel(day)];
    const button = node("button", "calendar-day");
    const marks = node("span", "calendar-day-marks");
    marks.setAttribute("aria-hidden", "true");
    if (chargeCount) {
      description.push(t("预计扣费 {chargeCount} 笔", { chargeCount: chargeCount }));
      marks.append(node("span", "calendar-mark charge"));
    }
    if (trialCount) {
      description.push(t("试用到期 {trialCount} 项", { trialCount: trialCount }));
      marks.append(node("span", "calendar-mark trial"));
    }
    if (reviewCount) {
      description.push(t("跟进记录 {reviewCount} 笔", { reviewCount: reviewCount }));
      marks.append(node("span", "calendar-mark review"));
    }
    if (paymentCount) {
      description.push(t("{length} 笔付款与退款", { length: paymentCount }));
      marks.append(node("span", "calendar-mark payment"));
    }

    cell.setAttribute("aria-selected", String(selected));
    button.type = "button";
    button.dataset.day = String(day);
    button.tabIndex = selected ? 0 : -1;
    button.setAttribute("aria-label", description.join(" · "));
    if (day === today) button.setAttribute("aria-current", "date");
    button.append(node("span", "calendar-number", uiNumber(dateParts(day).day)), marks);
    cell.append(button);
    return cell;
  }

  function calendarEventRows(events, date) {
    return [
      ...events.charges.sort(compareRecords).map(record => billingRow(record, date)),
      ...events.trials.sort(compareRecords).map(record => recordRow(record, t("试用到期"), { showAmount: false })),
      ...events.reviews.sort(compareRecords).map(record => billingRow(record, date)),
      ...events.payments.sort(comparePayments).map(paymentRow),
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
    if (!days.size) agenda.append(emptyPanel(t("本月没有符合条件的日程"), t("选择其他月份或调整筛选条件。")));
    find("calendar-agenda").replaceChildren(agenda);
  }

  function renderCalendar(moveFocus = false) {
    updateCurrencyOptions(calendarCurrency);
    const currency = calendarCurrency.value;
    const kind = calendarKind.value;
    const visibleRecords = currency ? snapshot.subscriptions.filter(record => record.currencyCode === currency) : snapshot.subscriptions;
    const visiblePayments = currency ? snapshot.payments.filter(payment => payment.currencyCode === currency) : snapshot.payments;
    const title = calendarDateLabel(calendarDay, { year: "numeric", month: "long" });
    const monthTitle = find("calendar-month");
    if (monthTitle.textContent !== title) monthTitle.textContent = title;
    find("calendar-day-title").textContent = calendarDateLabel(calendarDay);
    calendarJumpDate.value = dateString(calendarDay);
    const schedule = calendarMonth(visibleRecords, calendarDay, kind, reviewIndex, visiblePayments);
    find("calendar-charge-legend").hidden = kind !== "" && kind !== "charges";
    find("calendar-trial-legend").hidden = kind !== "" && kind !== "trials";
    find("calendar-review-legend").hidden = ![...schedule.days.values()].some(day => day.reviews.length);
    find("calendar-payment-legend").hidden = kind !== "" && kind !== "payments";
    find("calendar-total-panel").hidden = kind !== "" && kind !== "charges";
    find("calendar-previous").disabled = schedule.first === firstSupportedDay;
    find("calendar-next").disabled = schedule.last === lastSupportedDay;
    const focus = moveFocus || calendarGrid.contains(document.activeElement);
    const headings = node("div", "calendar-week");
    headings.setAttribute("role", "row");
    const monday = serialDay({ year: 2024, month: 1, day: 1 });
    for (let i = 0; i < 7; i++) {
      const day = monday + i;
      const heading = node("span", "calendar-weekday", calendarDateLabel(day, { weekday: "short" }));
      heading.setAttribute("role", "columnheader");
      heading.setAttribute("aria-label", calendarDateLabel(day, { weekday: "long" }));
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
      : [node("p", "muted", t("当月没有预计扣费。")) ]));

    const events = schedule.days.get(calendarDay);
    const details = events ? calendarEventRows(events, calendarDay) : [emptyPanel(t("当日没有计划事项"), t("选择其他日期或调整筛选条件。"))];
    find("calendar-events").replaceChildren(...details);
    renderCalendarAgenda(schedule.days);
    updatePaymentControls();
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
      case "ArrowLeft": target = day + (document.documentElement.dir === "rtl" ? 1 : -1); break;
      case "ArrowRight": target = day + (document.documentElement.dir === "rtl" ? -1 : 1); break;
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
      const edit = node("button", "text-button", t("编辑"));
      edit.type = "button";
      edit.disabled = storage !== "ready";
      edit.setAttribute("aria-label", t("编辑 {currency} 预算", { currency: currency }));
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

  function updatePaymentControls() {
    const unavailable = busy || storage !== "ready";
    for (const button of all(".payment-row")) button.disabled = unavailable;
    const noChoices = !snapshot.subscriptions.length && !snapshot.payments.length;
    const calendarAdd = find("calendar-payment-add");
    const future = calendarDay > today;
    find("payment-add").disabled = unavailable || noChoices;
    calendarAdd.disabled = unavailable || noChoices || future;
    find("calendar-payment-date-hint").hidden = !future;
    if (future) calendarAdd.setAttribute("aria-describedby", "calendar-payment-date-hint");
    else calendarAdd.removeAttribute("aria-describedby");
  }

  function comparePayments(left, right) {
    return serialDay(right.date) - serialDay(left.date) || left.id.localeCompare(right.id);
  }

  function paymentRow(payment) {
    const refund = payment.kind === "refund";
    const button = node("button", "row payment-row");
    button.type = "button";
    button.disabled = busy || storage !== "ready";
    button.dataset.paymentId = payment.id;
    const identity = node("span", "row-identity");
    const date = serialDay(payment.date);
    const labels = [calendarDateLabel(date), refund ? t("退款") : t("已支付")];
    if (payment.billingDate) labels.push(t("账单日 {date}", { date: calendarDateLabel(dayOf(payment.billingDate)) }));
    if (payment.paymentMethod) labels.push(payment.paymentMethod);
    if (date > today) labels.push(t("未来日期"));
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
      .sort(comparePayments);
    find("payment-list-status").textContent = payments.length ? t("{length} 笔付款与退款", { length: payments.length }) : "";
    const rows = document.createDocumentFragment();
    for (const payment of payments) rows.append(paymentRow(payment));
    if (!payments.length) rows.append(emptyPanel(t("还没有付款记录"), snapshot.subscriptions.length
      ? t("记录已经发生的付款或退款，即可查看实际支出。") : t("添加订阅后即可记录付款或退款。")));
    find("payment-list").replaceChildren(rows);
  }

  function render() {
    indexBills();
    if (!find("deck").hidden) renderDeck();
    renderDashboard();
    renderActionCenter();
    renderSubscriptions();
    if (!find("payments").hidden) renderPayments();
    renderSettings();
    if (!find("calendar").hidden) renderCalendar();
    if (!find("bills").hidden) renderBillLedger();
    if (!find("data-manager").hidden) renderBackupCenter();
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
    if (trialEnd && lifecycle.trialStartsOn && dayOf(parseDate(trialEnd)) < dayOf(lifecycle.trialStartsOn)) throw new Error(t("试用结束日不能早于试用开始日。"));
    if (startsOn && lifecycle.endsOn && dayOf(lifecycle.endsOn) < dayOf(parseDate(startsOn))) throw new Error(t("权益结束日不能早于订阅开始日。"));
    if (lifecycle.resumesOn && (!lifecycle.pausedOn && values.get("status") !== "paused"
      || lifecycle.pausedOn && dayOf(lifecycle.resumesOn) <= dayOf(lifecycle.pausedOn))) {
      throw new Error(t("服务恢复日须晚于暂停日。"));
    }
    return lifecycle;
  }

  function updateSubscriptionPlan() {
    const renewal = recordInput("renewalDate");
    const trial = recordInput("trialEndDate");
    const start = recordInput("startsOn");
    const cycle = recordInput("cycle").value;
    const status = recordInput("status").value;
    find("align-trial-charge").hidden = !trial.value || !trial.validity.valid || trial.value === renewal.value;
    find("complete-one-time").hidden = cycle !== "once" || status !== "active";

    let message = t("填写首个扣费日后查看预计扣费。");
    if (status === "cancelled" || status === "completed") message = t("当前状态不安排扣费。");
    else if (renewal.value && renewal.validity.valid) {
      try {
        const lifecycle = lifecycleFrom(new FormData(subscriptionForm));
        const record = { id: editingRecord?.id, renewalDate: parseDate(renewal.value), cycle, status, lifecycle,
          startsOn: start.value ? parseDate(start.value) : null, trialEndDate: trial.value ? parseDate(trial.value) : null };
        const date = nextCharge(record, today, reviewIndex);
        if (date === null) message = t("日期范围内没有下次预计扣费。");
        else message = `${date < today ? t("计划扣费已逾期") : t("下次预计扣费")} · ${calendarDateLabel(date)}`;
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
    return copyDraft || editorValues() !== editorBaseline || JSON.stringify([recordAppearance, originalCardTheme]) !== recordAppearanceBaseline;
  }

  function paymentHasChanges() {
    return JSON.stringify([...new FormData(paymentForm)]) !== paymentBaseline;
  }

  function budgetHasChanges() {
    return JSON.stringify([...new FormData(budgetForm)]) !== budgetBaseline;
  }

  function canCloseDialog(dialog) {
    if (busy) return false;
    if (dialog === budgetDialog) return !budgetHasChanges() || window.confirm(t("放弃尚未保存的预算更改？"));
    if (dialog === paymentDialog) return !paymentHasChanges() || window.confirm(t("放弃尚未保存的付款记录更改？"));
    if (dialog === billingDialog) {
      return JSON.stringify([...new FormData(billingForm)]) === billingBaseline || window.confirm(t("放弃尚未保存的账单跟进？"));
    }
    if (dialog !== subscriptionDialog || !editorHasChanges()) return true;
    return window.confirm(t("放弃尚未保存的订阅更改？"));
  }

  function openRecord(record = null, renewalDay = today) {
    if (storage !== "ready" || busy) return;
    editingRecord = record;
    originalManagementURL = record?.managementURL ?? null;
    originalCardTheme = record?.cardTheme ?? null;
    recordAppearance = record?.appearance ? { ...record.appearance } : null;
    recordAppearanceBaseline = JSON.stringify([recordAppearance, originalCardTheme]);
    copyDraft = false;
    const life = record?.lifecycle || {};
    const values = record ? {
      ...record,
      amount: editableAmount(record.amount),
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
    find("editor-title").textContent = record ? t("编辑订阅") : t("添加订阅");
    find("delete-subscription").hidden = !record;
    find("copy-subscription").hidden = !record;
    formError("subscription-error", "");
    updateManagementLink();
    updateSubscriptionPlan();
    updateEditorArtworkLabel();
    editorBaseline = editorValues();
    subscriptionDialog.showModal();
  }

  function openBudget(currency = null) {
    if (storage !== "ready" || busy) return;
    editingBudget = currency ? { currency, amount: snapshot.budgets[currency] } : null;
    budgetInput("currencyCode").value = currency || "CNY";
    budgetInput("currencyCode").readOnly = Boolean(currency);
    budgetInput("amount").value = currency ? editableAmount(snapshot.budgets[currency]) : "";
    budgetBaseline = JSON.stringify([...new FormData(budgetForm)]);
    find("budget-editor-title").textContent = currency ? t("编辑预算") : t("添加预算");
    find("delete-budget").hidden = !currency;
    formError("budget-error", "");
    budgetDialog.showModal();
    if (currency) budgetInput("amount").focus();
  }

  function openPayment(payment = null, subscription = paymentScope, bill = null, date = today) {
    if (busy || storage !== "ready") return;
    const choices = paymentSubscriptions();
    if (!choices.size) return;
    const source = document.activeElement;
    paymentFocus = source && { source, list: source.closest("#calendar-events, #calendar-agenda, #payment-list"), id: source.dataset.paymentId };
    editingPayment = payment;
    const select = paymentInput("subscriptionID");
    const options = [...choices].sort(([, left], [, right]) => uiCompare(left.name, right.name));
    select.replaceChildren(new Option(t("请选择订阅"), ""), ...options.map(([key, record]) => new Option(
      `${record.name}${record.removed ? t("（历史订阅）") : record.archived ? t("（已归档）") : ""}`, key,
    )));
    const requested = payment?.subscriptionID || subscription || "";
    const key = requested.toLowerCase();
    select.value = choices.has(key) ? key : options.length === 1 ? options[0][0] : "";
    const record = choices.get(select.value);
    paymentInput("kind").value = payment?.kind || "paid";
    paymentInput("date").max = dateString(today);
    paymentInput("date").value = dateString(payment ? serialDay(payment.date) : date);
    paymentInput("amount").value = payment ? editableAmount(payment.amount) : "";
    paymentInput("currencyCode").value = payment?.currencyCode || bill?.currency || record?.currencyCode || "";
    paymentInput("billingDate").value = payment?.billingDate ? dateString(dayOf(payment.billingDate)) : bill ? dateString(bill.date) : "";
    paymentInput("paymentMethod").value = payment ? payment.paymentMethod || "" : record?.paymentMethod || "";
    paymentBaseline = JSON.stringify([...new FormData(paymentForm)]);
    find("payment-editor-title").textContent = payment ? t("编辑付款记录") : t("记录付款或退款");
    find("delete-payment").hidden = !payment;
    formError("payment-error", "");
    paymentDialog.showModal();
    (select.value ? paymentInput("amount") : select).focus();
  }

  function restorePaymentFocus() {
    if (!paymentFocus) return;
    const { source, list, id } = paymentFocus;
    paymentFocus = null;
    if (source.isConnected && !source.matches(":disabled") && !source.closest("[hidden]")) {
      source.focus({ preventScroll: true });
      return;
    }
    const updatedRow = id && list?.querySelector(`[data-payment-id="${CSS.escape(id)}"]`);
    if (updatedRow && !updatedRow.disabled && !updatedRow.closest("[hidden]")) updatedRow.focus({ preventScroll: true });
    else if (!find("calendar").hidden) find(find("calendar-payment-add").disabled ? "calendar-title" : "calendar-payment-add").focus({ preventScroll: true });
    else if (!find("payments").hidden) find(find("payment-add").disabled ? "payments-title" : "payment-add").focus({ preventScroll: true });
  }

  function openBilling(record, date) {
    if (busy || storage !== "ready") return;
    const bill = billAt(record, date);
    const review = bill.review;
    editingBill = { record, date, bill, review };
    const title = find("billing-editor-title");
    title.textContent = t("{name} · 账单跟进", { name: record.name });
    const summary = find("billing-summary");
    summary.replaceChildren(metric(t("账单日"), calendarDateLabel(date)), metric(t("计划金额"), money(units(bill.amount), bill.currency)),
      metric(t("账单状态"), bill.label), metric(t("已记录付款"), money(bill.paid, bill.currency)), metric(t("已记录退款"), money(bill.refunded, bill.currency)));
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
      throw new Error(t("此订阅已在其他窗口修改或删除。请关闭编辑框后重新打开记录。"));
    }
  }

  function ensureBudgetUnchanged() {
    if (editingBudget && snapshot.budgets[editingBudget.currency] !== editingBudget.amount) {
      throw new Error(t("此预算已在其他窗口修改或删除。请关闭编辑框后重新打开预算。"));
    }
  }

  function ensurePaymentUnchanged() {
    if (editingPayment && JSON.stringify(snapshot.payments.find(payment => payment.id === editingPayment.id)) !== JSON.stringify(editingPayment)) {
      throw new Error(t("此付款记录已在其他窗口修改或删除。请关闭编辑框后重新打开记录。"));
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
    if (exceedsTextLimit(value, 100)) throw new Error(t("{label}最多 100 个字符。", { label: label }));
    if (isPaymentMethod && /\p{Decimal_Number}{12}/u.test(value.replace(/[\p{White_Space}\p{Dash_Punctuation}]/gu, ""))) {
      throw new Error(t("支付方式请填写别名，例如“工资卡”。"));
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
      if (!name) throw new Error(t("请输入订阅名称。"));
      if (exceedsTextLimit(name, 100)) throw new Error(t("订阅名称最多 100 个字符。"));
      if (exceedsTextLimit(notes, 2000)) throw new Error(t("备注最多 2,000 个字符。"));
      if (managementAddress && !managementURL) throw new Error(t("请输入有效的 HTTP 或 HTTPS 管理网址。"));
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
      if (originalCardTheme) record.cardTheme = originalCardTheme;
      if (recordAppearance) record.appearance = recordAppearance;
      const plan = optionalLabel(values.get("planName"), t("方案名称"));
      const method = optionalLabel(values.get("paymentMethod"), t("支付方式别名"), true);
      if (plan) record.planName = plan;
      if (method) record.paymentMethod = method;
      if (values.get("startsOn")) record.startsOn = parseDate(values.get("startsOn"));
      record.lifecycle = lifecycleFrom(values);
      if (editingRecord?.autoRenew != null) record.autoRenew = editingRecord.autoRenew;
      const duplicate = findDuplicate(record, snapshot.subscriptions);
      if (duplicate && !window.confirm(t("已有同名、同币种订阅「{name}」（{currencyCode}）。仍要保存？", { name: duplicate.name, currencyCode: duplicate.currencyCode }))) return;
      const subscriptions = editingRecord ? snapshot.subscriptions.map(item => item.id === record.id ? record : item)
        : [...snapshot.subscriptions, record];
      const changeReason = values.get("changeReason").trim();
      if (exceedsTextLimit(changeReason, 500)) throw new Error(t("变更原因最多 500 个字符。"));
      const showNewCard = !editingRecord && !find("deck").hidden;
      const next = { ...snapshot, subscriptions };
      if (changeReason) next.changeReason = changeReason;
      await saveLedger(next, () => {
        if (showNewCard) {
          showArchived = false;
          selectedDeckCard = record.id;
          if (!subduedCardMotion()) arrivingDeckCard = record.id;
          find("deck-archive-toggle").setAttribute("aria-pressed", "false");
          deckSearch.value = "";
        }
      });
      subscriptionDialog.close();
      if (showNewCard) revealInsertedCard(record.id);
      notify(t("订阅已保存。"));
    }, message => formError("subscription-error", message));
  });

  find("delete-subscription").addEventListener("click", () => {
    if (editingRecord) void deleteDeckCard(editingRecord, true);
  });

  find("copy-subscription").addEventListener("click", () => {
    if (!editingRecord || busy) return;
    editingRecord = null;
    copyDraft = true;
    find("editor-title").textContent = t("复制订阅");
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
      if (!editingBudget && Object.hasOwn(snapshot.budgets, currency)) throw new Error(t("该币种已有预算，请编辑现有预算。"));
      await saveLedger({ ...snapshot, budgets: { ...snapshot.budgets, [currency]: readAmount(amount) } });
      budgetDialog.close();
      notify(t("预算已保存。"));
    }, message => formError("budget-error", message));
  });

  find("delete-budget").addEventListener("click", () => {
    if (!editingBudget || !window.confirm(t("删除 {currency} 预算？", { currency: editingBudget.currency }))) return;
    operation(async () => {
      ensureBudgetUnchanged();
      const budgets = { ...snapshot.budgets };
      delete budgets[editingBudget.currency];
      await saveLedger({ ...snapshot, budgets });
      budgetDialog.close();
      notify(t("预算已删除。"));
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
      if (!record) throw new Error(t("请选择关联订阅。"));
      const date = parseDate(values.get("date"));
      if (serialDay(date) > today) throw new Error(t("付款日期不能晚于今天。"));
      const sameSubscription = editingPayment?.subscriptionID.toLowerCase() === record.id.toLowerCase();
      const payment = {
        id: editingPayment?.id || uniqueID(), subscriptionID: sameSubscription ? editingPayment.subscriptionID : record.id,
        subscriptionName: sameSubscription ? editingPayment.subscriptionName : record.name,
        kind: values.get("kind"), date, amount: readAmount(values.get("amount")),
        currencyCode: values.get("currencyCode").trim().toUpperCase(),
      };
      const method = optionalLabel(values.get("paymentMethod"), t("支付方式别名"), true);
      if (method) payment.paymentMethod = method;
      if (values.get("billingDate")) payment.billingDate = parseDate(values.get("billingDate"));
      if (!editingPayment && snapshot.payments.some(existing => existing.subscriptionID.toLowerCase() === payment.subscriptionID.toLowerCase()
        && dayOf(existing.date) === dayOf(payment.date) && dayOf(existing.billingDate) === dayOf(payment.billingDate)
        && existing.kind === payment.kind && existing.currencyCode === payment.currencyCode && existing.amount === payment.amount)
        && !window.confirm(t("已有相同日期和金额的付款记录。仍要保存这笔交易？"))) return;
      const payments = editingPayment ? snapshot.payments.map(entry => entry.id === payment.id ? payment : entry) : [...snapshot.payments, payment];
      await saveLedger({ ...snapshot, payments }, () => {
        if (!find("calendar").hidden) calendarDay = serialDay(date);
      });
      paymentDialog.close();
      notify(t("付款记录已保存。"));
    }, message => formError("payment-error", message));
  });

  find("delete-payment").addEventListener("click", () => {
    if (!editingPayment || !window.confirm(t("删除这笔付款或退款记录？"))) return;
    operation(async () => {
      ensurePaymentUnchanged();
      await saveLedger({ ...snapshot, payments: snapshot.payments.filter(payment => payment.id !== editingPayment.id) });
      paymentDialog.close();
      notify(t("付款记录已删除。"));
    }, message => formError("payment-error", message));
  });

  function ensureBillUnchanged() {
    const { record, date, review } = editingBill;
    const current = reviewIndex.get(billKey(record.id, date));
    const owner = snapshot.subscriptions.find(entry => entry.id === record.id);
    if (JSON.stringify(current) !== JSON.stringify(review) || !owner || (!review && JSON.stringify(owner) !== JSON.stringify(record))) {
      throw new Error(t("订阅或账单跟进已更新。请关闭后重新打开账单。"));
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
      if (!Object.hasOwn(billingStates, state)) throw new Error(t("请选择账单跟进状态。"));
      const entry = { subscriptionID: record.id, date: dateParts(date), amount: bill.amount, currencyCode: bill.currency, state };
      for (const field of ["retryOn", "graceEndsOn"]) {
        if (!values.get(field)) continue;
        entry[field] = parseDate(values.get(field));
        if (dayOf(entry[field]) < date) throw new Error(t("重试和宽限日期不能早于账单日。"));
      }
      const note = values.get("note").trim();
      if (exceedsTextLimit(note, 2000)) throw new Error(t("跟进备注最多 2,000 个字符。"));
      if (note) entry.note = note;
      const key = billKey(record.id, date);
      const billingReviews = snapshot.billingReviews.filter(item => billKey(item.subscriptionID, dayOf(item.date)) !== key);
      await saveLedger({ ...snapshot, billingReviews: [...billingReviews, entry] });
      billingDialog.close();
      notify(t("账单跟进已保存。"));
    }, message => formError("billing-error", message));
  });

  find("delete-billing-review").addEventListener("click", () => {
    if (!editingBill?.review || !window.confirm(t("清除这笔账单的手动跟进状态？"))) return;
    operation(async () => {
      ensureBillUnchanged();
      const key = billKey(editingBill.record.id, editingBill.date);
      const billingReviews = snapshot.billingReviews.filter(item => billKey(item.subscriptionID, dayOf(item.date)) !== key);
      await saveLedger({ ...snapshot, billingReviews });
      billingDialog.close();
      notify(t("已清除账单跟进。"));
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
      if (!revision) throw new Error(t("请先重新读取账本。"));
      const encryptedExtension = file.name.toLowerCase().endsWith(".subledger");
      if (file.size > 46 * 1024 * 1024) {
        throw new Error(t("备份不能超过 {limit} MB。", { limit: encryptedExtension ? 46 : 32 }));
      }
      const body = await file.arrayBuffer();
      let backup;
      try {
        backup = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body));
      } catch {
        if (encryptedExtension) throw new Error(t("无法读取这个加密备份。"));
      }
      if (backup?.format === "subledger-encrypted-backup") {
        lockedBackup = { envelope: backup, revision, name: file.name };
        openBackupPassword(true);
      } else {
        if (file.size > 32 * 1024 * 1024) throw new Error(t("备份不能超过 {limit} MB。", { limit: 32 }));
        await previewRestore(body, file.name, revision, { backup });
      }
    }, message => notify(message, true));
  });

  find("encrypt-backup").addEventListener("click", () => {
    lockedBackup = null;
    openBackupPassword(false);
  });
  backupPasswordForm.addEventListener("submit", event => {
    event.preventDefault();
    const values = new FormData(backupPasswordForm);
    const password = values.get("password");
    const importing = lockedBackup;
    if (!importing && password !== values.get("confirmation")) {
      formError("backup-password-error", t("两次输入的密码不一致。"));
      return;
    }
    operation(async () => {
      formError("backup-password-error", "");
      const body = importing ? { password, envelope: importing.envelope } : { password };
      const response = await api(importing ? "backup/unlock" : "backup/encrypted", {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
      });
      if (importing) await previewRestore(await response.arrayBuffer(), importing.name, importing.revision, { afterPreview: () => backupPasswordDialog.close() });
      else {
        saveBlob(await response.blob(), "SubLedger-encrypted-backup.subledger");
        backupPasswordDialog.close();
        notify(t("加密备份已导出。"));
      }
    }, message => formError("backup-password-error", message));
  });
  backupPasswordDialog.addEventListener("close", () => {
    backupPasswordForm.reset();
    lockedBackup = null;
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
      notify(t("备份已恢复。"));
    }, (message, error) => {
      if (error.status === 409 || error.status === 412) {
        pendingBackup = null;
        formError("restore-error", t("账本状态已更新。请关闭预览并重新选择备份。"));
      } else {
        formError("restore-error", message);
      }
    });
  });
  restoreDialog.addEventListener("close", () => { pendingBackup = null; });

  for (const undo of all("[data-undo-backup]")) undo.addEventListener("click", () => {
    if (busy || storage !== "ready" || !undoAvailable || !etag) return;
    if (!window.confirm(t("撤销最近一次备份恢复，并恢复导入前的本机账本？"))) return;
    operation(async () => {
      await acceptLedger(await api("backup/rollback", {
        method: "POST", headers: { "If-Match": etag },
      }));
      notify(t("已恢复导入前的账本。"));
    }, message => notify(message, true));
  });

  function populateLocalizedOptions() {
    const horizon = forecastHorizon.value || "30";
    forecastHorizon.replaceChildren(...forecastHorizons.map(days => new Option(t("{days} 天", { days }), String(days))));
    forecastHorizon.value = horizon;
    optionList(find("status-filter"), statuses, t("全部状态"));
    optionList(find("category-filter"), categories, t("全部分类"));
    optionList(find("cycle-filter"), cycles, t("全部周期"));
    updateCurrencyOptions(currencyFilter);
    updateCurrencyOptions(calendarCurrency);
    optionList(recordInput("status"), statuses);
    optionList(recordInput("category"), categories);
    optionList(recordInput("cycle"), cycles);
    optionList(recordInput("renewalMode"), renewalModes);
    optionList(recordInput("entitlement"), entitlements, t("未填写"));
    optionList(recordInput("verification"), verifications, t("未填写"));
    optionList(billingInput("state"), billingStates, t("请选择状态"));
    optionList(preset, Object.fromEntries(Object.keys(servicePresets).map(name => [name, name])), t("自行填写"));
  }

  populateLocalizedOptions();
  forecastHorizon.addEventListener("change", renderForecast);
  categoryCurrency.addEventListener("change", renderCategorySpending);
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
  deckSearchToggle.addEventListener("click", () => toggleDeckSearch(true));
  find("deck-search-close").addEventListener("click", () => toggleDeckSearch(false));
  deckSearchClear.addEventListener("click", () => {
    deckSearch.value = "";
    deckSearch.dispatchEvent(new Event("input"));
    deckSearch.focus({ preventScroll: true });
  });
  for (const field of [deckSearch, deckSort]) field.addEventListener("input", () => {
    if (field === deckSearch) deckSearchClear.hidden = !deckSearch.value;
    if (deckGesture) releaseDeckGesture(deckGesture, true);
    const before = deckPositions();
    renderDeck();
    animateDeck(before, { duration: 245 });
  });
  deckSearchRow.addEventListener("keydown", event => {
    if (event.key === "Escape" && !event.isComposing) {
      event.preventDefault();
      toggleDeckSearch(false);
    }
  });
  for (const type of ["pointerdown", "focusin"]) document.addEventListener(type, event => {
    if (deckViewMenu.open && !deckViewMenu.contains(event.target)) deckViewMenu.open = false;
  });
  document.addEventListener("keydown", event => {
    if (event.defaultPrevented || event.isComposing || event.shiftKey || event.altKey || (!event.ctrlKey && !event.metaKey) || event.key.toLowerCase() !== "f") return;
    if (!deckQuery.getClientRects().length || document.querySelector("dialog[open]")) return;
    event.preventDefault();
    toggleDeckSearch(true, { reveal: true });
  });
  find("refresh-actions").addEventListener("click", () => operation(async () => {
    await refresh();
  }, error => notify(error, true)));
  find("action-filter").addEventListener("change", () => {
    renderActionCenter();
    updateOperationControls();
  });
  find("action-rules").addEventListener("input", () => { rulesDirty = true; });
  find("action-rules").addEventListener("submit", event => {
    event.preventDefault();
    if (!actionCenter) return;
    const values = new FormData(event.target);
    const enabled = new Set(values.getAll("enabledKinds"));
    const settings = { ...actionCenter.settings, disabledKinds: Object.keys(actionKinds).filter(kind => !enabled.has(kind)),
      trialLeadDays: Number(values.get("trialLeadDays")), billLookbackDays: Number(values.get("billLookbackDays")) };
    submitActionSettings(settings, t("本地规则已保存。"));
  });
  find("bill-ledger-filter").addEventListener("change", () => {
    renderBillLedger();
    updateOperationControls();
  });
  find("bill-ledger-range").addEventListener("submit", event => {
    event.preventDefault();
    billRange = Object.fromEntries([["from", find("bill-ledger-from").value], ["through", find("bill-ledger-through").value]].filter(([, value]) => value));
    if (!Object.keys(billRange).length) billRange = null;
    void loadBillLedger();
  });
  find("bill-ledger-range").addEventListener("reset", () => { billRange = null; void loadBillLedger(); });
  find("backup-settings-form").addEventListener("input", () => { backupSettingsDirty = true; });
  find("backup-settings-form").addEventListener("submit", event => {
    event.preventDefault();
    const settings = { enabled: find("backup-auto-enabled").checked, retention: Number(find("backup-retention").value) };
    if (backupCenter?.entries.length > settings.retention && !window.confirm(t("更早的本机备份将被清除。"))) return;
    writeBackupCenter("settings", settings, t("备份设置已保存。"));
  });
  find("create-local-backup").addEventListener("click", () => writeBackupCenter("checkpoint", null, t("本机备份已创建。")));
  find("check-integrity").addEventListener("click", () => operation(async () => {
    await loadBackupCenter();
    find("integrity-result").focus({ preventScroll: true });
  }, error => notify(error, true)));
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
  find("calendar-payment-add").addEventListener("click", () => openPayment(null, null, null, calendarDay));
  for (const button of all("[data-close]")) button.addEventListener("click", () => {
    const dialog = find(button.dataset.close);
    if (canCloseDialog(dialog)) dialog.close();
  });
  for (const dialog of [subscriptionDialog, paymentDialog, billingDialog, budgetDialog, restoreDialog, backupPasswordDialog, appearanceDialog]) dialog.addEventListener("cancel", event => {
    if (!canCloseDialog(dialog)) event.preventDefault();
  });
  window.addEventListener("beforeunload", event => {
    const draft = (subscriptionDialog.open && (busy || editorHasChanges())) || (paymentDialog.open && (busy || paymentHasChanges()))
      || (budgetDialog.open && (busy || budgetHasChanges()))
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
  paymentDialog.addEventListener("close", restorePaymentFocus);
  const languageSelector = find("app-language");
  for (const [code, name] of Object.entries(ui?.languages || {})) {
    const option = new Option(name, code);
    option.lang = code;
    languageSelector.append(option);
  }
  languageSelector.addEventListener("change", () => updateDisplayPreference(languageSelector, "appLanguage", languageSelector.value));
  window.addEventListener("languagechange", () => {
    if (appLanguage === "system") void chooseLanguage("system", true);
  });
  const appearanceSelector = find("appearance-mode");
  appearanceSelector.addEventListener("change", () => updateDisplayPreference(appearanceSelector, "appearanceMode", appearanceSelector.value));
  systemAppearance.addEventListener("change", () => { if (appearanceMode === "system") displayAppAppearance(); });
  displayAppAppearance();
  find("home-preference").addEventListener("change", event => {
    updateDisplayPreference(event.target, "homeView", event.target.value, t("启动页面已更新。"));
  });
  for (const id of ["deck-density", "card-density-preference"]) find(id).addEventListener("change", event => {
    updateDisplayPreference(event.target, "cardDensity", event.target.value);
  });
  for (const control of all("[data-appearance-pref]")) control.addEventListener("change", () => {
    updateDisplayPreference(control, control.dataset.appearancePref, control.type === "checkbox" ? control.checked : control.value);
  });
  find("edit-card-appearance").addEventListener("click", () => openAppearance(editorArtworkRecord(), "editor"));
  find("default-card-appearance").addEventListener("click", () => openAppearance({
    id: "preview-default", name: t("订阅预览"), amount: 20, currencyCode: "CNY", cycle: "monthly", category: "productivity", status: "active",
    renewalDate: dateParts(Math.min(lastSupportedDay, today + 7)), appearance: { ...(cardPreferences.cardDefaultPreset ? { preset: cardPreferences.cardDefaultPreset } : {}) },
  }, "default"));
  find("appearance-group").addEventListener("change", () => { if (appearanceSession) renderAppearanceChoices(); });
  find("appearance-reset").addEventListener("click", () => {
    if (!appearanceSession) return;
    appearanceSession.draft = {};
    appearanceSession.legacyTheme = null;
    syncAppearanceEditor();
  });
  find("appearance-photo").addEventListener("change", onAppearanceImage);
  find("appearance-reset-image").addEventListener("click", () => revertCustomImage());
  find("appearance-remove-image").addEventListener("click", () => revertCustomImage(true));
  for (const field of all("[data-art-field]")) field.addEventListener("change", () => {
    if (!appearanceSession) return;
    if (field.dataset.artField === "textTone" && field.value === "auto") delete appearanceSession.draft.textTone;
    else appearanceSession.draft[field.dataset.artField] = field.value;
    updateAppearancePreview();
  });
  appearanceForm.addEventListener("submit", saveAppearance);
  appearanceDialog.addEventListener("close", () => {
    const session = appearanceSession;
    if (appearancePreviewEntry) {
      artworkVisibility?.unobserve(appearancePreviewEntry.card);
      window.CardAppearance?.dispose(appearancePreviewEntry.card);
    }
    find("appearance-preview").replaceChildren();
    appearanceSession = null;
    appearancePreviewEntry = null;
    appearanceImporting = false;
    updateControls();
    if (session?.scope === "default" && !find("settings").hidden) find("default-card-appearance").focus();
    else if (session?.scope === "card" && session.record.id === selectedDeckCard && !find("deck").hidden) {
      find("deck-action-menu")?.querySelector("summary")?.focus();
    }
  });
  find("deck-undo-delete").addEventListener("click", undoCardDeletion);
  find("deck-undo-close").addEventListener("click", hideDeleteUndo);
  undoDeleteToast.addEventListener("focusin", () => window.clearTimeout(undoDeleteTimer));
  undoDeleteToast.addEventListener("focusout", () => {
    if (undoDeletedCard) scheduleDeleteUndoTimeout();
  });
  find("card-sounds-pref").hidden = !(window.AudioContext || window.webkitAudioContext);
  find("card-haptics-pref").hidden = typeof navigator.vibrate !== "function" || !window.matchMedia("(any-pointer: coarse)").matches;
  navigator.getBattery?.().then(battery => {
    find("card-low-power-pref").hidden = false;
    const syncPower = () => {
      lowBattery = !battery.charging && battery.level <= .2;
      if (subduedCardMotion()) {
        finishDeckEffect();
        finishDeckTransition();
      }
      refreshArtwork();
    };
    syncPower();
    battery.addEventListener("levelchange", syncPower);
    battery.addEventListener("chargingchange", syncPower);
  }, () => {});
  initialiseAppearanceFields();
  displayCardPreferences();
  find("add-budget").addEventListener("click", () => openBudget());
  find("notice-close").addEventListener("click", () => notify(""));
  for (const button of all("[data-import-backup]")) button.addEventListener("click", () => find("backup-file").click());
  find("download-diagnostics").addEventListener("click", () => operation(
    () => download("diagnostics", "SubLedger-diagnostics.json"), message => notify(message, true),
  ));
  find("download-original").addEventListener("click", () => operation(
    () => download("recovery/raw", "SubLedger-unreadable-ledger.json", true), message => notify(message, true),
  ));
  find("refresh-ledger").addEventListener("click", () => operation(async () => {
    await Promise.all([refresh(true), loadStatus()]);
    if (storage === "ready") notify(t("已重新读取账本。"));
  }, message => notify(message, true)));
  find("quit").addEventListener("click", () => {
    if (!window.confirm(t("退出本机订阅账本？"))) return;
    operation(async () => {
      await api("quit", { method: "POST" });
      storage = "closed";
      snapshot = empty;
      etag = null;
      render();
      notify(t("订阅账本已退出，可以关闭此窗口。"));
    }, message => notify(message, true));
  });

  function refreshDate() {
    const fresh = todaySerial();
    if (today === fresh) return;
    today = fresh;
    render();
    void loadActionCenter();
    if (!find("bills").hidden) void loadBillLedger();
    if (subscriptionDialog.open) updateSubscriptionPlan();
    if (paymentDialog.open) paymentInput("date").max = dateString(today);
  }

  window.setInterval(refreshDate, 30000);
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) {
      if (deckGesture) releaseDeckGesture(deckGesture, true);
      finishDeckTransition();
    }
    refreshArtwork();
    if (!document.hidden) refreshDate();
  });
  updateControls();
  render();
  Promise.all([refresh(), loadStatus(), loadCurrencies(), loadDisplayPreferences()]);
}
