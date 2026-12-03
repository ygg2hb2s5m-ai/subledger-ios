package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"testing/fstest"
	"time"
)

const (
	testHost   = "127.0.0.1:39521"
	testPath   = "/test-private-address/"
	testOrigin = "http://" + testHost
)

func testHandler(directory string, quit func()) http.Handler {
	return newAppHandler(openLedgerStore(directory), fstest.MapFS{
		"index.html": {Data: []byte("<h1>订阅账本</h1>")},
	}, testHost, testPath, quit)
}

func performRequest(handler http.Handler, method, path, expectedETag, payload string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(method, testOrigin+testPath+path, strings.NewReader(payload))
	request.Header.Set("If-Match", expectedETag)
	if payload != "" {
		request.Header.Set("Content-Type", "application/json")
	}
	reply := httptest.NewRecorder()
	handler.ServeHTTP(reply, request)
	return reply
}

func TestPortableHostScopesRequests(t *testing.T) {
	quit := false
	handler := testHandler(t.TempDir(), func() { quit = true })
	for _, test := range []struct {
		name, method, target, origin, site string
		status                             int
	}{
		{"private homepage", "GET", testOrigin + testPath, "", "", 200},
		{"missing private path", "GET", testOrigin + "/", "", "", 404},
		{"different hostname", "GET", "http://example.net" + testPath + "api/ledger", "", "", 404},
		{"different origin", "POST", testOrigin + testPath + "api/quit", "https://example.net", "", 403},
		{"different browser site", "POST", testOrigin + testPath + "api/quit", "", "cross-site", 403},
		{"quit needs POST", "GET", testOrigin + testPath + "api/quit", "", "", 405},
	} {
		t.Run(test.name, func(t *testing.T) {
			request := httptest.NewRequest(test.method, test.target, nil)
			request.Header.Set("Origin", test.origin)
			request.Header.Set("Sec-Fetch-Site", test.site)
			reply := httptest.NewRecorder()
			handler.ServeHTTP(reply, request)
			if reply.Code != test.status {
				t.Fatalf("got status %d, want %d (%s)", reply.Code, test.status, reply.Body)
			}
			if reply.Header().Get("Referrer-Policy") != "no-referrer" {
				t.Fatal("private access address could be sent as a referrer")
			}
		})
	}
	if quit {
		t.Fatal("a rejected request stopped the server")
	}
	reply := performRequest(handler, "POST", "api/quit", "", "")
	if reply.Code != 204 || !quit {
		t.Fatalf("authorized exit returned %d, requested shutdown: %t", reply.Code, quit)
	}
}

func TestPortableHostPersistsOnlyTheCurrentRevision(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	first := performRequest(handler, "GET", "api/ledger", "", "")
	oldTag := first.Header().Get("ETag")
	if first.Code != 200 || oldTag == "" {
		t.Fatalf("could not read initial ledger: %d %q", first.Code, oldTag)
	}
	data := `{"subscriptions":[],"budgets":{"CNY":23.4567}}`
	if reply := performRequest(handler, "PUT", "api/ledger", "", data); reply.Code != 428 {
		t.Fatalf("PUT without If-Match returned %d", reply.Code)
	}
	updated := performRequest(handler, "PUT", "api/ledger", oldTag, data)
	if updated.Code != 200 || updated.Header().Get("ETag") == oldTag {
		t.Fatalf("save failed: %d %s", updated.Code, updated.Body)
	}
	if reply := performRequest(handler, "PUT", "api/ledger", oldTag, `{"subscriptions":[],"budgets":{"CNY":99}}`); reply.Code != 412 {
		t.Fatalf("stale save returned %d", reply.Code)
	}
	restarted := testHandler(directory, func() {})
	backup := performRequest(restarted, "GET", "api/backup", "", "")
	if backup.Code != 200 || !strings.Contains(backup.Header().Get("Content-Disposition"), "attachment") {
		t.Fatalf("could not download persisted ledger: %d %s", backup.Code, backup.Body)
	}
	read, err := DecodeBackup(backup.Body)
	if err != nil || read.Budgets["CNY"].String() != "23.4567" {
		t.Fatalf("unexpected saved backup: %+v %v", read, err)
	}
	if reply := performRequest(restarted, "GET", "api/csv", "", ""); reply.Code != 200 || !strings.HasPrefix(reply.Header().Get("Content-Type"), "text/csv") {
		t.Fatalf("CSV export returned %d %q", reply.Code, reply.Header().Get("Content-Type"))
	}
}

func TestPaymentHistorySurvivesLedgerEditsAndBackupRollback(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	initial := performRequest(handler, "GET", "api/ledger", "", "")
	initialTag := initial.Header().Get("ETag")
	preview := performRequest(handler, "POST", "api/backup/preview", "", paymentBackupFixture)
	if preview.Code != 200 || !strings.Contains(preview.Body.String(), `"payments":2`) {
		t.Fatalf("backup preview did not describe payments: %d %s", preview.Code, preview.Body)
	}
	imported := performRequest(handler, "POST", "api/backup", initialTag, paymentBackupFixture)
	if imported.Code != 200 {
		t.Fatalf("could not restore payment backup: %d %s", imported.Code, imported.Body)
	}
	csv := performRequest(handler, "GET", "api/payments.csv", "", "")
	if csv.Code != 200 || !strings.Contains(csv.Header().Get("Content-Disposition"), "SubLedger-payments.csv") || !strings.Contains(csv.Body.String(), "8.4501") {
		t.Fatalf("could not download accurate payments: %d %s", csv.Code, csv.Body)
	}
	const emptyLedger = `{"subscriptions":[],"budgets":{}}`
	const clearedLedger = `{"subscriptions":[],"budgets":{},"payments":[]}`
	if stale := performRequest(handler, "PUT", "api/ledger", initialTag, clearedLedger); stale.Code != 412 {
		t.Fatalf("stale edits could change payment history: %d %s", stale.Code, stale.Body)
	}
	removed := performRequest(handler, "PUT", "api/ledger", imported.Header().Get("ETag"), emptyLedger)
	if removed.Code != 200 {
		t.Fatalf("could not delete the subscription: %d %s", removed.Code, removed.Body)
	}

	restarted := testHandler(directory, func() {})
	backup := performRequest(restarted, "GET", "api/backup", "", "")
	persisted, err := DecodeBackup(bytes.NewReader(backup.Body.Bytes()))
	if backup.Code != 200 || err != nil || !strings.Contains(backup.Body.String(), `"version": 5`) || len(persisted.Subscriptions) != 0 || len(persisted.Payments) != 2 {
		t.Fatalf("edited ledger did not persist its detached history as v5: %d %s (%v)", backup.Code, backup.Body, err)
	}
	current := performRequest(restarted, "GET", "api/ledger", "", "")
	legacy := performRequest(restarted, "POST", "api/backup", current.Header().Get("ETag"), iOSBackupFixture)
	if legacy.Code != 200 || strings.Contains(legacy.Body.String(), `"payments"`) {
		t.Fatalf("legacy restore did not replace the full dataset: %d %s", legacy.Code, legacy.Body)
	}
	undone := performRequest(restarted, "POST", "api/backup/rollback", legacy.Header().Get("ETag"), "")
	rolledBack, err := DecodeLedger(undone.Body)
	if undone.Code != 200 || err != nil || len(rolledBack.Subscriptions) != 0 || len(rolledBack.Payments) != 2 || rolledBack.Payments[1].Amount != 84_501 {
		t.Fatalf("rollback did not recover the detached history: %d %+v (%v)", undone.Code, rolledBack, err)
	}
	cleared := performRequest(restarted, "PUT", "api/ledger", undone.Header().Get("ETag"), clearedLedger)
	if cleared.Code != 200 || strings.Contains(cleared.Body.String(), `"payments"`) {
		t.Fatalf("explicit empty payment list failed: %d %s", cleared.Code, cleared.Body)
	}
}

