package main

import (
	"fmt"
	"slices"
	"strings"
	"testing"
)

func TestLocalActionRulesValidatePortableRanges(t *testing.T) {
	minimum, trialMaximum, billMaximum := 1, 30, 180
	settings := LocalActionSettings{
		TrialLeadDays: &trialMaximum, BillLookbackDays: &billMaximum,
		DisabledKinds: []string{"missingDetails"},
		Dispositions: map[string]LocalActionDisposition{
			"backupIssue:2026-12-04": {Status: "snoozed", Date: "2026-12-04", Until: "2026-12-06"},
		},
	}
	if err := settings.validate(); err != nil {
		t.Fatal(err)
	}
	settings.TrialLeadDays, settings.BillLookbackDays = &minimum, &minimum
	if err := settings.validate(); err != nil {
		t.Fatal(err)
	}
	zero, beyond := 0, 181
	invalid := []LocalActionSettings{
		{TrialLeadDays: &zero}, {BillLookbackDays: &beyond},
		{DisabledKinds: []string{"anything"}}, {DisabledKinds: []string{"trialEnding", "trialEnding"}},
		{Dispositions: map[string]LocalActionDisposition{"nonAction:key": {Status: "handled", Date: "2026-12-04"}}},
		{Dispositions: map[string]LocalActionDisposition{"trialEnding: ": {Status: "handled", Date: "2026-12-04"}}},
		{Dispositions: map[string]LocalActionDisposition{"backupIssue:2026-12-04": {Status: "snoozed", Date: "2026-12-04", Until: "2026-12-04"}}},
	}
	for _, candidate := range invalid {
		if candidate.validate() == nil {
			t.Errorf("accepted invalid settings: %+v", candidate)
		}
	}
}

func TestActionProjectionSeparatesEvidenceTrialsAndCurrencies(t *testing.T) {
	today := BillingDay{Year: 2026, Month: 12, Day: 5}
	outside := BillingDay{Year: 2026, Month: 12, Day: 4}
	older := BillingDay{Year: 2026, Month: 9, Day: 8}
	trialEnd := BillingDay{Year: 2026, Month: 12, Day: 8}
	ledger := NewLedger()
	partial := actionTestSubscription(1, "部分支付", "USD", 300_000, "monthly", "active", today)
	zero := actionTestSubscription(2, "免费", "CNY", 0, "once", "active", today)
	trial := actionTestSubscription(3, "归档试用", "CNY", 350_000, "monthly", "active", trialEnd)
	trial.Archived = true
	trial.TrialEndDate = &trialEnd
	failed := actionTestSubscription(4, "旧失败", "USD", 100_000, "monthly", "cancelled", older)
	settled := actionTestSubscription(5, "旧失败已付", "USD", 100_000, "monthly", "cancelled", older)
	noReview := actionTestSubscription(6, "窗口以外", "CNY", 500, "once", "active", outside)
	ledger.Subscriptions = []Subscription{partial, zero, trial, failed, settled, noReview}
	ledger.Budgets = map[string]Amount{"CNY": 200_000, "USD": 999_000}
	ledger.BillingReviews = []BillingReview{
		{SubscriptionID: failed.ID, Date: older, Amount: failed.Amount, CurrencyCode: failed.CurrencyCode, State: "failed"},
		{SubscriptionID: settled.ID, Date: older, Amount: settled.Amount, CurrencyCode: settled.CurrencyCode, State: "failed"},
	}
	ledger.Payments = []Payment{
		{ID: actionTestID(12), SubscriptionID: partial.ID, SubscriptionName: partial.Name, Date: today, BillingDate: &today, Amount: 100_000, CurrencyCode: "USD", Kind: PaymentPaid},
		{ID: actionTestID(13), SubscriptionID: settled.ID, SubscriptionName: settled.Name, Date: today, BillingDate: &older, Amount: 100_000, CurrencyCode: "USD", Kind: PaymentPaid},
	}
	window := 1
	ledger.ActionCenter = &LocalActionSettings{BillLookbackDays: &window}
	result := computeActions(ledger, today, "写入失败")
	want := []string{
		"backupIssue:2026-12-05", "billUnconfirmed:" + partial.ID + ":2026-12-05",
		"paymentIssue:" + failed.ID + ":2026-09-08", "trialEnding:" + trial.ID + ":2026-12-08",
		"budgetExceeded:CNY:2026-12", "missingDetails:" + partial.ID,
	}
	got := make([]string, 0, len(result.Items))
	for _, item := range result.Items {
		got = append(got, item.ID)
	}
	if !slices.Equal(got, want) || result.Pending != 5 || result.Upcoming != 1 {
		t.Fatalf("action projection: got %v, pending %d, upcoming %d", got, result.Pending, result.Upcoming)
	}
	if !strings.Contains(result.Items[1].Detail, "部分支付") || result.Items[1].Priority == "high" {
		t.Fatalf("partial payment should require ordinary bill review: %+v", result.Items[1])
	}
	ledger.ActionCenter.Dispositions = map[string]LocalActionDisposition{
		result.Items[1].ID: {Status: "handled", Date: today.String()},
	}
	handled := computeActions(ledger, today, "写入失败")
	if handled.HandledThisMonth != 1 || handled.Pending != 4 || len(ledger.Payments) != 2 {
		t.Fatalf("handling a task should only remove the alert: %+v", handled)
	}
	bills := expectedBills(ledger, today, today, today, false)
	if !slices.ContainsFunc(bills, func(bill ExpectedBill) bool {
		return bill.SubscriptionID == partial.ID && bill.State == "partiallyPaid"
	}) {
		t.Fatalf("task handling changed the underlying bill state: %+v", bills)
	}
}

func TestActionBackupSnoozePersistsAcrossDays(t *testing.T) {
	ledger := NewLedger()
	ledger.ActionCenter = &LocalActionSettings{Dispositions: map[string]LocalActionDisposition{
		"backupIssue:2026-12-04": {Status: "snoozed", Date: "2026-12-04", Until: "2026-12-06"},
		"backupIssue:2026-12-07": {Status: "handled", Date: "2026-12-07"},
	}}
	latest := computeActions(ledger, BillingDay{Year: 2026, Month: 12, Day: 5}, "写入失败")
	if len(latest.Items) != 0 || latest.HandledThisMonth != 0 {
		t.Fatalf("snooze or future handled marker applied incorrectly: %+v", latest)
	}
	resumed := computeActions(ledger, BillingDay{Year: 2026, Month: 12, Day: 6}, "写入失败")
	if len(resumed.Items) != 1 || resumed.Items[0].ID != "backupIssue:2026-12-06" {
		t.Fatalf("backup task should return on its snooze date: %+v", resumed)
	}
}

func actionTestSubscription(number int, name, currency string, amount Amount, cycle, status string, date BillingDay) Subscription {
	return Subscription{ID: actionTestID(number), Name: name, CurrencyCode: currency, Amount: amount,
		Category: "other", Cycle: cycle, Status: status, RenewalDate: date}
}

func actionTestID(number int) string {
	return fmt.Sprintf("00000000-0000-4000-8000-%012d", number)
}
