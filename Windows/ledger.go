package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	backupVersion = 2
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
	ID            string      `json:"id"`
	Name          string      `json:"name"`
	Amount        Amount      `json:"amount"`
	CurrencyCode  string      `json:"currencyCode"`
	Category      string      `json:"category"`
	Cycle         string      `json:"cycle"`
	RenewalDate   BillingDay  `json:"renewalDate"`
	Status        string      `json:"status"`
	ReminderDays  *int        `json:"reminderDays,omitempty"`
	TrialEndDate  *BillingDay `json:"trialEndDate,omitempty"`
	ManagementURL string      `json:"managementURL"`
	Notes         string      `json:"notes"`
	Archived      bool        `json:"archived,omitempty"`
	PlanName      *string     `json:"planName,omitempty"`
	PaymentMethod *string     `json:"paymentMethod,omitempty"`
	StartsOn      *BillingDay `json:"startsOn,omitempty"`
	AutoRenew     *bool       `json:"autoRenew,omitempty"`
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
	Subscriptions []Subscription    `json:"subscriptions"`
	Budgets       map[string]Amount `json:"budgets"`
	Payments      []Payment         `json:"payments,omitempty"`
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
	var events []ScheduledEvent
	for _, record := range ledger.Subscriptions {
		if record.Status != "active" {
			continue
		}
		add := func(day BillingDay, kind ScheduleKind) {
			id := strings.ToUpper(record.ID) + "-" + string(kind) + "-" + day.String()
			events = append(events, ScheduledEvent{ID: id, Subscription: record, Day: day, Kind: kind})
		}
		for _, charge := range record.projectedCharges(first, last) {
			add(billingDay(charge), ScheduleCharge)
		}
		trial := record.TrialEndDate
		if trial != nil && trial.order() >= start.order() && trial.order() <= end.order() {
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

func (record Subscription) projectedCharges(first, last time.Time) []time.Time {
	anchor := record.RenewalDate.utcDate()
	if last.Before(anchor) {
		return nil
	}
	if record.Cycle == "once" || (record.AutoRenew != nil && !*record.AutoRenew) {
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
		Version *int `json:"version"`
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
	if document.Version != nil && *document.Version != 1 && *document.Version != backupVersion {
		if backup {
			return Ledger{}, errors.New("这个备份使用了其他版本的账本格式。")
		}
		return Ledger{}, errors.New("这个账本格式版本暂不受支持。")
	}
	if document.Subscriptions == nil || document.Budgets == nil {
		return Ledger{}, readError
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
	return validatePaymentMethod(record.PaymentMethod)
}

func (payment Payment) validate() error {
	if !validIdentifier(payment.ID) || !validIdentifier(payment.SubscriptionID) {
		return errors.New("支付记录的编号无效。")
	}
	if !validLedgerLabel(payment.SubscriptionName) {
		return errors.New("请填写支付记录的订阅名称，最多 100 个字符。")
	}
	if !payment.Date.valid() {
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