func TestHomeViewPreferencePersistsIndependentlyOfTheLedger(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	initial := performRequest(handler, "GET", "api/ledger", "", "")
	backup := performRequest(handler, "GET", "api/backup", "", "")
	matchesPreference := func(reply *httptest.ResponseRecorder, home, density string) bool {
		var prefs appPreferences
		return reply.Code == 200 && json.Unmarshal(reply.Body.Bytes(), &prefs) == nil &&
			prefs.HomeView == home && prefs.CardDensity == density && prefs.CardDeleteEffect == "shred"
	}
	if get := performRequest(handler, "GET", "api/preferences", "", ""); !matchesPreference(get, "dashboard", "standard") {
		t.Fatalf("default home view was not the dashboard: %d %s", get.Code, get.Body)
	}
	if saved := performRequest(handler, "PUT", "api/preferences", "", `{"homeView":"deck"}`); saved.Code != 200 {
		t.Fatalf("could not save the chosen home: %d %s", saved.Code, saved.Body)
	}
	if saved := performRequest(handler, "PUT", "api/preferences", "", `{"cardDensity":"spacious"}`); !matchesPreference(saved, "deck", "spacious") {
		t.Fatalf("could not save density without changing the chosen home: %d %s", saved.Code, saved.Body)
	}
	if saved := performRequest(handler, "PUT", "api/preferences", "", `{"homeView":"deck"}`); !matchesPreference(saved, "deck", "spacious") {
		t.Fatalf("legacy home change erased density: %d %s", saved.Code, saved.Body)
	}
	if saved := performRequest(handler, "PUT", "api/preferences", "", `{"homeView":"calendar"}`); !matchesPreference(saved, "calendar", "spacious") {
		t.Fatalf("could not save calendar as the launch page: %d %s", saved.Code, saved.Body)
	}
	if invalid := performRequest(handler, "PUT", "api/preferences", "", `{"homeView":"settings","cardDensity":"standard"}`); invalid.Code != 400 {
		t.Fatalf("unexpected home view was accepted: %d %s", invalid.Code, invalid.Body)
	}
	if current := performRequest(handler, "GET", "api/ledger", "", ""); current.Header().Get("ETag") != initial.Header().Get("ETag") {
		t.Fatal("changing the default view invalidated the active ledger revision")
	}
	if current := performRequest(handler, "GET", "api/backup", "", ""); current.Body.String() != backup.Body.String() {
		t.Fatal("the default view affected the contents of the ledger backup")
	}
	restarted := testHandler(directory, func() {})
	if get := performRequest(restarted, "GET", "api/preferences", "", ""); !matchesPreference(get, "calendar", "spacious") {
		t.Fatalf("chosen home view did not survive a process restart: %d %s", get.Code, get.Body)
	}
}

