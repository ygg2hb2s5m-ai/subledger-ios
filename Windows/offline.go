package main

import (
	"errors"
	"fmt"
	"reflect"
	"slices"
	"strings"
	"time"
)

const recentlyDeletedDays = 30

type DeletedSubscription struct {
	Subscription Subscription `json:"subscription"`
	DeletedOn    string       `json:"deletedOn"`
}

func parseCivilDate(text string) (BillingDay, error) {
	day, err := time.Parse(time.DateOnly, text)
	if err != nil || day.Year() == 0 || day.Format(time.DateOnly) != text {
		return BillingDay{}, errors.New("请选择有效的日期。")
	}
	return billingDay(day), nil
}

func validateDeleted(items []DeletedSubscription, live map[string]struct{}) error {
	seen := make(map[string]bool, len(items))
	for _, item := range items {
		if err := item.Subscription.validate(); err != nil {
			return err
		}
		if _, err := parseCivilDate(item.DeletedOn); err != nil {
			return err
		}
		key := strings.ToLower(item.Subscription.ID)
		_, exists := live[key]
		if exists || seen[key] {
			return errors.New("最近删除记录含有重复的订阅编号。")
		}
		seen[key] = true
	}
	return nil
}

func deletedStillRestorable(item DeletedSubscription, today BillingDay) bool {
	deleted, err := parseCivilDate(item.DeletedOn)
	return err == nil && today.utcDate().Before(deleted.utcDate().AddDate(0, 0, recentlyDeletedDays))
}

func reconcileDeleted(previous, updated Ledger, today BillingDay) []DeletedSubscription {
	live := make(map[string]bool, len(updated.Subscriptions))
	for _, entry := range updated.Subscriptions {
		live[strings.ToLower(entry.ID)] = true
	}
	var deleted []DeletedSubscription
	for _, item := range previous.RecentlyDeleted {
		id := strings.ToLower(item.Subscription.ID)
		if !live[id] && id != updated.purgeDeletedID && deletedStillRestorable(item, today) {
			deleted = append(deleted, item)
		}
	}
	for _, entry := range previous.Subscriptions {
		if !live[strings.ToLower(entry.ID)] {
			deleted = append(deleted, DeletedSubscription{Subscription: entry, DeletedOn: today.String()})
		}
	}
	return deleted
}

func subscriptionChangeKinds(before, after Subscription) []string {
	before = before.withoutTracking()
	after = after.withoutTracking()
	kinds := make([]string, 0, 5)
	if before.Amount != after.Amount || before.CurrencyCode != after.CurrencyCode {
		kinds = append(kinds, "priceChanged")
		before.Amount, before.CurrencyCode = after.Amount, after.CurrencyCode
	}
	if !reflect.DeepEqual(before.PlanName, after.PlanName) || before.Cycle != after.Cycle {
		kinds = append(kinds, "planChanged")
		before.PlanName, before.Cycle = after.PlanName, after.Cycle
	}
	if !reflect.DeepEqual(before.PaymentMethod, after.PaymentMethod) {
		kinds = append(kinds, "paymentMethodChanged")
		before.PaymentMethod = after.PaymentMethod
	}
	left, right := SubscriptionLifecycle{}, SubscriptionLifecycle{}
	if before.Lifecycle != nil {
		left = *before.Lifecycle
	}
	if after.Lifecycle != nil {
		right = *after.Lifecycle
	}
	if !reflect.DeepEqual(before.AutoRenew, after.AutoRenew) || !reflect.DeepEqual(left.RenewalMode, right.RenewalMode) ||
		!reflect.DeepEqual(before.ReminderDays, after.ReminderDays) || before.RenewalDate != after.RenewalDate {
		kinds = append(kinds, "renewalChanged")
		before.AutoRenew, before.ReminderDays, before.RenewalDate = after.AutoRenew, after.ReminderDays, after.RenewalDate
		left.RenewalMode = right.RenewalMode
	}
	if before.Status != after.Status || !reflect.DeepEqual(before.TrialEndDate, after.TrialEndDate) ||
		!reflect.DeepEqual(before.StartsOn, after.StartsOn) || !reflect.DeepEqual(left, right) {
		kinds = append(kinds, "lifecycleChanged")
		before.Status, before.TrialEndDate, before.StartsOn = after.Status, after.TrialEndDate, after.StartsOn
	}
	before.Lifecycle = after.Lifecycle
	if !reflect.DeepEqual(before, after) || len(kinds) == 0 {
		kinds = append(kinds, "edited")
	}
	return kinds
}

