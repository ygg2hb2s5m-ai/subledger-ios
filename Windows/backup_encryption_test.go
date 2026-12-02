package main

import (
	"encoding/json"
	"os"
	"testing"
)

func TestPortableEncryptedBackupFixture(t *testing.T) {
	data, err := os.ReadFile("../tests/fixtures/encrypted-v4.subledger")
	if err != nil {
		t.Fatal(err)
	}
	var original backupEnvelope
	if err := json.Unmarshal(data, &original); err != nil {
		t.Fatal(err)
	}
	const password = " 互通 password🔒 "
	ledger, err := unlockEncryptedBackup(original, password)
	if err != nil || ledger.Budgets["CNY"] != 881250 || ledger.ActionCenter == nil ||
		len(ledger.ActionCenter.DisabledKinds) != 1 || ledger.ActionCenter.DisabledKinds[0] != "trialEnding" {
		t.Fatalf("independent AES-GCM fixture did not decode: %+v %v", ledger, err)
	}
	if _, err := unlockEncryptedBackup(original, "互通 password🔒"); err == nil {
		t.Fatal("altered password was accepted")
	}
	modified := original
	modified.Ciphertext = append([]byte(nil), original.Ciphertext...)
	modified.Ciphertext[10] ^= 1
	if _, err := unlockEncryptedBackup(modified, password); err == nil {
		t.Fatal("modified ciphertext was accepted")
	}
	modified.Iterations = 10
	if _, err := unlockEncryptedBackup(modified, password); err == nil {
		t.Fatal("an unsupported KDF setting was accepted")
	}
	plain, err := EncodeBackup(ledger)
	if err != nil {
		t.Fatal(err)
	}
	wrapped, err := makeEncryptedBackup(plain, password)
	if err != nil {
		t.Fatal(err)
	}
	if roundTrip, err := unlockEncryptedBackup(wrapped, password); err != nil || roundTrip.Budgets["CNY"] != 881250 {
		t.Fatalf("generated backup did not round trip: %v", err)
	}
}