func TestAppLanguagePreferenceMigratesAndPersistsIndependentlyOfTheLedger(t *testing.T) {
	directory := t.TempDir()
	preferencesFile := filepath.Join(directory, "preferences.json")
	if err := os.WriteFile(preferencesFile, []byte(`{"homeView":"deck","cardDensity":"spacious"}`), 0600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	readPreference := func(reply *httptest.ResponseRecorder, language string) {
		t.Helper()
		var prefs appPreferences
		if reply.Code != 200 || json.Unmarshal(reply.Body.Bytes(), &prefs) != nil ||
			prefs.AppLanguage != language || prefs.HomeView != "deck" || prefs.CardDensity != "spacious" {
			t.Fatalf("expected language %q and legacy preferences, got %d %s", language, reply.Code, reply.Body)
		}
	}
	readPreference(performRequest(handler, "GET", "api/preferences", "", ""), "system")
	before := performRequest(handler, "GET", "api/backup", "", "")
	for _, locale := range []string{"zh-Hans", "zh-Hant", "en", "es", "fr", "de", "pt-BR", "ja", "ko", "hi", "id", "ru", "ar"} {
		body := `{"appLanguage":"` + locale + `"}`
		readPreference(performRequest(handler, "PUT", "api/preferences", "", body), locale)
	}
	if rejected := performRequest(handler, "PUT", "api/preferences", "", `{"appLanguage":"xx"}`); rejected.Code != 400 {
		t.Fatalf("unsupported locale was accepted: %d %s", rejected.Code, rejected.Body)
	}
	restarted := testHandler(directory, func() {})
	readPreference(performRequest(restarted, "GET", "api/preferences", "", ""), "ar")
	readPreference(performRequest(restarted, "PUT", "api/preferences", "", `{"appLanguage":"system"}`), "system")
	after := performRequest(restarted, "GET", "api/backup", "", "")
	if before.Code != 200 || after.Code != 200 || after.Body.String() != before.Body.String() {
		t.Fatal("changing the app language affected the contents of the ledger backup")
	}
}

func TestAppearancePreferenceMigrationAndUpdate(t *testing.T) {
	directory := t.TempDir()
	path := filepath.Join(directory, "preferences.json")
	legacy := []byte(`{"appLanguage":"ja","homeView":"deck","cardDensity":"compact","cardSounds":true}`)
	if err := os.WriteFile(path, legacy, 0600); err != nil {
		t.Fatal(err)
	}

	handler := testHandler(directory, func() {})
	initial := performRequest(handler, "GET", "api/ledger", "", "")
	backup := performRequest(handler, "GET", "api/backup", "", "")
	checkAppearance := func(t *testing.T, reply *httptest.ResponseRecorder, mode string, sounds bool) {
		t.Helper()
		var preferences appPreferences
		if reply.Code != 200 || json.Unmarshal(reply.Body.Bytes(), &preferences) != nil ||
			preferences.AppearanceMode != mode || preferences.AppLanguage != "ja" ||
			preferences.HomeView != "deck" || preferences.CardDensity != "compact" || preferences.CardSounds != sounds {
			t.Fatalf("expected %q appearance and retained display preferences, received %d %s", mode, reply.Code, reply.Body)
		}
	}

	t.Run("legacy settings follow system", func(t *testing.T) {
		checkAppearance(t, performRequest(handler, "GET", "api/preferences", "", ""), "system", true)
	})
	t.Run("appearance and other display changes are independent", func(t *testing.T) {
		checkAppearance(t, performRequest(handler, "PUT", "api/preferences", "", `{"appearanceMode":"dark"}`), "dark", true)
		checkAppearance(t, performRequest(handler, "PUT", "api/preferences", "", `{"cardSounds":false}`), "dark", false)
	})
	t.Run("invalid appearance is rejected without a partial write", func(t *testing.T) {
		rejected := performRequest(handler, "PUT", "api/preferences", "", `{"appearanceMode":"automatic","cardSounds":true}`)
		if rejected.Code != http.StatusBadRequest {
			t.Fatalf("invalid appearance returned %d %s", rejected.Code, rejected.Body)
		}
		checkAppearance(t, performRequest(handler, "GET", "api/preferences", "", ""), "dark", false)
	})
	t.Run("restart and return to system", func(t *testing.T) {
		handler = testHandler(directory, func() {})
		checkAppearance(t, performRequest(handler, "GET", "api/preferences", "", ""), "dark", false)
		checkAppearance(t, performRequest(handler, "PUT", "api/preferences", "", `{"appearanceMode":"light"}`), "light", false)
		checkAppearance(t, performRequest(handler, "PUT", "api/preferences", "", `{"appearanceMode":"system"}`), "system", false)
	})
	t.Run("appearance is not exported with the ledger", func(t *testing.T) {
		current := performRequest(handler, "GET", "api/ledger", "", "")
		exported := performRequest(handler, "GET", "api/backup", "", "")
		if initial.Code != 200 || current.Code != 200 || initial.Header().Get("ETag") != current.Header().Get("ETag") ||
			backup.Code != 200 || exported.Code != 200 || !bytes.Equal(backup.Body.Bytes(), exported.Body.Bytes()) {
			t.Fatal("changing appearance modified the ledger revision or backup")
		}
	})
}

func TestLifecycleHistoryFollowsCommittedEditsAndSurvivesRestart(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	initial := performRequest(handler, "GET", "api/ledger", "", "")
	preview := performRequest(handler, "POST", "api/backup/preview", "", lifecycleBackupFixture)
	if preview.Code != 200 || !strings.Contains(preview.Body.String(), `"billingReviews":1`) || !strings.Contains(preview.Body.String(), `"lifecycleEvents":1`) {
		t.Fatalf("v3 backup preview returned %d %s", preview.Code, preview.Body)
	}
	backupWithReason := strings.TrimSuffix(lifecycleBackupFixture, "}") + `,"changeReason":123}`
	imported := performRequest(handler, "POST", "api/backup", initial.Header().Get("ETag"), backupWithReason)
	read := func(reply *httptest.ResponseRecorder) Ledger {
		t.Helper()
		ledger, err := DecodeLedger(bytes.NewReader(reply.Body.Bytes()))
		if reply.Code != 200 || err != nil {
			t.Fatalf("could not read ledger: %d %s (%v)", reply.Code, reply.Body, err)
		}
		return ledger
	}
	update := read(imported)
	if len(update.LifecycleEvents) != 1 || update.LifecycleEvents[0].Source != "imported" {
		t.Fatal("import created or rewrote existing history")
	}
	update.Subscriptions[0].Archived = false
	update.Subscriptions[0].Amount = 300_001
	update.Subscriptions[0].Lifecycle = nil
	update.BillingReviews[0].State = "skipped"
	refund := update.Payments[0]
	refund.ID = "EE119B52-30E5-41E3-900A-0584F88E0899"
	refund.Kind = PaymentRefund
	refund.Amount = 1_001
	update.Payments = append(update.Payments, refund)
	forgedEvent := update.LifecycleEvents[0]
	forgedEvent.ID = "47CA1229-F701-48CB-9DD9-5F71BB79E85D"
	update.LifecycleEvents = []LifecycleEvent{forgedEvent}
	data, err := json.Marshal(update)
	if err != nil {
		t.Fatal(err)
	}
	change := strings.TrimSuffix(string(data), "}")
	invalid := performRequest(handler, "PUT", "api/ledger", imported.Header().Get("ETag"), change+`,"changeReason":"`+strings.Repeat("字", 501)+`"}`)
	if invalid.Code != 400 {
		t.Fatalf("accepted a reason longer than 500 characters: %d", invalid.Code)
	}
	updated := performRequest(handler, "PUT", "api/ledger", imported.Header().Get("ETag"), change+`,"changeReason":"  与服务商确认权益期限  "}`)
	committed := read(updated)
	if committed.Subscriptions[0].Lifecycle == nil || committed.BillingReviews[0].State != "skipped" || len(committed.Payments) != 2 {
		t.Fatalf("edit lost data or omitted lifecycle fields: %+v", committed)
	}
	kinds := []string{"paid", "archived", "priceChanged", "reviewed", "refund"}
	if len(committed.LifecycleEvents) != len(kinds) || committed.LifecycleEvents[0].ID == forgedEvent.ID {
		t.Fatalf("existing or generated history was overwritten: %+v", committed.LifecycleEvents)
	}
	for i, event := range committed.LifecycleEvents {
		if event.Kind != kinds[i] || (i > 0 && (event.Source != "user" || event.Before == nil && i < 4)) {
			t.Fatalf("unexpected event %d: %+v", i, event)
		}
	}
	if edited := committed.LifecycleEvents[2]; edited.Note == nil || *edited.Note != "与服务商确认权益期限" ||
		strings.Contains(updated.Body.String(), `"changeReason"`) || committed.LifecycleEvents[3].Note != nil {
		t.Fatal("the transient reason was not trimmed and recorded only on the subscription history")
	}
	if recordedRefund := committed.LifecycleEvents[4]; recordedRefund.LinkedPaymentID == nil || *recordedRefund.LinkedPaymentID != refund.ID {
		t.Fatal("refund history did not link to the actual record")
	}
	unchanged := performRequest(handler, "PUT", "api/ledger", updated.Header().Get("ETag"), updated.Body.String())
	if got := read(unchanged).LifecycleEvents; len(got) != len(kinds) {
		t.Fatalf("a no-op edit generated duplicate history: %+v", got)
	}
	const removeSubscription = `{"subscriptions":[],"budgets":{}}`
	stale := performRequest(handler, "PUT", "api/ledger", updated.Header().Get("ETag"), removeSubscription)
	if stale.Code != 412 {
		t.Fatalf("cached editor could write after revision changed: %d", stale.Code)
	}
	removed := performRequest(handler, "PUT", "api/ledger", unchanged.Header().Get("ETag"), removeSubscription)
	if got := read(removed).LifecycleEvents; len(got) != len(kinds)+1 || got[len(kinds)].Kind != "removed" {
		t.Fatalf("subscription removal was not recorded: %+v", got)
	}
	restarted := testHandler(directory, func() {})
	current := performRequest(restarted, "GET", "api/ledger", "", "")
	persisted := read(current)
	if len(persisted.Subscriptions) != 0 || len(persisted.BillingReviews) != 1 || len(persisted.Payments) != 2 || len(persisted.LifecycleEvents) != len(kinds)+1 {
		t.Fatalf("restart lost detached records: %+v", persisted)
	}
	legacy := performRequest(restarted, "POST", "api/backup", current.Header().Get("ETag"), paymentBackupFixture)
	if got := read(legacy); len(got.LifecycleEvents) != 0 || len(got.BillingReviews) != 0 {
		t.Fatal("restoring v2 unexpectedly generated or kept v3 history")
	}
	undo := performRequest(restarted, "POST", "api/backup/rollback", legacy.Header().Get("ETag"), "")
	if got := read(undo); len(got.LifecycleEvents) != len(kinds)+1 || got.LifecycleEvents[4].ID != committed.LifecycleEvents[4].ID || len(got.BillingReviews) != 1 {
		t.Fatal("backup undo did not restore the original history and review")
	}
}

func forecastTestHandler(t *testing.T) http.Handler {
	t.Helper()
	directory := t.TempDir()
	now := time.Now()
	ledger := NewLedger()
	ledger.Subscriptions = []Subscription{{
		ID: "2ac1788d-8f33-4b56-9b9a-d8deb97769f1", Name: "Calendar test subscription",
		Amount: 250000, CurrencyCode: "CNY", Category: "other", Cycle: "monthly", Status: "active",
		RenewalDate: BillingDay{Year: now.Year(), Month: int(now.Month()), Day: 1},
	}}
	data, err := EncodeBackup(ledger)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, "ledger.json"), data, 0o600); err != nil {
		t.Fatal(err)
	}
	return testHandler(directory, func() {})
}