type ExpectedBill struct {
	ID               string `json:"id"`
	SubscriptionID   string `json:"subscriptionID"`
	SubscriptionName string `json:"subscriptionName"`
	Date             string `json:"date"`
	Amount           Amount `json:"amount"`
	CurrencyCode     string `json:"currencyCode"`
	State            string `json:"state"`
	Scheduled        bool   `json:"scheduled"`
	Excluded         bool   `json:"excluded"`
	day              BillingDay
	reviewed         bool
}

type billEvidence struct {
	paid, refunded Amount
	foundPayment   bool
}

func expectedBills(ledger Ledger, first, last, today BillingDay, includeOutstanding bool) []ExpectedBill {
	byID := make(map[string]Subscription, len(ledger.Subscriptions))
	reviews := make(map[string]BillingReview, len(ledger.BillingReviews))
	evidence := make(map[string]billEvidence, len(ledger.Payments))
	type candidate struct {
		record    Subscription
		day       BillingDay
		scheduled bool
	}
	candidates := make(map[string]candidate)
	for _, record := range ledger.Subscriptions {
		byID[strings.ToUpper(record.ID)] = record
		if !record.allowsForecast() {
			continue
		}
		for _, date := range record.projectedCharges(first.utcDate(), last.utcDate()) {
			day := billingDay(date)
			if record.billsDuringPause(day) {
				candidates[billKey(record.ID, day)] = candidate{record, day, true}
			}
		}
	}
	for _, review := range ledger.BillingReviews {
		id := billKey(review.SubscriptionID, review.Date)
		reviews[id] = review
		record, live := byID[strings.ToUpper(review.SubscriptionID)]
		within := review.Date.order() >= first.order() && review.Date.order() <= last.order()
		if live && (within || (includeOutstanding && review.Date.order() < first.order() && review.Date.order() <= today.order())) {
			if _, scheduled := candidates[id]; !scheduled {
				candidates[id] = candidate{record, review.Date, false}
			}
		}
	}
	for _, payment := range ledger.Payments {
		if payment.BillingDate == nil || payment.Date.order() > today.order() {
			continue
		}
		id := billKey(payment.SubscriptionID, *payment.BillingDate)
		item, found := candidates[id]
		if !found {
			continue
		}
		currency := item.record.CurrencyCode
		if review, exists := reviews[id]; exists {
			currency = review.CurrencyCode
		}
		if payment.CurrencyCode != currency {
			continue
		}
		total := evidence[id]
		if payment.Kind == PaymentPaid {
			total.paid += payment.Amount
			total.foundPayment = true
		} else {
			total.refunded += payment.Amount
		}
		evidence[id] = total
	}
	result := make([]ExpectedBill, 0, len(candidates))
	for id, item := range candidates {
		amount, currency := item.record.Amount, item.record.CurrencyCode
		review, hasReview := reviews[id]
		if hasReview {
			amount, currency = review.Amount, review.CurrencyCode
		}
		state := ledgerBillState(review.State, evidence[id], amount, item.day.order() > today.order())
		if item.day.order() < first.order() && !isOpenBillState(state) {
			continue
		}
		result = append(result, ExpectedBill{
			ID:             strings.ToUpper(item.record.ID) + "-" + item.day.String(),
			SubscriptionID: item.record.ID, SubscriptionName: item.record.Name, Date: item.day.String(), Amount: amount,
			CurrencyCode: currency, State: state, Scheduled: item.scheduled,
			Excluded: state == "skipped" || state == "voided", day: item.day, reviewed: hasReview,
		})
	}
	slices.SortFunc(result, func(a, b ExpectedBill) int {
		if a.day.order() != b.day.order() {
			return a.day.order() - b.day.order()
		}
		return strings.Compare(a.ID, b.ID)
	})
	return result
}

