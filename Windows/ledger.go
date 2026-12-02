package main

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	backupVersion = 5
	maxLedgerSize = 32 * 1024 * 1024
	amountScale   = 10_000
	maxAmount     = 999_999_999 * amountScale
)

// Amount represents ten-thousandths of a currency unit. Backups use JSON numbers,
// matching Swift's Decimal, but values are never parsed through a float.
type Amount int64

func (amount Amount) String() string {
	whole := strconv.FormatInt(int64(amount)/amountScale, 10)
	fraction := int64(amount) % amountScale
	if fraction == 0 {
		return whole
	}
	fourDigits := strconv.FormatInt(fraction+amountScale, 10)[1:]
	return whole + "." + strings.TrimRight(fourDigits, "0")
}

func (amount Amount) MarshalJSON() ([]byte, error) {
	if err := amount.validate(); err != nil {
		return nil, err
	}
	return []byte(amount.String()), nil
}

func (amount *Amount) UnmarshalJSON(data []byte) error {
	input := string(data)
	if input == "" || (input[0] != '-' && (input[0] < '0' || input[0] > '9')) {
		return errors.New("账本金额必须是数字。")
	}
	negative := strings.HasPrefix(input, "-")
	input = strings.TrimPrefix(input, "-")
	var exponent int64
	if index := strings.IndexAny(input, "eE"); index >= 0 {
		var err error
		exponent, err = strconv.ParseInt(input[index+1:], 10, 32)
		if err != nil {
			return errors.New("账本金额超出支持范围。")
		}
		input = input[:index]
	}
	whole, fraction, _ := strings.Cut(input, ".")
	digits := strings.TrimLeft(whole+fraction, "0")
	if digits == "" {
		*amount = 0
		return nil
	}
	if negative {
		return errors.New("请输入 0 至 999,999,999 之间的金额。")
	}

	// Adjust the decimal point to ten-thousandths, discarding insignificant zeros.
	shift := 4 + exponent - int64(len(fraction))
	if shift < 0 {
		if -shift > int64(len(digits)-len(strings.TrimRight(digits, "0"))) {
			return errors.New("金额最多可填写四位小数。")
		}
		digits = digits[:len(digits)+int(shift)]
		shift = 0
	}
	if int64(len(digits))+shift > 13 {
		return errors.New("请输入 0 至 999,999,999 之间的金额。")
	}
	units, err := strconv.ParseInt(digits+strings.Repeat("0", int(shift)), 10, 64)
	if err != nil {
		return errors.New("账本金额必须是数字。")
	}
	value := Amount(units)
	if err := value.validate(); err != nil {
		return err
	}
	*amount = value
	return nil
}

func (amount Amount) validate() error {
	if amount < 0 || amount > maxAmount {
		return errors.New("请输入 0 至 999,999,999 之间的金额。")
	}
	return nil
}

// BillingDay is a Gregorian calendar date without a time zone or time of day.
type BillingDay struct {
	Year  int `json:"year"`
	Month int `json:"month"`
	Day   int `json:"day"`
}

func (day BillingDay) String() string {
	return fmt.Sprintf("%04d-%02d-%02d", day.Year, day.Month, day.Day)
}

func (day BillingDay) valid() bool {
	if day.Year < 1 || day.Year > 9999 || day.Month < 1 || day.Month > 12 || day.Day < 1 || day.Day > 31 {
		return false
	}
	normalized := day.utcDate()
	return normalized.Day() == day.Day && int(normalized.Month()) == day.Month
}

func (day BillingDay) utcDate() time.Time {
	return time.Date(day.Year, time.Month(day.Month), day.Day, 0, 0, 0, 0, time.UTC)
}

func billingDay(date time.Time) BillingDay {
	return BillingDay{Year: date.Year(), Month: int(date.Month()), Day: date.Day()}
}

func (day BillingDay) order() int {
	return day.Year*10_000 + day.Month*100 + day.Day
}

type Subscription struct {
	ID            string                 `json:"id"`
	Name          string                 `json:"name"`
	Amount        Amount                 `json:"amount"`
	CurrencyCode  string                 `json:"currencyCode"`
	Category      string                 `json:"category"`
	Cycle         string                 `json:"cycle"`
	RenewalDate   BillingDay             `json:"renewalDate"`
	Status        string                 `json:"status"`
	ReminderDays  *int                   `json:"reminderDays,omitempty"`
	TrialEndDate  *BillingDay            `json:"trialEndDate,omitempty"`
	ManagementURL string                 `json:"managementURL"`
	Notes         string                 `json:"notes"`
	Archived      bool                   `json:"archived,omitempty"`
	PlanName      *string                `json:"planName,omitempty"`
	PaymentMethod *string                `json:"paymentMethod,omitempty"`
	StartsOn      *BillingDay            `json:"startsOn,omitempty"`
	AutoRenew     *bool                  `json:"autoRenew,omitempty"`
	Lifecycle     *SubscriptionLifecycle `json:"lifecycle,omitempty"`
	CardTheme     *string                `json:"cardTheme,omitempty"`
	Appearance    *CardAppearance        `json:"appearance,omitempty"`
}

type SubscriptionLifecycle struct {
	RenewalMode    *string     `json:"renewalMode,omitempty"`
	EndsOn         *BillingDay `json:"endsOn,omitempty"`
	TrialStartsOn  *BillingDay `json:"trialStartsOn,omitempty"`
	PausedOn       *BillingDay `json:"pausedOn,omitempty"`
	ResumesOn      *BillingDay `json:"resumesOn,omitempty"`
	TerminatedOn   *BillingDay `json:"terminatedOn,omitempty"`
	GraceEndsOn    *BillingDay `json:"graceEndsOn,omitempty"`
	Entitlement    *string     `json:"entitlement,omitempty"`
	Verification   *string     `json:"verification,omitempty"`
	TrackingPaused *bool       `json:"trackingPaused,omitempty"`
	PauseBilling   *bool       `json:"pauseBilling,omitempty"`
}

func (record *Subscription) UnmarshalJSON(data []byte) error {
	// Decode the required fields that have usable zero values as pointers, so a
	// malformed import cannot silently change a missing amount to a free plan.
	type subscriptionFields Subscription
	var input struct {
		subscriptionFields
		Amount        *Amount `json:"amount"`
		ManagementURL *string `json:"managementURL"`
		Notes         *string `json:"notes"`
	}
	if err := json.Unmarshal(data, &input); err != nil {
		return err
	}
	if input.Amount == nil || input.ManagementURL == nil || input.Notes == nil {
		return errors.New("订阅记录缺少金额、管理网址或备注字段。")
	}
	*record = Subscription(input.subscriptionFields)
	record.Amount = *input.Amount
	record.ManagementURL = *input.ManagementURL
	record.Notes = *input.Notes
	return nil
}