func TestForecastCalendarDownloadsAnAttachment(t *testing.T) {
	handler := forecastTestHandler(t)
	calendar := performRequest(handler, "GET", "api/calendar.ics", "", "")
	if calendar.Code != 200 || calendar.Header().Get("Content-Type") != "text/calendar; charset=utf-8" ||
		!strings.Contains(calendar.Header().Get("Content-Disposition"), "SubLedger-90-days.ics") ||
		!strings.Contains(calendar.Body.String(), "BEGIN:VEVENT\r\n") {
		t.Fatalf("unexpected calendar attachment: %d %s", calendar.Code, calendar.Body)
	}
	if reply := performRequest(handler, "POST", "api/calendar.ics", "", ""); reply.Code != 405 {
		t.Fatalf("calendar export accepted POST: %d", reply.Code)
	}
}

func TestForecastCSVMatchesTheUpcomingLedger(t *testing.T) {
	handler := forecastTestHandler(t)
	forecast := performRequest(handler, "GET", "api/forecast.csv", "", "")
	if forecast.Code != 200 || forecast.Header().Get("Content-Type") != "text/csv; charset=utf-8" ||
		!strings.Contains(forecast.Header().Get("Content-Disposition"), "SubLedger-90-days.csv") ||
		!strings.HasPrefix(forecast.Body.String(), "\uFEFF") ||
		!strings.Contains(forecast.Body.String(), "Calendar test subscription") {
		t.Fatalf("unexpected forecast attachment: %d %s", forecast.Code, forecast.Body)
	}
	directory := t.TempDir()
	if err := os.WriteFile(filepath.Join(directory, "ledger.json"), []byte("unreadable"), 0o600); err != nil {
		t.Fatal(err)
	}
	if reply := performRequest(testHandler(directory, func() {}), "GET", "api/forecast.csv", "", ""); reply.Code != 409 {
		t.Fatalf("unreadable ledger forecast returned %d", reply.Code)
	}
}

