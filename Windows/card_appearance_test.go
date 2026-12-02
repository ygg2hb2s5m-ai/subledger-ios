package main

import (
	"bytes"
	"encoding/base64"
	"image"
	"image/jpeg"
	"os"
	"strings"
	"testing"
	"time"
)

func TestCardCoverSurvivesRecycleWithoutAffectingBilling(t *testing.T) {
	fixture, err := os.ReadFile("../tests/fixtures/card-background.b64")
	if err != nil {
		t.Fatal(err)
	}
	photo, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(fixture)))
	if err != nil {
		t.Fatal(err)
	}
	zoom := 1.5
	preset := "paper-oat"
	record := Subscription{ID: "B7EF6050-22FF-4410-88D0-843BBA4DC12E", Name: "卡片样例", Amount: 85000,
		CurrencyCode: "CNY", Category: "other", Cycle: "monthly", Status: "active", RenewalDate: BillingDay{2026, 12, 4}}
	original := NewLedger()
	original.Subscriptions = append(original.Subscriptions, record)
	edited := original
	edited.Subscriptions = append([]Subscription(nil), original.Subscriptions...)
	edited.Subscriptions[0].Appearance = &CardAppearance{Preset: &preset, ImageData: photo, Zoom: &zoom}
	change, err := prepareLedgerUpdate(original, edited, time.Now())
	if err != nil || len(change.LifecycleEvents) != 0 {
		t.Fatalf("Appearance changed business history: %+v %v", change.LifecycleEvents, err)
	}
	recycled, err := prepareLedgerUpdate(change, NewLedger(), time.Now())
	if err != nil {
		t.Fatal(err)
	}
	data, err := EncodeBackup(recycled)
	if err != nil {
		t.Fatal(err)
	}
	roundTrip, err := DecodeBackup(bytes.NewReader(data))
	if err != nil || len(roundTrip.RecentlyDeleted) != 1 {
		t.Fatalf("Cover not backed up: %+v %v", roundTrip, err)
	}
	saved := roundTrip.RecentlyDeleted[0].Subscription
	if look := saved.Appearance; look == nil || !bytes.Equal(look.ImageData, photo) || *look.Zoom != zoom {
		t.Fatal("Cover altered across recycle and restore")
	}
	saved.Appearance.ImageData = photo[:len(photo)-2]
	if err := saved.validate(); err == nil {
		t.Fatal("truncated cover accepted")
	}
	var oversized bytes.Buffer
	if err := jpeg.Encode(&oversized, image.NewGray(image.Rect(0, 0, 1281, 20)), nil); err != nil {
		t.Fatal(err)
	}
	saved.Appearance.ImageData = oversized.Bytes()
	if err := saved.validate(); err == nil {
		t.Fatal("oversized dimensions accepted")
	}
}

func TestCardAnimationPreferencePatchPersistsDefaults(t *testing.T) {
	initial := readPreferences(t.TempDir() + "/preferences.json")
	patch, err := readPreferenceUpdate(strings.NewReader(`{"cardDefaultPreset":"dynamic-ocean","cardDeleteEffect":"pixel","cardSounds":true,"cardDynamicBackgrounds":false}`))
	if err != nil {
		t.Fatal(err)
	}
	prefs := patch.apply(initial)
	if prefs.HomeView != "dashboard" || prefs.CardDensity != "standard" || !prefs.CardSounds || prefs.CardDynamicBackgrounds ||
		prefs.CardDeleteEffect != "pixel" || prefs.CardDefaultPreset != "dynamic-ocean" {
		t.Fatalf("wrong default or patched animation preferences: %+v", prefs)
	}
	if _, err := readPreferenceUpdate(strings.NewReader(`{"cardDeleteEffect":"invalid"}`)); err == nil {
		t.Fatal("unknown animation accepted")
	}
}