type Ledger struct {
	Subscriptions   []Subscription        `json:"subscriptions"`
	Budgets         map[string]Amount     `json:"budgets"`
	Payments        []Payment             `json:"payments,omitempty"`
	BillingReviews  []BillingReview       `json:"billingReviews,omitempty"`
	LifecycleEvents []LifecycleEvent      `json:"lifecycleEvents,omitempty"`
	ActionCenter    *LocalActionSettings  `json:"actionCenter,omitempty"`
	RecentlyDeleted []DeletedSubscription `json:"recentlyDeleted,omitempty"`
	changeReason    *string
	purgeDeletedID  string
}

type PaymentKind string

const (
	PaymentPaid   PaymentKind = "paid"
	PaymentRefund PaymentKind = "refund"
)

type Payment struct {
	ID               string      `json:"id"`
	SubscriptionID   string      `json:"subscriptionID"`
	SubscriptionName string      `json:"subscriptionName"`
	Date             BillingDay  `json:"date"`
	Amount           Amount      `json:"amount"`
	CurrencyCode     string      `json:"currencyCode"`
	Kind             PaymentKind `json:"kind"`
	PaymentMethod    *string     `json:"paymentMethod,omitempty"`
	BillingDate      *BillingDay `json:"billingDate,omitempty"`
}

func (payment *Payment) UnmarshalJSON(data []byte) error {
	type paymentFields Payment
	var input struct {
		paymentFields
		Amount *Amount `json:"amount"`
	}
	if err := json.Unmarshal(data, &input); err != nil {
		return err
	}
	if input.Amount == nil {
		return errors.New("支付记录缺少金额。")
	}
	*payment = Payment(input.paymentFields)
	payment.Amount = *input.Amount
	return nil
}

type BillingReview struct {
	SubscriptionID string      `json:"subscriptionID"`
	Date           BillingDay  `json:"date"`
	Amount         Amount      `json:"amount"`
	CurrencyCode   string      `json:"currencyCode"`
	State          string      `json:"state"`
	RetryOn        *BillingDay `json:"retryOn,omitempty"`
	GraceEndsOn    *BillingDay `json:"graceEndsOn,omitempty"`
	Note           *string     `json:"note,omitempty"`
}

func (review *BillingReview) UnmarshalJSON(data []byte) error {
	type reviewFields BillingReview
	var input struct {
		reviewFields
		Amount *Amount `json:"amount"`
	}
	if err := json.Unmarshal(data, &input); err != nil {
		return err
	}
	if input.Amount == nil {
		return errors.New("账单复核缺少计划金额。")
	}
	*review = BillingReview(input.reviewFields)
	review.Amount = *input.Amount
	return nil
}

func billKey(subscriptionID string, date BillingDay) string {
	return strings.ToUpper(subscriptionID) + ":" + date.String()
}

type LifecycleEvent struct {
	ID               string      `json:"id"`
	SubscriptionID   string      `json:"subscriptionID"`
	SubscriptionName string      `json:"subscriptionName"`
	Kind             string      `json:"kind"`
	RecordedAt       string      `json:"recordedAt"`
	EffectiveOn      *BillingDay `json:"effectiveOn,omitempty"`
	Note             *string     `json:"note,omitempty"`
	Before           *string     `json:"before,omitempty"`
	After            *string     `json:"after,omitempty"`
	LinkedPaymentID  *string     `json:"linkedPaymentID,omitempty"`
	Source           string      `json:"source"`
}

func prepareLedgerUpdate(previous, updated Ledger, recordedAt time.Time) (Ledger, error) {
	updated.Subscriptions = slices.Clone(updated.Subscriptions)
	if updated.Payments == nil {
		updated.Payments = previous.Payments
	}
	if updated.BillingReviews == nil {
		updated.BillingReviews = previous.BillingReviews
	}
	if updated.ActionCenter == nil {
		updated.ActionCenter = previous.ActionCenter
	}
	updated.RecentlyDeleted = reconcileDeleted(previous, updated, billingDay(recordedAt))
	updated.purgeDeletedID = ""
	changes := ledgerChanges{names: make(map[string]string, len(previous.Subscriptions)+len(updated.Subscriptions))}
	for _, record := range previous.Subscriptions {
		changes.names[strings.ToUpper(record.ID)] = record.Name
	}
	for _, record := range updated.Subscriptions {
		changes.names[strings.ToUpper(record.ID)] = record.Name
	}
	changes.subscriptions(previous.Subscriptions, updated.Subscriptions, previous.RecentlyDeleted)
	// A reason accompanies subscription changes only. Reviews and payments have their own notes.
	if updated.changeReason != nil {
		for index := range changes.events {
			changes.events[index].Note = updated.changeReason
		}
	}
	updated.changeReason = nil
	changes.billingReviews(previous.BillingReviews, updated.BillingReviews)
	changes.payments(previous.Payments, updated.Payments)
	updated.LifecycleEvents = previous.LifecycleEvents
	if len(changes.events) == 0 {
		return updated, nil
	}
	timestamp := recordedAt.UTC().Format(time.RFC3339)
	for index := range changes.events {
		id, err := newEventID()
		if err != nil {
			return Ledger{}, err
		}
		changes.events[index].ID = id
		changes.events[index].RecordedAt = timestamp
		changes.events[index].Source = "user"
	}
	updated.LifecycleEvents = slices.Concat(previous.LifecycleEvents, changes.events)
	return updated, nil
}

type ledgerChanges struct {
	names  map[string]string
	events []LifecycleEvent
}

func (changes *ledgerChanges) add(event LifecycleEvent) {
	if event.SubscriptionName == "" {
		event.SubscriptionName = changes.names[strings.ToUpper(event.SubscriptionID)]
		if event.SubscriptionName == "" {
			event.SubscriptionName = "已移除的订阅"
		}
	}
	changes.events = append(changes.events, event)
}