func ledgerBillState(review string, actual billEvidence, quote Amount, future bool) string {
	switch review {
	case "skipped", "voided", "disputed":
		return review
	case "refundPending":
		if actual.refunded == 0 {
			return review
		}
	}
	switch {
	case actual.refunded > 0 && actual.paid > 0:
		if actual.refunded >= actual.paid {
			return "refunded"
		}
		return "partiallyRefunded"
	case actual.refunded > 0:
		return "refundRecorded"
	case actual.foundPayment && actual.paid > 0 && actual.paid < quote:
		return "partiallyPaid"
	case actual.foundPayment && actual.paid >= quote:
		return "paid"
	case review == "retrying" || review == "failed":
		return review
	case future:
		return "notDue"
	default:
		return "unconfirmed"
	}
}

var localActionKinds = []string{"trialEnding", "billUnconfirmed", "paymentIssue", "budgetExceeded", "missingDetails", "backupIssue"}

type LocalActionDisposition struct {
	Status string `json:"status"`
	Date   string `json:"date"`
	Until  string `json:"until,omitempty"`
}

type LocalActionSettings struct {
	DisabledKinds    []string                          `json:"disabledKinds"`
	TrialLeadDays    *int                              `json:"trialLeadDays,omitempty"`
	BillLookbackDays *int                              `json:"billLookbackDays,omitempty"`
	Dispositions     map[string]LocalActionDisposition `json:"dispositions"`
}

func (settings LocalActionSettings) validate() error {
	if len(settings.DisabledKinds) > len(localActionKinds) || len(settings.Dispositions) > 10_000 {
		return errors.New("待办设置超出支持范围。")
	}
	unique := make(map[string]bool, len(settings.DisabledKinds))
	for _, kind := range settings.DisabledKinds {
		if !slices.Contains(localActionKinds, kind) || unique[kind] {
			return errors.New("待办规则类型无效或重复。")
		}
		unique[kind] = true
	}
	if settings.TrialLeadDays != nil && (*settings.TrialLeadDays < 1 || *settings.TrialLeadDays > 30) ||
		settings.BillLookbackDays != nil && (*settings.BillLookbackDays < 1 || *settings.BillLookbackDays > 180) {
		return errors.New("请选择支持的到期提醒和账单回看范围。")
	}
	for id, disposition := range settings.Dispositions {
		kind, key, found := strings.Cut(id, ":")
		_, invalidDate := parseCivilDate(disposition.Date)
		if !found || !slices.Contains(localActionKinds, kind) || strings.TrimSpace(key) == "" || len(id) > 160 ||
			strings.ContainsAny(id, "\r\n\t") || invalidDate != nil ||
			!slices.Contains([]string{"handled", "ignored", "snoozed"}, disposition.Status) {
			return errors.New("待办处理记录无效。")
		}
		if disposition.Status == "snoozed" {
			if _, err := parseCivilDate(disposition.Until); err != nil || disposition.Until <= disposition.Date {
				return errors.New("请选择晚于今天的稍后处理日期。")
			}
		} else if disposition.Until != "" {
			return errors.New("只有稍后处理的待办可以设置日期。")
		}
	}
	return nil
}

func normalizedActionSettings(pointer *LocalActionSettings) LocalActionSettings {
	settings := LocalActionSettings{}
	if pointer != nil {
		settings = *pointer
	}
	if settings.TrialLeadDays == nil {
		v := 7
		settings.TrialLeadDays = &v
	}
	if settings.BillLookbackDays == nil {
		v := 30
		settings.BillLookbackDays = &v
	}
	if settings.DisabledKinds == nil {
		settings.DisabledKinds = []string{}
	}
	if settings.Dispositions == nil {
		settings.Dispositions = map[string]LocalActionDisposition{}
	}
	return settings
}