func TestCorruptFileRequiresAValidExplicitRestore(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	if err := os.WriteFile(file, []byte("invalid backup"), 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	if reply := performRequest(handler, "GET", "api/ledger", "", ""); reply.Code != 409 {
		t.Fatalf("corrupt ledger returned %d", reply.Code)
	}
	status := performRequest(handler, "GET", "api/status", "", "")
	if status.Code != 200 || !strings.Contains(status.Body.String(), `"storageState":"unreadable"`) {
		t.Fatalf("corruption status missing: %d %s", status.Code, status.Body)
	}
	if reply := performRequest(handler, "POST", "api/backup", "*", `{"version":6,"subscriptions":[],"budgets":{}}`); reply.Code != 400 {
		t.Fatalf("invalid restore returned %d", reply.Code)
	}
	if reply := performRequest(handler, "PUT", "api/ledger", "*", `{"subscriptions":[],"budgets":{}}`); reply.Code != 409 {
		t.Fatalf("ordinary save overwriting corrupt file returned %d", reply.Code)
	}
	if raw, err := os.ReadFile(file); err != nil || string(raw) != "invalid backup" {
		t.Fatalf("the corrupt file was changed: %q %v", raw, err)
	}
	valid := `{"version":1,"subscriptions":[],"budgets":{"CNY":14}}`
	if reply := performRequest(handler, "POST", "api/backup", "*", valid); reply.Code != 200 {
		t.Fatalf("valid explicit restore returned %d %s", reply.Code, reply.Body)
	}
	if reply := performRequest(handler, "POST", "api/backup", "*", valid); reply.Code != 412 {
		t.Fatalf("repeated recovery would overwrite recovered data: %d", reply.Code)
	}
	read, _, err := readLedgerFile(file)
	if err != nil || read.Budgets["CNY"].String() != "14" {
		t.Fatalf("recovered ledger was not persisted: %+v %v", read, err)
	}
	archives, err := filepath.Glob(filepath.Join(directory, "ledger-unreadable-*.json"))
	if err != nil || len(archives) != 1 {
		t.Fatalf("original damaged file was not retained: %v %v", archives, err)
	}
	if raw, err := os.ReadFile(archives[0]); err != nil || string(raw) != "invalid backup" {
		t.Fatalf("damaged file was not retained exactly: %q %v", raw, err)
	}
	status = performRequest(handler, "GET", "api/status", "", "")
	if !strings.Contains(status.Body.String(), `"rollbackAvailable":false`) {
		t.Fatalf("a damaged source must not be offered as an undo: %s", status.Body)
	}
}

func TestWritesProtectTheNewContentsOfAnExternallyModifiedFile(t *testing.T) {
	const initial = `{"version":1,"subscriptions":[],"budgets":{"CNY":11}}`
	const changed = `{"version":1,"subscriptions":[],"budgets":{"CNY":12}}`
	for _, test := range []struct {
		name, original, external, method, endpoint, request string
	}{
		{"existing modified ledger", initial, changed, "PUT", "api/ledger", `{"subscriptions":[],"budgets":{}}`},
		{"new ledger created while open", "", changed, "PUT", "api/ledger", `{"subscriptions":[],"budgets":{}}`},
		{"original ledger removed while open", initial, "", "PUT", "api/ledger", `{"subscriptions":[],"budgets":{}}`},
		{"corrupt original repaired in another program", "damaged", changed, "POST", "api/backup", initial},
	} {
		t.Run(test.name, func(t *testing.T) {
			directory := t.TempDir()
			file := filepath.Join(directory, "ledger.json")
			var oldTime time.Time
			if test.original != "" {
				if err := os.WriteFile(file, []byte(test.original), 0o600); err != nil {
					t.Fatal(err)
				}
				info, err := os.Stat(file)
				if err != nil {
					t.Fatal(err)
				}
				oldTime = info.ModTime()
			}
			handler := testHandler(directory, func() {})
			etag := performRequest(handler, "GET", "api/ledger", "", "").Header().Get("ETag")
			if etag == "" {
				etag = "*"
			}
			if test.external == "" {
				if err := os.Remove(file); err != nil {
					t.Fatal(err)
				}
			} else {
				if err := os.WriteFile(file, []byte(test.external), 0o600); err != nil {
					t.Fatal(err)
				}
				if !oldTime.IsZero() {
					if err := os.Chtimes(file, oldTime, oldTime); err != nil {
						t.Fatal(err)
					}
				}
			}
			reply := performRequest(handler, test.method, test.endpoint, etag, test.request)
			if reply.Code != 409 || !strings.Contains(reply.Body.String(), staleDisk) {
				t.Fatalf("save missed the external disk change: %d %s", reply.Code, reply.Body)
			}
			actual, err := os.ReadFile(file)
			if test.external == "" && errors.Is(err, os.ErrNotExist) {
				return
			}
			if err != nil || string(actual) != test.external {
				t.Fatalf("externally changed file was overwritten: %q %v", actual, err)
			}
		})
	}
}

func TestReloadRefreshesTheLedgerAndInvalidatesStaleEditors(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	const original = `{"version":1,"subscriptions":[],"budgets":{"CNY":61}}`
	const external = `{"version":1,"subscriptions":[],"budgets":{"CNY":63}}`
	if err := os.WriteFile(file, []byte(original), 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	first := performRequest(handler, "GET", "api/ledger", "", "")
	tag := first.Header().Get("ETag")
	unchanged := performRequest(handler, "POST", "api/reload", "", "")
	if unchanged.Code != 200 || unchanged.Header().Get("ETag") != tag {
		t.Fatalf("reloading unchanged bytes rotated the revision: %d %s", unchanged.Code, unchanged.Body)
	}
	if err := os.WriteFile(file, []byte(external), 0o600); err != nil {
		t.Fatal(err)
	}
	reloaded := performRequest(handler, "POST", "api/reload", "", "")
	if reloaded.Code != 200 || reloaded.Header().Get("ETag") == tag || !strings.Contains(reloaded.Body.String(), `"CNY":63`) {
		t.Fatalf("reload failed to read the external ledger: %d %s", reloaded.Code, reloaded.Body)
	}
	if reply := performRequest(handler, "PUT", "api/ledger", tag, first.Body.String()); reply.Code != 412 {
		t.Fatalf("an editor holding the old file revision could still save: %d", reply.Code)
	}
	if data, err := os.ReadFile(file); err != nil || string(data) != external {
		t.Fatalf("reload rewrote the external file: %q %v", data, err)
	}
	if err := os.Remove(file); err != nil {
		t.Fatal(err)
	}
	if reply := performRequest(handler, "POST", "api/reload", "", ""); reply.Code != 409 {
		t.Fatalf("missing existing ledger was silently reset: %d %s", reply.Code, reply.Body)
	}
	status := performRequest(handler, "GET", "api/status", "", "")
	if !strings.Contains(status.Body.String(), `"storageState":"unreadable"`) {
		t.Fatalf("reload did not report the now missing file: %s", status.Body)
	}
	if _, err := os.Stat(file); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("reload recreated the missing file: %v", err)
	}
}

func TestReloadPermanentlyRetiresUndoAfterAnExternalReplacement(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	handler := testHandler(directory, func() {})
	tag := performRequest(handler, "GET", "api/ledger", "", "").Header().Get("ETag")
	imported := performRequest(handler, "POST", "api/backup", tag, iOSBackupFixture)
	if imported.Code != 200 || imported.Header().Get(rollbackHeader) != "true" {
		t.Fatalf("could not prepare a rollback: %d %s", imported.Code, imported.Body)
	}
	importedBytes, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	const outsideChange = `{"version":1,"subscriptions":[],"budgets":{"CNY":75}}`
	if err := os.WriteFile(file, []byte(outsideChange), 0o600); err != nil {
		t.Fatal(err)
	}
	reloaded := performRequest(handler, "POST", "api/reload", "", "")
	if reloaded.Code != 200 || reloaded.Header().Get(rollbackHeader) != "false" {
		t.Fatalf("external replacement did not expire rollback: %d %s", reloaded.Code, reloaded.Body)
	}
	if raw, err := os.ReadFile(file); err != nil || string(raw) != outsideChange {
		t.Fatalf("external reload altered the active ledger: %q %v", raw, err)
	}
	if err := os.WriteFile(file, importedBytes, 0o600); err != nil {
		t.Fatal(err)
	}
	restarted := testHandler(directory, func() {})
	read := performRequest(restarted, "GET", "api/ledger", "", "")
	if read.Code != 200 || read.Header().Get(rollbackHeader) != "false" {
		t.Fatalf("expired undo came back after restoring identical bytes: %d %s", read.Code, read.Body)
	}
}

func TestRawRecoveryDownloadsTheExactUnreadableOriginal(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	original := []byte{0xff, 0, 'J', 'S', 'O', 'N', '\n'}
	if err := os.WriteFile(file, original, 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	response := performRequest(handler, "GET", "api/recovery/raw", "", "")
	if response.Code != 200 || response.Header().Get("Content-Type") != "application/octet-stream" ||
		!strings.Contains(response.Header().Get("Content-Disposition"), "SubLedger-unreadable-ledger.json") ||
		!bytes.Equal(response.Body.Bytes(), original) {
		t.Fatalf("raw recovery changed the bytes: %d %q", response.Code, response.Body.Bytes())
	}
	if actual, err := os.ReadFile(file); err != nil || !bytes.Equal(actual, original) {
		t.Fatalf("raw download modified the ledger file: %q %v", actual, err)
	}
	const replacement = `{"version":1,"subscriptions":[],"budgets":{}}`
	if err := os.WriteFile(file, []byte(replacement), 0o600); err != nil {
		t.Fatal(err)
	}
	if next := performRequest(handler, "GET", "api/recovery/raw", "", ""); next.Code != 409 {
		t.Fatalf("raw recovery exposed a replacement file: %d", next.Code)
	}
	if next := performRequest(testHandler(directory, func() {}), "GET", "api/recovery/raw", "", ""); next.Code != 409 {
		t.Fatalf("raw recovery exposed a readable ledger: %d", next.Code)
	}
}

func TestRawRecoveryAndRestoreDoNotFollowAnUnrelatedLinkedFile(t *testing.T) {
	directory, outside := t.TempDir(), t.TempDir()
	other := filepath.Join(outside, "private-data")
	const protected = "unrelated file contents"
	if err := os.WriteFile(other, []byte(protected), 0o600); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(directory, "ledger.json")
	if err := os.Symlink(other, file); err != nil {
		if runtime.GOOS == "windows" {
			t.Skipf("creating a file symbolic link requires Windows permission: %v", err)
		}
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	if reply := performRequest(handler, "GET", "api/recovery/raw", "", ""); reply.Code != 409 {
		t.Fatalf("raw recovery followed a link: %d", reply.Code)
	}
	const valid = `{"version":1,"subscriptions":[],"budgets":{}}`
	if reply := performRequest(handler, "POST", "api/backup", "*", valid); reply.Code != 500 {
		t.Fatalf("restore replaced a linked unreadable ledger: %d %s", reply.Code, reply.Body)
	}
	if raw, err := os.ReadFile(other); err != nil || string(raw) != protected {
		t.Fatalf("the unrelated file was changed: %q %v", raw, err)
	}
	if info, err := os.Lstat(file); err != nil || info.Mode()&os.ModeSymlink == 0 {
		t.Fatalf("restore altered the link: %v %v", info, err)
	}
}

func TestDiagnosticsContainsOnlyShareableFields(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	if err := os.WriteFile(file, []byte(iOSBackupFixture), 0o600); err != nil {
		t.Fatal(err)
	}
	expected := map[string]any{
		"appVersion": appVersion, "storageState": "ready", "subscriptionCount": float64(2),
		"budgetCount": float64(2), "rollbackAvailable": false,
	}
	check := func() {
		t.Helper()
		handler := testHandler(directory, func() {})
		reply := performRequest(handler, "GET", "api/diagnostics", "", "")
		var data map[string]any
		if reply.Code != 200 || json.Unmarshal(reply.Body.Bytes(), &data) != nil || len(data) != len(expected) {
			t.Fatalf("diagnostics exposed additional data: %d %s", reply.Code, reply.Body)
		}
		for key, want := range expected {
			if actual, exists := data[key]; !exists || actual != want {
				t.Fatalf("unexpected diagnostic field %s: %v", key, actual)
			}
		}
	}
	check()
	if err := os.WriteFile(file, []byte("private, unreadable ledger contents"), 0o600); err != nil {
		t.Fatal(err)
	}
	expected["storageState"] = "unreadable"
	expected["subscriptionCount"], expected["budgetCount"] = nil, nil
	check()
}

func TestBackupPreviewValidatesWithoutReplacingTheLedger(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	const existing = `{"version":1,"subscriptions":[],"budgets":{"CNY":16}}`
	if err := os.WriteFile(file, []byte(existing), 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	initial := performRequest(handler, "GET", "api/ledger", "", "")
	preview := performRequest(handler, "POST", "api/backup/preview", "", iOSBackupFixture)
	const expected = `{"subscriptions":2,"budgets":2,"statusCounts":{"active":1,"cancelled":0,"completed":0,"paused":1},"currencyCounts":{"CNY":1,"JPY":1},"changes":{"subscriptions":{"added":2,"updated":0,"removed":0},"payments":{"added":0,"updated":0,"removed":0},"budgets":{"added":1,"updated":1,"removed":0}}}`
	if preview.Code != 200 || strings.TrimSpace(preview.Body.String()) != expected {
		t.Fatalf("preview returned %d %s", preview.Code, preview.Body)
	}
	if reply := performRequest(handler, "POST", "api/backup/preview", "", `{"version":99,"subscriptions":[],"budgets":{}}`); reply.Code != 400 {
		t.Fatalf("invalid backup preview returned %d", reply.Code)
	}
	request := httptest.NewRequest("POST", testOrigin+testPath+"api/backup/preview", nil)
	request.Header.Set("Content-Type", "application/json")
	request.ContentLength = maxLedgerSize + 1
	oversized := httptest.NewRecorder()
	handler.ServeHTTP(oversized, request)
	if oversized.Code != 413 {
		t.Fatalf("oversized preview returned %d", oversized.Code)
	}
	read := performRequest(handler, "GET", "api/ledger", "", "")
	if read.Code != 200 || read.Header().Get("ETag") != initial.Header().Get("ETag") || read.Body.String() != initial.Body.String() {
		t.Fatalf("preview altered the active ledger: %d %s", read.Code, read.Body)
	}
	if raw, err := os.ReadFile(file); err != nil || string(raw) != existing {
		t.Fatalf("preview altered the on-disk ledger: %q %v", raw, err)
	}
}

func TestRestoreUndoRetainsThePreviousSnapshotAndWorksOnceAfterRestart(t *testing.T) {
	directory := t.TempDir()
	file := filepath.Join(directory, "ledger.json")
	const original = `{"version":1,"budgets":{"CNY":41.5},"subscriptions":[]}`
	if err := os.WriteFile(file, []byte(original), 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	initialTag := performRequest(handler, "GET", "api/ledger", "", "").Header().Get("ETag")
	imported := performRequest(handler, "POST", "api/backup", initialTag, iOSBackupFixture)
	if imported.Code != 200 || imported.Header().Get(rollbackHeader) != "true" {
		t.Fatalf("successful import did not offer undo: %d %s", imported.Code, imported.Body)
	}
	stale := performRequest(handler, "POST", "api/backup/rollback", initialTag, "")
	if stale.Code != 412 {
		t.Fatalf("released editor tab could undo the newer import: %d", stale.Code)
	}
	current := testHandler(directory, func() {})
	status := performRequest(current, "GET", "api/status", "", "")
	if !strings.Contains(status.Body.String(), `"rollbackAvailable":true`) {
		t.Fatalf("undo availability was not persisted: %s", status.Body)
	}
	restartedTag := performRequest(current, "GET", "api/ledger", "", "").Header().Get("ETag")
	undone := performRequest(current, "POST", "api/backup/rollback", restartedTag, "")
	if undone.Code != 200 || undone.Header().Get(rollbackHeader) != "false" || undone.Header().Get("ETag") == restartedTag {
		t.Fatalf("undo returned %d %s", undone.Code, undone.Body)
	}
	oldLedger, err := DecodeBackup(strings.NewReader(original))
	if err != nil {
		t.Fatal(err)
	}
	expected, err := EncodeBackup(oldLedger)
	if err != nil {
		t.Fatal(err)
	}
	if raw, err := os.ReadFile(file); err != nil || !bytes.Equal(raw, expected) {
		t.Fatalf("the original ledger was not restored in the current format: %q %v", raw, err)
	}
	if reply := performRequest(current, "POST", "api/backup/rollback", undone.Header().Get("ETag"), ""); reply.Code != 409 {
		t.Fatalf("a second undo was offered: %d", reply.Code)
	}
	files, err := os.ReadDir(filepath.Join(directory, rollbackDirName))
	if err != nil || len(files) != 0 {
		t.Fatalf("undo retained inactive snapshots: %v %v", files, err)
	}
}

func TestOrdinarySaveExpiresUndoEvenForIdenticalContents(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	initialTag := performRequest(handler, "GET", "api/ledger", "", "").Header().Get("ETag")
	imported := performRequest(handler, "POST", "api/backup", initialTag, iOSBackupFixture)
	if imported.Code != 200 || imported.Header().Get(rollbackHeader) != "true" {
		t.Fatalf("import failed: %d %s", imported.Code, imported.Body)
	}
	const changed = `{"subscriptions":[],"budgets":{"CNY":32}}`
	ordinary := performRequest(handler, "PUT", "api/ledger", imported.Header().Get("ETag"), changed)
	if ordinary.Code != 200 || ordinary.Header().Get(rollbackHeader) != "false" {
		t.Fatalf("saving after import did not expire undo: %d %s", ordinary.Code, ordinary.Body)
	}
	// Even if an inactive sidecar remained on disk after the successful save,
	// recreating a previously imported snapshot must not reactivate it.
	oldLedger, err := DecodeBackup(strings.NewReader(iOSBackupFixture))
	if err != nil {
		t.Fatal(err)
	}
	oldData, err := EncodeBackup(oldLedger)
	if err != nil {
		t.Fatal(err)
	}
	oldSidecar := filepath.Join(directory, rollbackDirName, "before-"+digestOf(oldData)+".json")
	if err := os.WriteFile(oldSidecar, []byte(`{"version":1,"subscriptions":[],"budgets":{}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	ordinary = performRequest(handler, "PUT", "api/ledger", ordinary.Header().Get("ETag"), imported.Body.String())
	if ordinary.Code != 200 || ordinary.Header().Get(rollbackHeader) != "false" {
		t.Fatalf("saving previously imported contents reactivated undo: %d %s", ordinary.Code, ordinary.Body)
	}
	current := testHandler(directory, func() {})
	status := performRequest(current, "GET", "api/status", "", "")
	if !strings.Contains(status.Body.String(), `"rollbackAvailable":false`) {
		t.Fatalf("expired undo returned after restart: %s", status.Body)
	}
	initialTag = performRequest(current, "GET", "api/ledger", "", "").Header().Get("ETag")
	imported = performRequest(current, "POST", "api/backup", initialTag, `{"version":1,"subscriptions":[],"budgets":{"CNY":9}}`)
	if imported.Code != 200 || imported.Header().Get(rollbackHeader) != "true" {
		t.Fatalf("second import failed: %d %s", imported.Code, imported.Body)
	}
	ordinary = performRequest(current, "PUT", "api/ledger", imported.Header().Get("ETag"), imported.Body.String())
	if ordinary.Code != 200 || ordinary.Header().Get(rollbackHeader) != "false" {
		t.Fatalf("identical ordinary save did not expire undo: %d %s", ordinary.Code, ordinary.Body)
	}
}

func TestImportFailureKeepsEarlierUndoAndExternalChangesStopUndo(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	initialTag := performRequest(handler, "GET", "api/ledger", "", "").Header().Get("ETag")
	imported := performRequest(handler, "POST", "api/backup", initialTag, iOSBackupFixture)
	if imported.Code != 200 || imported.Header().Get(rollbackHeader) != "true" {
		t.Fatalf("could not prepare original import: %d %s", imported.Code, imported.Body)
	}
	const replacement = `{"version":1,"subscriptions":[],"budgets":{"USD":15}}`
	ledger, err := DecodeBackup(strings.NewReader(replacement))
	if err != nil {
		t.Fatal(err)
	}
	data, err := EncodeBackup(ledger)
	if err != nil {
		t.Fatal(err)
	}
	// A directory cannot be replaced by the atomic file operation on any host.
	blocked := filepath.Join(directory, rollbackDirName, "before-"+digestOf(data)+".json")
	if err := os.Mkdir(blocked, 0o700); err != nil {
		t.Fatal(err)
	}
	tag := imported.Header().Get("ETag")
	if reply := performRequest(handler, "POST", "api/backup", tag, replacement); reply.Code != 500 {
		t.Fatalf("import with unwritable undo returned %d", reply.Code)
	}
	current := performRequest(handler, "GET", "api/ledger", "", "")
	if current.Header().Get("ETag") != tag || current.Header().Get(rollbackHeader) != "true" || current.Body.String() != imported.Body.String() {
		t.Fatalf("failed import altered the current ledger or previous undo: %d %s", current.Code, current.Body)
	}
	file := filepath.Join(directory, "ledger.json")
	if err := os.WriteFile(file, []byte(replacement), 0o600); err != nil {
		t.Fatal(err)
	}
	if reply := performRequest(handler, "POST", "api/backup/rollback", tag, ""); reply.Code != 409 {
		t.Fatalf("undo overwrote externally updated data: %d %s", reply.Code, reply.Body)
	}
	if raw, err := os.ReadFile(file); err != nil || string(raw) != replacement {
		t.Fatalf("external changes were not preserved: %q %v", raw, err)
	}
}

func TestRollbackStorageLeavesAnUnrelatedLinkedDirectoryAlone(t *testing.T) {
	directory, unrelated := t.TempDir(), t.TempDir()
	if err := os.Symlink(unrelated, filepath.Join(directory, rollbackDirName)); err != nil {
		if runtime.GOOS == "windows" {
			t.Skipf("creating a directory symbolic link requires Windows permission: %v", err)
		}
		t.Fatal(err)
	}
	original := []byte(`{"version":1,"subscriptions":[],"budgets":{}}`)
	file := filepath.Join(unrelated, "before-"+digestOf(original)+".json")
	if err := os.WriteFile(file, original, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, "ledger.json"), original, 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	read := performRequest(handler, "GET", "api/ledger", "", "")
	if read.Header().Get(rollbackHeader) != "false" {
		t.Fatal("treated a linked external file as an undo")
	}
	updated := performRequest(handler, "PUT", "api/ledger", read.Header().Get("ETag"), `{"subscriptions":[],"budgets":{"CNY":3}}`)
	if updated.Code != 200 {
		t.Fatalf("unrelated linked directory blocked an ordinary edit: %d %s", updated.Code, updated.Body)
	}
	if raw, err := os.ReadFile(file); err != nil || string(raw) != string(original) {
		t.Fatalf("unrelated file was touched: %q %v", raw, err)
	}
}

func TestLedgerDirectoryLockIsReleased(t *testing.T) {
	directory := t.TempDir()
	first, err := lockDataDirectory(directory)
	if err != nil {
		t.Fatal(err)
	}
	second, err := lockDataDirectory(directory)
	if second != nil {
		_ = second.Close()
	}
	if closeErr := first.Close(); closeErr != nil {
		t.Fatal(closeErr)
	}
	if !errors.Is(err, errLedgerLocked) {
		t.Fatalf("a second process could acquire the same directory: %v", err)
	}
	reopened, err := lockDataDirectory(directory)
	if err != nil {
		t.Fatalf("could not reopen directory after releasing lock: %v", err)
	}
	_ = reopened.Close()
}

func TestLedgerDirectoryAliasKeepsTheSameInstanceIdentity(t *testing.T) {
	base := t.TempDir()
	directory, err := prepareDataDirectory(filepath.Join(base, "ledger"))
	if err != nil {
		t.Fatal(err)
	}
	alias := filepath.Join(base, "alias")
	if err := os.Symlink(directory, alias); err != nil {
		if runtime.GOOS == "windows" {
			t.Skipf("creating a directory symbolic link requires Windows permission: %v", err)
		}
		t.Fatal(err)
	}
	resolved, err := prepareDataDirectory(alias)
	if err != nil || resolved != directory {
		t.Fatalf("directory alias resolved differently: %q, want %q (%v)", resolved, directory, err)
	}
}

func TestInstanceAddressRequiresCanonicalLoopback(t *testing.T) {
	const token = "102030405060708090abcdef10203040"
	valid := "http://127.0.0.1:34567/" + token + "/"
	if !validInstanceAddress(valid) {
		t.Fatal("rejected the canonical local instance address")
	}
	for _, invalid := range []string{
		"https://127.0.0.1:34567/" + token + "/",
		"http://localhost:34567/" + token + "/",
		"http://example.net:34567/" + token + "/",
		"http://127.0.0.1:0/" + token + "/",
		"http://127.0.0.1:034567/" + token + "/",
		"http://127.0.0.1:65536/" + token + "/",
		"http://127.0.0.1:34567//" + token + "/",
		"http://127.0.0.1:34567/" + strings.ToUpper(token) + "/",
		valid + "?outside=1",
		valid + "#outside",
	} {
		if validInstanceAddress(invalid) {
			t.Fatalf("accepted an unexpected local address: %q", invalid)
		}
	}
}

func TestRunningInstanceMustMatchTheDataDirectory(t *testing.T) {
	const prefix = "/102030405060708090abcdef10203040/"
	directory := t.TempDir()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != prefix+"api/status" {
			http.NotFound(w, r)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]string{
			"appVersion":    "1.0.0",
			"dataDirectory": directory,
			"repositoryURL": repositoryURL,
		})
	}))
	defer server.Close()
	address := server.URL + prefix
	if err := os.WriteFile(filepath.Join(directory, instanceFile), []byte(address+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if version := runningInstanceVersion(server.Client(), address, filepath.Join(directory, "another-ledger")); version != "" {
		t.Fatal("reopened an instance attached to another ledger")
	}
	if found, version := findRunningInstance(directory); found != address || version != "1.0.0" {
		t.Fatalf("could not identify the running instance and version: %q", version)
	}
}