func (changes *ledgerChanges) subscriptions(previous, updated []Subscription, deleted []DeletedSubscription) {
	old := make(map[string]Subscription, len(previous))
	for _, record := range previous {
		old[strings.ToUpper(record.ID)] = record
	}
	recoverable := make(map[string]bool, len(deleted))
	for _, record := range deleted {
		recoverable[strings.ToUpper(record.Subscription.ID)] = true
	}
	for index, record := range updated {
		key := strings.ToUpper(record.ID)
		before, found := old[key]
		delete(old, key)
		if !found {
			summary := record.historySummary()
			kind := "created"
			effective := record.StartsOn
			if recoverable[key] {
				kind, effective = "restored", nil
			}
			changes.add(LifecycleEvent{SubscriptionID: record.ID, Kind: kind, EffectiveOn: effective, After: &summary})
			continue
		}
		if record.Lifecycle == nil {
			// Legacy editors omit lifecycle fields. An explicit object can replace them.
			record.Lifecycle = before.Lifecycle
			updated[index].Lifecycle = record.Lifecycle
		}
		if before.Archived != record.Archived {
			from, to := "未归档", "已归档"
			if before.Archived {
				from, to = to, from
			}
			changes.add(LifecycleEvent{SubscriptionID: record.ID, Kind: "archived", Before: &from, After: &to})
		}
		if before.trackingPaused() != record.trackingPaused() {
			from, to := "正常追踪", "暂停追踪"
			if before.trackingPaused() {
				from, to = to, from
			}
			changes.add(LifecycleEvent{SubscriptionID: record.ID, Kind: "tracking", Before: &from, After: &to})
		}
		if !reflect.DeepEqual(before.withoutTracking(), record.withoutTracking()) {
			from, to := before.historySummary(), record.historySummary()
			for _, kind := range subscriptionChangeKinds(before, record) {
				changes.add(LifecycleEvent{SubscriptionID: record.ID, Kind: kind, Before: &from, After: &to})
			}
		}
	}
	for _, record := range previous {
		if _, found := old[strings.ToUpper(record.ID)]; found {
			summary := record.historySummary()
			changes.add(LifecycleEvent{SubscriptionID: record.ID, Kind: "removed", Before: &summary})
		}
	}
}

func (record Subscription) trackingPaused() bool {
	return record.Lifecycle != nil && record.Lifecycle.TrackingPaused != nil && *record.Lifecycle.TrackingPaused
}

func (record Subscription) withoutTracking() Subscription {
	record.ID = strings.ToUpper(record.ID)
	record.Archived = false
	record.CardTheme = nil
	record.Appearance = nil
	if record.Lifecycle != nil {
		state := *record.Lifecycle
		state.TrackingPaused = nil
		record.Lifecycle = &state
		if state == (SubscriptionLifecycle{}) {
			record.Lifecycle = nil
		}
	}
	return record
}

func (record Subscription) historySummary() string {
	fields := []string{record.Name, record.CurrencyCode + " " + record.Amount.String(), cycleTitles[record.Cycle], statusTitles[record.Status], "扣费 " + record.RenewalDate.String()}
	fields = appendSummaryText(fields, "套餐", record.PlanName)
	fields = appendSummaryText(fields, "支付方式", record.PaymentMethod)
	fields = appendSummaryDay(fields, "开始", record.StartsOn)
	fields = appendSummaryDay(fields, "试用结束", record.TrialEndDate)
	if record.AutoRenew != nil {
		fields = append(fields, "自动续费 "+strconv.FormatBool(*record.AutoRenew))
	}
	if state := record.Lifecycle; state != nil {
		fields = appendSummaryText(fields, "续费方式", state.RenewalMode)
		fields = appendSummaryText(fields, "权益", state.Entitlement)
		fields = appendSummaryText(fields, "确认方式", state.Verification)
		fields = appendSummaryDay(fields, "试用开始", state.TrialStartsOn)
		fields = appendSummaryDay(fields, "权益结束", state.EndsOn)
		fields = appendSummaryDay(fields, "服务暂停", state.PausedOn)
		fields = appendSummaryDay(fields, "服务恢复", state.ResumesOn)
		fields = appendSummaryDay(fields, "终止", state.TerminatedOn)
		fields = appendSummaryDay(fields, "宽限结束", state.GraceEndsOn)
		if state.PauseBilling != nil {
			fields = append(fields, "暂停期间停扣 "+strconv.FormatBool(*state.PauseBilling))
		}
	}
	return strings.Join(fields, " · ")
}

func appendSummaryText(fields []string, label string, value *string) []string {
	if value != nil {
		return append(fields, label+" "+*value)
	}
	return fields
}

func appendSummaryDay(fields []string, label string, day *BillingDay) []string {
	if day != nil {
		return append(fields, label+" "+day.String())
	}
	return fields
}

func (changes *ledgerChanges) billingReviews(previous, updated []BillingReview) {
	old := make(map[string]BillingReview, len(previous))
	for _, review := range previous {
		old[billKey(review.SubscriptionID, review.Date)] = review
	}
	for _, review := range updated {
		key := billKey(review.SubscriptionID, review.Date)
		before, found := old[key]
		delete(old, key)
		if found && reflect.DeepEqual(before, review) {
			continue
		}
		day, summary := review.Date, review.historySummary()
		event := LifecycleEvent{SubscriptionID: review.SubscriptionID, Kind: "reviewed", EffectiveOn: &day, Note: review.Note, After: &summary}
		if found {
			from := before.historySummary()
			event.Before = &from
		}
		changes.add(event)
	}
	for _, review := range previous {
		if _, found := old[billKey(review.SubscriptionID, review.Date)]; found {
			day, summary := review.Date, review.historySummary()
			changes.add(LifecycleEvent{SubscriptionID: review.SubscriptionID, Kind: "reviewed", EffectiveOn: &day, Before: &summary})
		}
	}
}

func (review BillingReview) historySummary() string {
	fields := []string{review.State, review.CurrencyCode + " " + review.Amount.String()}
	fields = appendSummaryDay(fields, "重试", review.RetryOn)
	fields = appendSummaryDay(fields, "宽限结束", review.GraceEndsOn)
	return strings.Join(fields, " · ")
}

func (changes *ledgerChanges) payments(previous, updated []Payment) {
	old := make(map[string]Payment, len(previous))
	for _, payment := range previous {
		old[strings.ToUpper(payment.ID)] = payment
	}
	for _, payment := range updated {
		key := strings.ToUpper(payment.ID)
		before, found := old[key]
		delete(old, key)
		if found && reflect.DeepEqual(before, payment) {
			continue
		}
		id, day, summary := payment.ID, payment.Date, payment.historySummary()
		event := LifecycleEvent{SubscriptionID: payment.SubscriptionID, SubscriptionName: payment.SubscriptionName,
			Kind: string(payment.Kind), EffectiveOn: &day, After: &summary, LinkedPaymentID: &id}
		if found {
			from, note := before.historySummary(), "更新支付记录"
			event.Kind, event.Before, event.Note = "edited", &from, &note
		}
		changes.add(event)
	}
	for _, payment := range previous {
		if _, found := old[strings.ToUpper(payment.ID)]; found {
			id, day, summary, note := payment.ID, payment.Date, payment.historySummary(), "删除支付记录"
			changes.add(LifecycleEvent{SubscriptionID: payment.SubscriptionID, SubscriptionName: payment.SubscriptionName,
				Kind: "edited", EffectiveOn: &day, Before: &summary, Note: &note, LinkedPaymentID: &id})
		}
	}
}

