package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestBackupCenterDailyUsesCivilDayAndPersistsSettings(t *testing.T) {
	directory := t.TempDir()
	zone := time.FixedZone("UTC-8", -8*60*60)
	now := time.Date(2026, 12, 2, 15, 30, 0, 0, zone)
	data, err := EncodeBackup(NewLedger())
	if err != nil {
		t.Fatal(err)
	}
	center := newBackupCenter(directory)
	center.startup(data, now)
	center = newBackupCenter(directory)
	center.startup(data, now.Add(2*time.Hour)) // UTC advances but the local day does not.
	if entries := center.status().Entries; len(entries) != 1 || entries[0].Kind != "daily" {
		t.Fatalf("expected one daily checkpoint, got %+v", entries)
	}
	center.startup(data, now.Add(24*time.Hour))
	status := center.status()
	if len(status.Entries) != 2 || status.LastAutomaticAt == nil || !status.LastAutomaticAt.Equal(now.Add(24*time.Hour)) {
		t.Fatalf("expected the new day's checkpoint, got %+v", status)
	}
	if _, err := center.setSettings(backupSettings{Enabled: false, Retention: 15}); err != nil {
		t.Fatal(err)
	}
	center = newBackupCenter(directory)
	center.startup(data, now.Add(48*time.Hour))
	status = center.status()
	if len(status.Entries) != 2 || status.Settings.Enabled || status.Settings.Retention != 15 {
		t.Fatalf("automatic checkpoint ignored persisted settings: %+v", status)
	}
}

func TestBackupCenterPreservesExactPortableFileBeforeUpgrade(t *testing.T) {
	directory := t.TempDir()
	center := newBackupCenter(directory)
	legacy := []byte("\ufeff{\n \"version\":1,\"subscriptions\":[],\"budgets\":{\"CNY\":23.4567},\"extension\":true\n}\n")
	now := time.Date(2026, 12, 2, 12, 0, 0, 0, time.UTC)
	if _, err := center.setSettings(backupSettings{Enabled: false, Retention: 15}); err != nil {
		t.Fatal(err)
	}
	if err := center.beforeWrite(legacy, now); err != nil {
		t.Fatal(err)
	}
	center = newBackupCenter(directory)
	if err := center.beforeWrite(legacy, now.Add(10*time.Second)); err != nil {
		t.Fatal(err)
	}
	status := center.status()
	if len(status.Entries) != 1 || status.Entries[0].Kind != "upgrade" {
		t.Fatalf("expected just one exact migration checkpoint: %+v", status)
	}
	data, err := center.download(status.Entries[0].ID)
	if err != nil || !bytes.Equal(data, legacy) {
		t.Fatalf("migration checkpoint normalized historical bytes: %q, %v", data, err)
	}
	current, err := EncodeBackup(NewLedger())
	if err != nil {
		t.Fatal(err)
	}
	if err := center.beforeWrite(current, now.Add(time.Minute)); err != nil || len(center.status().Entries) != 1 {
		t.Fatalf("ordinary write produced an upgrade checkpoint: %v", err)
	}
}

