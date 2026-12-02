package main

import (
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
	if reply := performRequest(handler, "POST", "api/backup", "*", `{"version":2,"subscriptions":[],"budgets":{}}`); reply.Code != 400 {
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
	read, err := readLedgerFile(file)
	if err != nil || read.Budgets["CNY"].String() != "14" {
		t.Fatalf("recovered ledger was not persisted: %+v %v", read, err)
	}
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
	if preview.Code != 200 || strings.TrimSpace(preview.Body.String()) != `{"subscriptions":2,"budgets":2}` {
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