func (payment Payment) historySummary() string {
	fields := []string{payment.CurrencyCode + " " + payment.Amount.String(), payment.Date.String()}
	fields = appendSummaryDay(fields, "账单日", payment.BillingDate)
	fields = appendSummaryText(fields, "支付方式", payment.PaymentMethod)
	return strings.Join(fields, " · ")
}

func newEventID() (string, error) {
	var value [16]byte
	if _, err := rand.Read(value[:]); err != nil {
		return "", err
	}
	value[6] = (value[6] & 0x0f) | 0x40
	value[8] = (value[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", value[:4], value[4:6], value[6:8], value[8:10], value[10:]), nil
}

type ScheduleKind string

const (
	ScheduleCharge   ScheduleKind = "charge"
	ScheduleTrialEnd ScheduleKind = "trialEnd"
	maxScheduleDays               = 366
	forecastDays                  = 90
)

func (kind ScheduleKind) title() string {
	if kind == ScheduleTrialEnd {
		return "试用结束"
	}
	return "预计扣费"
}

type ScheduledEvent struct {
	ID           string
	Subscription Subscription
	Day          BillingDay
	Kind         ScheduleKind
}

// ScheduledEvents projects charges and trial endings across an inclusive civil-date range.
func ScheduledEvents(ledger Ledger, start, end BillingDay) ([]ScheduledEvent, error) {
	if !start.valid() || !end.valid() || start.order() > end.order() {
		return nil, errors.New("请选择有效的账期日期范围。")
	}
	first, last := start.utcDate(), end.utcDate()
	if !last.Before(first.AddDate(0, 0, maxScheduleDays)) {
		return nil, errors.New("账期日期范围最多支持 366 天。")
	}
	if err := ledger.validate(); err != nil {
		return nil, err
	}
	skipped := make(map[string]struct{}, len(ledger.BillingReviews))
	for _, review := range ledger.BillingReviews {
		if review.State == "skipped" || review.State == "voided" {
			skipped[billKey(review.SubscriptionID, review.Date)] = struct{}{}
		}
	}
	var events []ScheduledEvent
	for _, record := range ledger.Subscriptions {
		if !record.allowsForecast() {
			continue
		}
		add := func(day BillingDay, kind ScheduleKind) {
			id := strings.ToUpper(record.ID) + "-" + string(kind) + "-" + day.String()
			events = append(events, ScheduledEvent{ID: id, Subscription: record, Day: day, Kind: kind})
		}
		for _, charge := range record.projectedCharges(first, last) {
			day := billingDay(charge)
			if _, isSkipped := skipped[billKey(record.ID, day)]; !isSkipped && record.billsDuringPause(day) {
				add(day, ScheduleCharge)
			}
		}
		trial := record.TrialEndDate
		if trial != nil && trial.order() >= start.order() && trial.order() <= end.order() && record.projectsTrialEnd(*trial) {
			add(*trial, ScheduleTrialEnd)
		}
	}
	slices.SortFunc(events, func(left, right ScheduledEvent) int {
		if order := left.Day.order() - right.Day.order(); order != 0 {
			return order
		}
		if left.Kind != right.Kind {
			if left.Kind == ScheduleTrialEnd {
				return -1
			}
			return 1
		}
		return strings.Compare(left.ID, right.ID)
	})
	return events, nil
}

func (record Subscription) allowsForecast() bool {
	if state := record.Lifecycle; state.isExpired() && state.EndsOn == nil {
		return false
	}
	return record.Status == "active" || (record.Status == "paused" && record.Lifecycle != nil &&
		(record.Lifecycle.PausedOn != nil || record.Lifecycle.ResumesOn != nil || (record.Lifecycle.PauseBilling != nil && !*record.Lifecycle.PauseBilling)))
}

func (record Subscription) renewsAutomatically() bool {
	if record.Cycle == "once" {
		return false
	}
	if state := record.Lifecycle; state != nil && state.RenewalMode != nil {
		return !slices.Contains([]string{"disabled", "manual", "notApplicable"}, *state.RenewalMode)
	}
	return record.AutoRenew == nil || *record.AutoRenew
}

func (record Subscription) forecastCutoff() *BillingDay {
	state := record.Lifecycle
	if state == nil {
		return nil
	}
	if state.EndsOn != nil && (!record.renewsAutomatically() || state.isExpired()) &&
		(state.TerminatedOn == nil || dateBefore(state.EndsOn, state.TerminatedOn)) {
		return state.EndsOn
	}
	return state.TerminatedOn
}

func (record Subscription) projectsTrialEnd(day BillingDay) bool {
	if record.servicePausedOn(day) {
		return false
	}
	cutoff := record.forecastCutoff()
	if cutoff == nil {
		return true
	}
	// A trial can expire on the same day as the entitlement ends. Confirmed service termination still takes precedence.
	termination := record.Lifecycle.TerminatedOn
	return day.order() <= cutoff.order() && (termination == nil || day.order() < termination.order())
}

func (state *SubscriptionLifecycle) isExpired() bool {
	return state != nil && state.Entitlement != nil && *state.Entitlement == "expired"
}

func (record Subscription) billsDuringPause(day BillingDay) bool {
	state := record.Lifecycle
	return (state != nil && state.PauseBilling != nil && !*state.PauseBilling) || !record.servicePausedOn(day)
}

func (record Subscription) servicePausedOn(day BillingDay) bool {
	state := record.Lifecycle
	if state == nil {
		return record.Status == "paused"
	}
	started := record.Status == "paused"
	if state.PausedOn != nil {
		started = day.order() >= state.PausedOn.order()
	}
	return started && (state.ResumesOn == nil || day.order() < state.ResumesOn.order())
}

func (record Subscription) projectedCharges(first, last time.Time) []time.Time {
	anchor := record.RenewalDate.utcDate()
	if record.StartsOn != nil && record.StartsOn.utcDate().After(first) {
		first = record.StartsOn.utcDate()
	}
	if record.TrialEndDate != nil && record.TrialEndDate.utcDate().After(first) {
		first = record.TrialEndDate.utcDate()
	}
	if cutoff := record.forecastCutoff(); cutoff != nil && !last.Before(cutoff.utcDate()) {
		last = cutoff.utcDate().AddDate(0, 0, -1)
	}
	if last.Before(anchor) || last.Before(first) {
		return nil
	}
	if !record.renewsAutomatically() {
		if first.After(anchor) {
			return nil
		}
		return []time.Time{anchor}
	}

	var charges []time.Time
	if record.Cycle == "weekly" || record.Cycle == "biweekly" {
		interval := 7
		if record.Cycle == "biweekly" {
			interval = 14
		}
		// Unix seconds allow accurate civil-day differences even across centuries.
		elapsedDays := max(0, int((first.Unix()-anchor.Unix())/86_400))
		offset := (elapsedDays + interval - 1) / interval * interval
		for charge := anchor.AddDate(0, 0, offset); !charge.After(last); charge = charge.AddDate(0, 0, interval) {
			charges = append(charges, charge)
		}
		return charges
	}

	var months int
	switch record.Cycle {
	case "monthly":
		months = 1
	case "quarterly":
		months = 3
	case "semiannual":
		months = 6
	case "yearly":
		months = 12
	default:
		return nil
	}
	elapsedMonths := max(0, (first.Year()-anchor.Year())*12+int(first.Month()-anchor.Month()))
	firstMonth := time.Date(anchor.Year(), anchor.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, elapsedMonths/months*months, 0)
	for month := firstMonth; !month.After(last); month = month.AddDate(0, months, 0) {
		lastDay := time.Date(month.Year(), month.Month()+1, 0, 0, 0, 0, 0, time.UTC).Day()
		charge := month.AddDate(0, 0, min(anchor.Day(), lastDay)-1)
		if !charge.Before(first) && !charge.After(last) {
			charges = append(charges, charge)
		}
	}
	return charges
}

func forecastSchedule(ledger Ledger, start BillingDay) ([]ScheduledEvent, error) {
	if !start.valid() {
		return nil, errors.New("请选择有效的预测起始日期。")
	}
	last := billingDay(start.utcDate().AddDate(0, 0, forecastDays-1))
	if last.Year > 9999 {
		last = BillingDay{Year: 9999, Month: 12, Day: 31}
	}
	return ScheduledEvents(ledger, start, last)
}

func EncodeForecastICalendar(ledger Ledger, start BillingDay) ([]byte, error) {
	events, err := forecastSchedule(ledger, start)
	if err != nil {
		return nil, err
	}
	var output strings.Builder
	output.WriteString("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//SubLedger//90 Day Forecast//ZH-CN\r\nCALSCALE:GREGORIAN\r\n")
	stamp := strings.ReplaceAll(start.String(), "-", "") + "T000000Z"
	for _, event := range events {
		day := strings.ReplaceAll(event.Day.String(), "-", "")
		uid := strings.ToLower(event.Subscription.ID) + "-" + string(event.Kind) + "-" + day + "@subledger.local"
		summary := iCalendarText(event.Kind.title() + " · " + event.Subscription.Name)
		for _, line := range []string{"BEGIN:VEVENT", "UID:" + uid, "DTSTAMP:" + stamp, "DTSTART;VALUE=DATE:" + day,
			"SUMMARY:" + summary, "TRANSP:TRANSPARENT", "END:VEVENT"} {
			writeICalendarLine(&output, line)
		}
	}
	output.WriteString("END:VCALENDAR\r\n")
	return []byte(output.String()), nil
}

func EncodeForecastCSV(ledger Ledger, start BillingDay) ([]byte, error) {
	events, err := forecastSchedule(ledger, start)
	if err != nil {
		return nil, err
	}
	var output strings.Builder
	output.WriteString("\uFEFF")
	writeCSVRow(&output, []string{"日期", "类型", "名称", "币种", "金额"})
	for _, event := range events {
		var currency, amount string
		if event.Kind == ScheduleCharge {
			currency, amount = event.Subscription.CurrencyCode, event.Subscription.Amount.String()
		}
		writeCSVRow(&output, []string{event.Day.String(), event.Kind.title(), event.Subscription.Name, currency, amount})
	}
	return []byte(output.String()), nil
}

func iCalendarText(value string) string {
	value = strings.ReplaceAll(strings.ReplaceAll(value, "\r\n", "\n"), "\r", "\n")
	var escaped strings.Builder
	for _, character := range value {
		switch character {
		case '\\', ';', ',':
			escaped.WriteByte('\\')
			escaped.WriteRune(character)
		case '\n':
			escaped.WriteString(`\n`)
		default:
			if character < 0x20 || character == 0x7F {
				escaped.WriteByte(' ')
			} else {
				escaped.WriteRune(character)
			}
		}
	}
	return escaped.String()
}

func writeICalendarLine(output *strings.Builder, line string) {
	length := 0
	for _, character := range line {
		width := utf8.RuneLen(character)
		if length+width > 75 {
			output.WriteString("\r\n ")
			length = 1
		}
		output.WriteRune(character)
		length += width
	}
	output.WriteString("\r\n")
}

func NewLedger() Ledger {
	return Ledger{Subscriptions: []Subscription{}, Budgets: map[string]Amount{}}
}

func DecodeLedger(input io.Reader) (Ledger, error) {
	return decodeLedger(input, false)
}

func DecodeBackup(input io.Reader) (Ledger, error) {
	return decodeLedger(input, true)
}

func decodeLedger(input io.Reader, backup bool) (Ledger, error) {
	data, err := io.ReadAll(io.LimitReader(input, maxLedgerSize+1))
	if err != nil {
		return Ledger{}, fmt.Errorf("无法读取账本文件：%w", err)
	}
	if len(data) > maxLedgerSize {
		return Ledger{}, errors.New("账本文件超过 32 MB。")
	}
	data = bytes.TrimPrefix(data, []byte("\uFEFF"))
	readError := errors.New("无法读取账本。请选择由订阅账本导出的 JSON 文件。")
	if !utf8.Valid(data) {
		return Ledger{}, readError
	}
	var document struct {
		Version      *int            `json:"version"`
		ChangeReason json.RawMessage `json:"changeReason"`
		Ledger
	}
	if err := json.Unmarshal(data, &document); err != nil {
		if _, syntax := err.(*json.SyntaxError); syntax {
			return Ledger{}, readError
		}
		if _, wrongType := err.(*json.UnmarshalTypeError); wrongType {
			return Ledger{}, readError
		}
		return Ledger{}, err
	}
	if backup && document.Version == nil {
		return Ledger{}, readError
	}
	if document.Version != nil && (*document.Version < 1 || *document.Version > backupVersion) {
		if backup {
			return Ledger{}, errors.New("这个备份使用了其他版本的账本格式。")
		}
		return Ledger{}, errors.New("这个账本格式版本暂不受支持。")
	}
	if document.Subscriptions == nil || document.Budgets == nil {
		return Ledger{}, readError
	}
	if !backup && len(document.ChangeReason) > 0 {
		var reason string
		if err := json.Unmarshal(document.ChangeReason, &reason); err != nil || !fitsTextLimit(strings.TrimSpace(reason), 500) {
			return Ledger{}, errors.New("变更原因最多可填写 500 个字符。")
		}
		if reason = strings.TrimSpace(reason); reason != "" {
			document.Ledger.changeReason = &reason
		}
	}
	if err := document.Ledger.validate(); err != nil {
		return Ledger{}, err
	}
	return document.Ledger, nil
}

func EncodeBackup(ledger Ledger) ([]byte, error) {
	if err := ledger.validate(); err != nil {
		return nil, err
	}
	if ledger.Subscriptions == nil {
		ledger.Subscriptions = []Subscription{}
	}
	if ledger.Budgets == nil {
		ledger.Budgets = map[string]Amount{}
	}
	backup := struct {
		Version int `json:"version"`
		Ledger
	}{backupVersion, ledger}
	var buffer bytes.Buffer
	encoder := json.NewEncoder(&buffer)
	encoder.SetEscapeHTML(false)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(backup); err != nil {
		return nil, err
	}
	if buffer.Len() > maxLedgerSize {
		return nil, errors.New("账本文件超过 32 MB。")
	}
	return buffer.Bytes(), nil
}

var categoryTitles = map[string]string{
	"entertainment": "影音娱乐",
	"productivity":  "效率办公",
	"storage":       "云存储",
	"education":     "学习教育",
	"health":        "健康运动",
	"utilities":     "生活服务",
	"other":         "其他",
}

var cycleTitles = map[string]string{
	"weekly": "每周", "biweekly": "每两周", "monthly": "每月", "quarterly": "每季度",
	"semiannual": "每半年", "yearly": "每年", "once": "仅一次",
}

var statusTitles = map[string]string{
	"active": "订阅中", "paused": "已暂停", "cancelled": "已取消", "completed": "已完成",
}

// Keep the published currency options compatible with the common ISO list in
// the iOS app. Newer choices may depend on the OS's own currency data when restoring.
var currencyCodes = strings.Fields(`
AED AFN ALL AMD ANG AOA ARS AUD AWG AZN BAM BBD BDT BGN BHD BIF BMD BND BOB BRL BSD BTN BWP BYN BZD
CAD CDF CHF CLP CNY COP CRC CUC CUP CVE CZK DJF DKK DOP DZD EGP ERN ETB EUR FJD FKP GBP GEL GHS GIP GMD GNF GTQ GYD
HKD HNL HRK HTG HUF IDR ILS INR IQD IRR ISK JMD JOD JPY KES KGS KHR KMF KPW KRW KWD KYD KZT LAK LBP LKR LRD LSL LYD
MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MYR MZN NAD NGN NIO NOK NPR NZD OMR PAB PEN PGK PHP PKR PLN PYG QAR
RON RSD RUB RWF SAR SBD SCR SDG SEK SGD SHP SLE SLL SOS SRD SSP STN SYP SZL THB TJS TMT TND TOP TRY TTD TWD TZS
UAH UGX USD UYU UZS VEF VES VND VUV WST XAF XCD XCG XOF XPF YER ZAR ZMW ZWG ZWL`)

func CurrencyCodes() []string {
	return slices.Clone(currencyCodes)
}

func validCurrency(code string) bool {
	_, valid := slices.BinarySearch(currencyCodes, code)
	return valid
}

func (ledger Ledger) validate() error {
	identifiers := make(map[string]struct{}, len(ledger.Subscriptions))
	for _, record := range ledger.Subscriptions {
		if err := record.validate(); err != nil {
			return err
		}
		key := strings.ToLower(record.ID)
		if _, duplicate := identifiers[key]; duplicate {
			return errors.New("账本含有重复的订阅记录。")
		}
		identifiers[key] = struct{}{}
	}
	if err := validateDeleted(ledger.RecentlyDeleted, identifiers); err != nil {
		return err
	}
	if ledger.ActionCenter != nil {
		if err := ledger.ActionCenter.validate(); err != nil {
			return err
		}
	}
	for currency, amount := range ledger.Budgets {
		if !validCurrency(currency) {
			return errors.New("请选择有效的预算币种。")
		}
		if err := amount.validate(); err != nil {
			return err
		}
	}
	paymentIdentifiers := make(map[string]struct{}, len(ledger.Payments))
	for _, payment := range ledger.Payments {
		if err := payment.validate(); err != nil {
			return err
		}
		// Payments retain their own subscription label even after the card is deleted.
		key := strings.ToLower(payment.ID)
		if _, duplicate := paymentIdentifiers[key]; duplicate {
			return errors.New("账本含有重复的支付记录。")
		}
		paymentIdentifiers[key] = struct{}{}
	}
	reviewKeys := make(map[string]struct{}, len(ledger.BillingReviews))
	for _, review := range ledger.BillingReviews {
		if err := review.validate(); err != nil {
			return err
		}
		key := billKey(review.SubscriptionID, review.Date)
		if _, duplicate := reviewKeys[key]; duplicate {
			return errors.New("账本含有同一订阅同一天的重复账单复核。")
		}
		reviewKeys[key] = struct{}{}
	}
	eventIDs := make(map[string]struct{}, len(ledger.LifecycleEvents))
	for _, event := range ledger.LifecycleEvents {
		if err := event.validate(); err != nil {
			return err
		}
		key := strings.ToUpper(event.ID)
		if _, duplicate := eventIDs[key]; duplicate {
			return errors.New("账本含有重复的订阅历史记录。")
		}
		eventIDs[key] = struct{}{}
	}
	return nil
}

func (record Subscription) validate() error {
	if !validIdentifier(record.ID) {
		return errors.New("订阅记录的编号无效。")
	}
	if strings.TrimSpace(record.Name) == "" || !fitsTextLimit(record.Name, 100) {
		return errors.New("请填写订阅名称，最多 100 个字符。")
	}
	if !fitsTextLimit(record.Notes, 2_000) {
		return errors.New("备注最多可填写 2,000 个字符。")
	}
	if !validCurrency(record.CurrencyCode) {
		return errors.New("请选择有效的币种。")
	}
	if err := record.Amount.validate(); err != nil {
		return err
	}
	if categoryTitles[record.Category] == "" || cycleTitles[record.Cycle] == "" || statusTitles[record.Status] == "" {
		return errors.New("订阅分类、扣费周期或状态无效。")
	}
	if record.CardTheme != nil && categoryTitles[*record.CardTheme] == "" {
		return errors.New("请选择有效的卡片主题。")
	}
	if !record.Appearance.valid() {
		return errors.New("请检查卡片外观。图片应为不超过 160 KB、最长边不超过 1280 像素的 JPEG。")
	}
	if !record.RenewalDate.valid() || (record.TrialEndDate != nil && !record.TrialEndDate.valid()) {
		return errors.New("请填写有效的扣费日期和试用结束日期。")
	}
	if record.ReminderDays != nil && (*record.ReminderDays < 0 || *record.ReminderDays > 30) {
		return errors.New("请将提醒设为扣费当天或提前至多 30 天。")
	}
	if record.ManagementURL != "" && !validManagementURL(record.ManagementURL) {
		return errors.New("请输入以 https:// 或 http:// 开头的有效管理网址。")
	}
	if record.PlanName != nil && !validLedgerLabel(*record.PlanName) {
		return errors.New("订阅套餐最多可填写 100 个字符。")
	}
	if record.StartsOn != nil && !record.StartsOn.valid() {
		return errors.New("请填写有效的订阅开始日期。")
	}
	if err := record.validateLifecycle(); err != nil {
		return err
	}
	return validatePaymentMethod(record.PaymentMethod)
}

func (record Subscription) validateLifecycle() error {
	state := record.Lifecycle
	if state == nil {
		return nil
	}
	if !optionalOption(state.RenewalMode, "enabled", "disabled", "manual", "pendingCancellation", "unknown", "notApplicable") ||
		!optionalOption(state.Entitlement, "unknown", "valid", "grace", "limited", "suspended", "expired") ||
		!optionalOption(state.Verification, "userConfirmed", "dateEstimate", "unknown") {
		return errors.New("请选择有效的续费模式、服务权益和确认方式。")
	}
	for _, day := range []*BillingDay{state.EndsOn, state.TrialStartsOn, state.PausedOn, state.ResumesOn, state.TerminatedOn, state.GraceEndsOn} {
		if day != nil && !day.valid() {
			return errors.New("请填写有效的订阅生命周期日期。")
		}
	}
	if dateBefore(record.TrialEndDate, state.TrialStartsOn) {
		return errors.New("试用结束日不能早于试用开始日。")
	}
	if state.ResumesOn != nil && ((state.PausedOn == nil && record.Status != "paused") ||
		(state.PausedOn != nil && state.ResumesOn.order() <= state.PausedOn.order())) {
		return errors.New("恢复服务日期须晚于暂停服务日期。")
	}
	if dateBefore(state.EndsOn, record.StartsOn) {
		return errors.New("权益结束日期不能早于订阅开始日。")
	}
	return nil
}

func optionalOption(value *string, valid ...string) bool {
	return value == nil || slices.Contains(valid, *value)
}

func dateBefore(first, second *BillingDay) bool {
	return first != nil && second != nil && first.order() < second.order()
}

func (payment Payment) validate() error {
	if !validIdentifier(payment.ID) || !validIdentifier(payment.SubscriptionID) {
		return errors.New("支付记录的编号无效。")
	}
	if !validLedgerLabel(payment.SubscriptionName) {
		return errors.New("请填写支付记录的订阅名称，最多 100 个字符。")
	}
	if !payment.Date.valid() || (payment.BillingDate != nil && !payment.BillingDate.valid()) {
		return errors.New("请填写有效的支付日期。")
	}
	if !validCurrency(payment.CurrencyCode) {
		return errors.New("请选择有效的支付币种。")
	}
	if payment.Kind != PaymentPaid && payment.Kind != PaymentRefund {
		return errors.New("请选择实付或退款。")
	}
	if err := payment.Amount.validate(); err != nil {
		return err
	}
	return validatePaymentMethod(payment.PaymentMethod)
}

func (review BillingReview) validate() error {
	if !validIdentifier(review.SubscriptionID) || !review.Date.valid() || !validCurrency(review.CurrencyCode) {
		return errors.New("账单复核的订阅编号、账单日期或币种无效。")
	}
	if !slices.Contains([]string{"pending", "failed", "retrying", "skipped", "voided", "refundPending", "disputed"}, review.State) {
		return errors.New("请选择有效的账单复核状态。")
	}
	for _, day := range []*BillingDay{review.RetryOn, review.GraceEndsOn} {
		if day != nil && (!day.valid() || day.order() < review.Date.order()) {
			return errors.New("账单重试和宽限日期不能早于账单日期。")
		}
	}
	if review.Note != nil && !fitsTextLimit(*review.Note, 2_000) {
		return errors.New("账单复核说明最多可填写 2,000 个字符。")
	}
	return review.Amount.validate()
}

func (event LifecycleEvent) validate() error {
	if !validIdentifier(event.ID) || !validIdentifier(event.SubscriptionID) || !validLedgerLabel(event.SubscriptionName) ||
		(event.LinkedPaymentID != nil && !validIdentifier(*event.LinkedPaymentID)) {
		return errors.New("订阅历史的记录编号或订阅名称无效。")
	}
	if !slices.Contains([]string{"created", "edited", "reviewed", "paid", "refund", "tracking", "archived", "removed",
		"restored", "priceChanged", "planChanged", "paymentMethodChanged", "renewalChanged", "lifecycleChanged"}, event.Kind) ||
		(event.Source != "user" && event.Source != "imported") {
		return errors.New("订阅历史的事件类型或来源无效。")
	}
	if _, err := time.Parse(time.RFC3339, event.RecordedAt); err != nil || len(event.RecordedAt) > 64 ||
		(!strings.HasSuffix(event.RecordedAt, "Z") && !strings.HasSuffix(event.RecordedAt, "+00:00")) ||
		(event.EffectiveOn != nil && !event.EffectiveOn.valid()) {
		return errors.New("订阅历史的记录或生效日期无效。")
	}
	for _, text := range []*string{event.Note, event.Before, event.After} {
		if text != nil && !fitsTextLimit(*text, 2_000) {
			return errors.New("订阅历史说明最多可填写 2,000 个字符。")
		}
	}
	return nil
}

func validLedgerLabel(label string) bool {
	return strings.TrimSpace(label) != "" && fitsTextLimit(label, 100)
}

func validatePaymentMethod(label *string) error {
	if label == nil {
		return nil
	}
	if !validLedgerLabel(*label) {
		return errors.New("支付方式标签最多可填写 100 个字符。")
	}
	digits := 0
	for _, character := range *label {
		if unicode.IsDigit(character) {
			digits++
			if digits >= 12 {
				return errors.New("支付方式仅保存标签或卡片尾号。")
			}
		} else if !unicode.IsSpace(character) && character != '-' {
			digits = 0
		}
	}
	return nil
}

func validIdentifier(identifier string) bool {
	if len(identifier) != 36 {
		return false
	}
	for index, character := range identifier {
		switch index {
		case 8, 13, 18, 23:
			if character != '-' {
				return false
			}
		default:
			if !strings.ContainsRune("0123456789abcdefABCDEF", character) {
				return false
			}
		}
	}
	return true
}

func validManagementURL(value string) bool {
	input := strings.TrimSpace(value)
	if !fitsTextLimit(input, 2_048) || strings.ContainsFunc(input, func(character rune) bool {
		return unicode.IsSpace(character) || unicode.In(character, unicode.Cc, unicode.Cf) || character == '\\'
	}) {
		return false
	}
	if _, err := url.PathUnescape(input); err != nil {
		return false
	}
	parsed, err := url.Parse(input)
	if err != nil && strings.Contains(input, "%") {
		// Foundation also accepts a percent-encoded ordinary DNS host name.
		scheme, authorityAndPath, hasScheme := strings.Cut(input, "://")
		if hasScheme {
			authorityEnd := strings.IndexAny(authorityAndPath, "/?#")
			if authorityEnd < 0 {
				authorityEnd = len(authorityAndPath)
			}
			authority := authorityAndPath[:authorityEnd]
			decoded, decodeError := url.PathUnescape(authority)
			if decoded != authority && decodeError == nil && strings.IndexAny(decoded, "%/@\\?#:") < 0 {
				parsed, err = url.Parse(scheme + "://" + decoded + authorityAndPath[authorityEnd:])
			}
		}
	}
	return err == nil && parsed.Hostname() != "" && parsed.User == nil &&
		(strings.EqualFold(parsed.Scheme, "https") || strings.EqualFold(parsed.Scheme, "http"))
}

// Treat combining marks, emoji sequences and regional-indicator pairs as text
// characters instead of counting their individual Unicode code points.
func fitsTextLimit(value string, limit int) bool {
	if len(value) <= limit {
		return true
	}
	count, regionalRun := 0, 0
	var previous, lastBase rune
	var previousControl, emojiLink bool
	for _, character := range value {
		regional := unicode.In(character, unicode.Regional_Indicator)
		extend := unicode.In(character, unicode.M, unicode.Other_Grapheme_Extend) ||
			character >= 0x1F3FB && character <= 0x1F3FF || character >= 0xE0020 && character <= 0xE007F
		prepend := unicode.In(character, unicode.Prepended_Concatenation_Mark)
		control := unicode.IsControl(character) ||
			unicode.In(character, unicode.Cf) && !extend && !prepend && character != 0x200D
		switch {
		case count == 0:
			count++
		case character == '\n' && previous == '\r':
		case control || previousControl:
			count++
		case extend || character == 0x200D || unicode.In(previous, unicode.Prepended_Concatenation_Mark):
		case previous == 0x200D && emojiLink && unicode.IsSymbol(character):
		case joinsHangul(previous, character):
		case regional && regionalRun%2 == 1:
		default:
			count++
		}
		if count > limit {
			return false
		}
		if regional {
			regionalRun++
		} else {
			regionalRun = 0
		}
		if character == 0x200D {
			emojiLink = unicode.IsSymbol(lastBase)
		} else if !extend {
			lastBase = character
		}
		previous = character
		previousControl = control
	}
	return true
}

func joinsHangul(left, right rune) bool {
	const (
		leading        = 'L'
		vowel          = 'V'
		trailing       = 'T'
		openSyllable   = 'O'
		closedSyllable = 'C'
	)
	classify := func(character rune) rune {
		switch {
		case character >= 0x1100 && character <= 0x115F || character >= 0xA960 && character <= 0xA97C:
			return leading
		case character >= 0x1160 && character <= 0x11A7 || character >= 0xD7B0 && character <= 0xD7C6:
			return vowel
		case character >= 0x11A8 && character <= 0x11FF || character >= 0xD7CB && character <= 0xD7FB:
			return trailing
		case character >= 0xAC00 && character <= 0xD7A3:
			if (character-0xAC00)%28 == 0 {
				return openSyllable
			}
			return closedSyllable
		default:
			return 0
		}
	}
	first, second := classify(left), classify(right)
	return first == leading && (second == leading || second == vowel || second == openSyllable || second == closedSyllable) ||
		(first == openSyllable || first == vowel) && (second == vowel || second == trailing) ||
		(first == closedSyllable || first == trailing) && second == trailing
}

func EncodeCSV(ledger Ledger) ([]byte, error) {
	if err := ledger.validate(); err != nil {
		return nil, err
	}
	var file strings.Builder
	file.WriteString("\uFEFF")
	writeCSVRow(&file, []string{"名称", "金额", "币种", "分类", "周期", "首次扣费日", "状态", "提前提醒天数", "试用结束日期", "管理网址", "备注"})
	for _, record := range ledger.Subscriptions {
		var reminder, trial string
		if record.ReminderDays != nil {
			reminder = strconv.Itoa(*record.ReminderDays)
		}
		if record.TrialEndDate != nil {
			trial = record.TrialEndDate.String()
		}
		writeCSVRow(&file, []string{
			record.Name, record.Amount.String(), record.CurrencyCode, categoryTitles[record.Category],
			cycleTitles[record.Cycle], record.RenewalDate.String(), statusTitles[record.Status], reminder,
			trial, record.ManagementURL, record.Notes,
		})
	}
	return []byte(file.String()), nil
}

func EncodePaymentsCSV(ledger Ledger) ([]byte, error) {
	if err := ledger.validate(); err != nil {
		return nil, err
	}
	var file strings.Builder
	file.WriteString("\uFEFF")
	writeCSVRow(&file, []string{"日期", "类型", "订阅名称", "币种", "金额", "支付方式"})
	for _, payment := range ledger.Payments {
		kind := "已支付"
		if payment.Kind == PaymentRefund {
			kind = "退款"
		}
		var method string
		if payment.PaymentMethod != nil {
			method = *payment.PaymentMethod
		}
		writeCSVRow(&file, []string{payment.Date.String(), kind, payment.SubscriptionName,
			payment.CurrencyCode, payment.Amount.String(), method})
	}
	return []byte(file.String()), nil
}

func writeCSVRow(file *strings.Builder, fields []string) {
	for index, value := range fields {
		if index != 0 {
			file.WriteByte(',')
		}
		file.WriteByte('"')
		first, _ := utf8.DecodeRuneInString(strings.TrimLeftFunc(value, func(character rune) bool {
			return unicode.IsSpace(character) || unicode.IsControl(character) || unicode.In(character, unicode.Cf)
		}))
		if strings.ContainsRune("=+-@＝＋－＠", first) || (value != "" && strings.ContainsRune("\t\r\n", rune(value[0]))) {
			file.WriteByte('\'')
		}
		file.WriteString(strings.ReplaceAll(value, "\"", "\"\""))
		file.WriteByte('"')
	}
	file.WriteString("\r\n")
}