func TestBackupCenterIntegrityFallbackAndRetention(t *testing.T) {
	center := newBackupCenter(t.TempDir())
	now := time.Date(2026, 12, 2, 12, 0, 0, 0, time.UTC)
	data, err := EncodeBackup(NewLedger())
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 8; i++ {
		if _, err := center.checkpoint(data, now.Add(time.Duration(i)*time.Minute)); err != nil {
			t.Fatal(err)
		}
	}
	entries := center.status().Entries
	for _, item := range entries[:7] {
		// Whitespace preserves valid JSON but invalidates the exact-byte digest.
		if err := os.WriteFile(filepath.Join(center.directory, item.ID+".json"), append(bytes.Clone(data), '\n'), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := center.download(entries[0].ID); !errors.Is(err, errCheckpointDamaged) {
		t.Fatalf("corrupt checkpoint was accepted: %v", err)
	}
	status, err := center.setSettings(backupSettings{Enabled: true, Retention: 7})
	if err != nil || len(status.Entries) != 8 || status.Message == "" {
		t.Fatalf("retention removed the only healthy fallback: %+v, %v", status, err)
	}
	if original, err := center.download(entries[7].ID); err != nil || !bytes.Equal(original, data) {
		t.Fatalf("healthy fallback became unavailable: %v", err)
	}
	status, err = center.checkpoint(data, now.Add(8*time.Minute))
	if err != nil || len(status.Entries) != 7 {
		t.Fatalf("retention did not recover after a healthy checkpoint: %+v, %v", status, err)
	}
	if _, err := center.download("../ledger"); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("path-like checkpoint identifier accepted: %v", err)
	}
}

func TestPortableBackupCenterOffersHistoryDuringLedgerRecovery(t *testing.T) {
	directory := t.TempDir()
	handler := testHandler(directory, func() {})
	saved := performRequest(handler, http.MethodPost, "api/backup-center/checkpoint", "", "")
	var status backupCenterStatus
	if saved.Code != http.StatusOK || json.Unmarshal(saved.Body.Bytes(), &status) != nil ||
		status.Integrity == nil || status.Integrity.State != "ready" || len(status.Entries) != 1 {
		t.Fatalf("manual backup did not return history and integrity: %d %s", saved.Code, saved.Body)
	}
	id := status.Entries[0].ID
	if err := os.WriteFile(filepath.Join(directory, "ledger.json"), []byte("unreadable"), 0o600); err != nil {
		t.Fatal(err)
	}
	current := performRequest(handler, http.MethodGet, "api/backup-center", "", "")
	if current.Code != http.StatusOK || !strings.Contains(current.Body.String(), `"state":"unreadable"`) ||
		!strings.Contains(current.Body.String(), id) {
		t.Fatalf("stale primary file obscured the backup history: %d %s", current.Code, current.Body)
	}
	if reply := performRequest(handler, http.MethodPost, "api/backup-center/checkpoint", "", ""); reply.Code != http.StatusConflict {
		t.Fatalf("attempt to checkpoint unreadable bytes: %d %s", reply.Code, reply.Body)
	}
	download := performRequest(handler, http.MethodGet, "api/backup-center/entries/"+id, "", "")
	if download.Code != http.StatusOK || !strings.Contains(download.Header().Get("Content-Disposition"), "attachment") {
		t.Fatalf("backup download during recovery failed: %d %s", download.Code, download.Body)
	}
	if preview := performRequest(handler, http.MethodPost, "api/backup/preview", "", download.Body.String()); preview.Code != http.StatusOK {
		t.Fatalf("existing backup preview rejected downloaded JSON: %d %s", preview.Code, preview.Body)
	}
}

func TestRestorePreviewAccountsForDiscardedHistoryAndSettings(t *testing.T) {
	directory := t.TempDir()
	original := []byte(`{"version":5,"subscriptions":[],"budgets":{},
		"billingReviews":[{"subscriptionID":"12345678-1234-4234-8234-123456789ABC","date":{"year":2026,"month":12,"day":2},"amount":4,"currencyCode":"CNY","state":"pending"}],
		"lifecycleEvents":[{"id":"01234567-1234-4234-8234-123456789ABC","subscriptionID":"12345678-1234-4234-8234-123456789ABC","subscriptionName":"Test service","kind":"removed","recordedAt":"2026-12-02T12:00:00Z","source":"user"}],
		"recentlyDeleted":[{"subscription":{"id":"12345678-1234-4234-8234-123456789ABC","name":"Test service","status":"active","cycle":"monthly","category":"other","amount":4,"currencyCode":"CNY","renewalDate":{"year":2026,"month":12,"day":2},"managementURL":"","notes":""},"deletedOn":"2026-12-02"}],
		"actionCenter":{"disabledKinds":["trialEnding"]}}`)
	path := filepath.Join(directory, "ledger.json")
	if err := os.WriteFile(path, original, 0o600); err != nil {
		t.Fatal(err)
	}
	handler := testHandler(directory, func() {})
	preview := performRequest(handler, http.MethodPost, "api/backup/preview", "", `{"version":5,"subscriptions":[],"budgets":{}}`)
	var response struct {
		Changes backupChangeSummary `json:"changes"`
	}
	if preview.Code != http.StatusOK || json.Unmarshal(preview.Body.Bytes(), &response) != nil {
		t.Fatalf("Invalid restore preview: %d %s", preview.Code, preview.Body)
	}
	for name, counts := range map[string]*backupChangeCounts{
		"billing reviews": response.Changes.BillingReviews, "lifecycle events": response.Changes.LifecycleEvents,
		"recently deleted": response.Changes.RecentlyDeleted, "Action Center": response.Changes.ActionCenter,
	} {
		if counts == nil || *counts != (backupChangeCounts{Removed: 1}) {
			t.Errorf("Expected one removed record in %s, got %+v", name, counts)
		}
	}
	if actual, err := os.ReadFile(path); err != nil || !bytes.Equal(actual, original) {
		t.Fatal("Restore preview changed the live ledger")
	}
}