type LocalActionItem struct {
	ID             string `json:"id"`
	Kind           string `json:"kind"`
	Title          string `json:"title"`
	Detail         string `json:"detail"`
	Date           string `json:"date,omitempty"`
	SubscriptionID string `json:"subscriptionID,omitempty"`
	CurrencyCode   string `json:"currencyCode,omitempty"`
	BillingDate    string `json:"billingDate,omitempty"`
	Priority       string `json:"priority"`
}

type LocalActionSummary struct {
	Items            []LocalActionItem   `json:"items"`
	Pending          int                 `json:"pending"`
	Upcoming         int                 `json:"upcoming"`
	HandledThisMonth int                 `json:"handledThisMonth"`
	Settings         LocalActionSettings `json:"settings"`
}

func paymentIssueState(state string) bool {
	return slices.Contains([]string{"failed", "retrying", "disputed", "refundPending"}, state)
}

func isOpenBillState(state string) bool {
	return state == "unconfirmed" || state == "partiallyPaid" || paymentIssueState(state)
}

func actionBillStateTitle(state string) string {
	switch state {
	case "partiallyPaid":
		return "部分支付"
	case "failed":
		return "扣款失败"
	case "retrying":
		return "重新扣款中"
	case "disputed":
		return "存在争议"
	case "refundPending":
		return "退款处理中"
	default:
		return "待确认"
	}
}

func missingActionDetails(record Subscription, today BillingDay) bool {
	if record.Archived || record.Cycle == "once" || strings.TrimSpace(record.ManagementURL) != "" ||
		record.Status == "cancelled" || record.Status == "completed" || record.servicePausedOn(today) {
		return false
	}
	trialStart := record.StartsOn
	if life := record.Lifecycle; life != nil {
		if life.isExpired() || life.TerminatedOn != nil && life.TerminatedOn.order() <= today.order() {
			return false
		}
		if life.RenewalMode != nil && *life.RenewalMode != "unknown" || life.RenewalMode == nil && record.AutoRenew != nil {
			return false
		}
		if life.TrialStartsOn != nil {
			trialStart = life.TrialStartsOn
		}
	} else if record.AutoRenew != nil {
		return false
	}
	inTrial := record.TrialEndDate != nil && record.TrialEndDate.order() >= today.order() &&
		(trialStart == nil || trialStart.order() <= today.order())
	return record.StartsOn == nil || record.StartsOn.order() <= today.order() || inTrial
}

func computeActions(ledger Ledger, today BillingDay, backupIssue string) LocalActionSummary {
	currentDate := today.String()
	month := currentDate[:7]
	settings := normalizedActionSettings(ledger.ActionCenter)
	result := LocalActionSummary{Items: []LocalActionItem{}, Settings: settings}
	for _, disposition := range settings.Dispositions {
		if disposition.Status == "handled" && strings.HasPrefix(disposition.Date, month+"-") && disposition.Date <= currentDate {
			result.HandledThisMonth++
		}
	}
	enabled := func(kind string) bool { return !slices.Contains(settings.DisabledKinds, kind) }
	seen := make(map[string]struct{})
	add := func(item LocalActionItem) {
		if !enabled(item.Kind) {
			return
		}
		if _, duplicate := seen[item.ID]; duplicate {
			return
		}
		seen[item.ID] = struct{}{}
		if prior, found := settings.Dispositions[item.ID]; found &&
			prior.Date <= currentDate && (prior.Status != "snoozed" || prior.Until > currentDate) {
			return
		}
		if item.Kind == "backupIssue" {
			for id, prior := range settings.Dispositions {
				if strings.HasPrefix(id, "backupIssue:") && prior.Status == "snoozed" &&
					prior.Date <= currentDate && prior.Until > currentDate {
					return
				}
			}
		}
		if item.Priority == "" {
			item.Priority = "normal"
		}
		result.Items = append(result.Items, item)
		if item.Date != "" && item.Date > currentDate {
			result.Upcoming++
		} else {
			result.Pending++
		}
	}
	day := today.utcDate()
	if backupIssue != "" {
		add(LocalActionItem{ID: "backupIssue:" + currentDate, Kind: "backupIssue", Title: "检查本地备份", Detail: backupIssue, Date: currentDate, Priority: "high"})
	}
	if enabled("paymentIssue") || enabled("billUnconfirmed") {
		start := billingDay(day.AddDate(0, 0, 1-*settings.BillLookbackDays))
		if !start.valid() {
			start = BillingDay{Year: 1, Month: 1, Day: 1}
		}
		bills := expectedBills(ledger, start, today, today, true)
		slices.SortFunc(bills, func(first, second ExpectedBill) int {
			if first.day.order() != second.day.order() {
				return second.day.order() - first.day.order()
			}
			return strings.Compare(first.ID, second.ID)
		})
		for _, bill := range bills {
			if !isOpenBillState(bill.State) || (bill.Amount <= 0 && !bill.reviewed) {
				continue
			}
			kind, priority := "billUnconfirmed", "normal"
			if paymentIssueState(bill.State) {
				kind, priority = "paymentIssue", "high"
			}
			add(LocalActionItem{ID: kind + ":" + strings.ToLower(bill.SubscriptionID) + ":" + bill.Date,
				Kind: kind, Title: bill.SubscriptionName, Detail: fmt.Sprintf("%s · 账单金额 %s %s", actionBillStateTitle(bill.State), bill.CurrencyCode, bill.Amount.String()),
				Date: bill.Date, SubscriptionID: bill.SubscriptionID, CurrencyCode: bill.CurrencyCode, BillingDate: bill.Date, Priority: priority})
		}
	}
	if enabled("trialEnding") {
		end := day.AddDate(0, 0, *settings.TrialLeadDays)
		if end.Year() > 9999 {
			end = time.Date(9999, 12, 31, 0, 0, 0, 0, time.UTC)
		}
		if events, err := ScheduledEvents(ledger, today, billingDay(end)); err == nil {
			for _, event := range events {
				if event.Kind != ScheduleTrialEnd {
					continue
				}
				record := event.Subscription
				date := event.Day.String()
				priority := "normal"
				if date == currentDate {
					priority = "high"
				}
				add(LocalActionItem{ID: "trialEnding:" + strings.ToLower(record.ID) + ":" + date, Kind: "trialEnding", Title: record.Name,
					Detail: "试用结束前可核对续费安排。", Date: date, SubscriptionID: record.ID, Priority: priority})
			}
		}
	}
	if enabled("budgetExceeded") && len(ledger.Budgets) > 0 {
		first := BillingDay{Year: today.Year, Month: today.Month, Day: 1}
		last := billingDay(first.utcDate().AddDate(0, 1, -1))
		if events, err := ScheduledEvents(ledger, first, last); err == nil {
			forecast := make(map[string]Amount, len(ledger.Budgets))
			for _, event := range events {
				if event.Kind == ScheduleCharge {
					forecast[event.Subscription.CurrencyCode] += event.Subscription.Amount
				}
			}
			currencies := make([]string, 0, len(ledger.Budgets))
			for currency := range ledger.Budgets {
				currencies = append(currencies, currency)
			}
			slices.Sort(currencies)
			for _, currency := range currencies {
				if excess := forecast[currency] - ledger.Budgets[currency]; excess > 0 {
					add(LocalActionItem{ID: "budgetExceeded:" + currency + ":" + month, Kind: "budgetExceeded", Title: currency + " 预算预计超支",
						Detail: fmt.Sprintf("当月计划扣费预计超出 %s %s。", currency, excess.String()), CurrencyCode: currency, Priority: "high"})
				}
			}
		}
	}
	if enabled("missingDetails") {
		for _, record := range ledger.Subscriptions {
			if missingActionDetails(record, today) {
				add(LocalActionItem{ID: "missingDetails:" + strings.ToLower(record.ID), Kind: "missingDetails", Title: record.Name,
					Detail: "尚未记录续费方式和商家管理网址。", SubscriptionID: record.ID})
			}
		}
	}
	return result
}
