package main

import (
	"context"
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"mime"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"
)

//go:embed web/*
var assets embed.FS

var appVersion = "1.1.0"

const (
	repositoryURL      = "https://github.com/ygg2hb2s5m-ai/subledger-ios"
	instanceFile       = "instance.url"
	unreadableMessage  = "账本文件无法读取。请保留原文件，或导入有效的 JSON 备份恢复。"
	saveFailureMessage = "无法保存账本。请检查数据目录的写入权限和可用空间后重试。"
)

var errLedgerLocked = errors.New("订阅账本已经运行。请稍后重新打开。")

type options struct {
	headless bool
	dataDir  string
}

func main() {
	var opts options
	flag.BoolVar(&opts.headless, "headless", false, "启动服务并在终端打印访问地址")
	flag.StringVar(&opts.dataDir, "data-dir", "", "使用指定的数据目录")
	flag.Parse()
	if err := run(opts); err != nil {
		if opts.headless {
			fmt.Fprintln(os.Stderr, err)
		} else {
			showStartupError(err.Error())
		}
		os.Exit(1)
	}
}

func run(opts options) error {
	directory := opts.dataDir
	if directory == "" {
		var err error
		directory, err = defaultDataDirectory()
		if err != nil {
			return fmt.Errorf("无法确定账本的数据目录：%w", err)
		}
	}
	directory, err := prepareDataDirectory(directory)
	if err != nil {
		return err
	}
	lock, err := lockDataDirectory(directory)
	if err != nil {
		if errors.Is(err, errLedgerLocked) {
			if opts.headless {
				return err
			}
			return reopenRunningInstance(directory)
		}
		return fmt.Errorf("无法访问账本的数据目录：%w", err)
	}
	defer lock.Close()
	store := openLedgerStore(directory)

	var token [16]byte
	if _, err := rand.Read(token[:]); err != nil {
		return fmt.Errorf("无法生成本地访问地址：%w", err)
	}
	prefix := "/" + hex.EncodeToString(token[:]) + "/"
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return fmt.Errorf("无法启动本地服务：%w", err)
	}
	defer listener.Close()
	host := listener.Addr().String()
	address := "http://" + host + prefix
	web, err := fs.Sub(assets, "web")
	if err != nil {
		return fmt.Errorf("无法打开应用界面：%w", err)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	server := &http.Server{
		Handler:           newAppHandler(store, web, host, prefix, stop),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    8192,
	}
	finished := make(chan error, 1)
	go func() { finished <- server.Serve(listener) }()
	session := filepath.Join(directory, instanceFile)
	if err := writeLocalFile(session, []byte(address+"\n")); err != nil {
		_ = server.Close()
		return fmt.Errorf("无法保存本地访问地址：%w", err)
	}
	defer os.Remove(session)
	if opts.headless {
		fmt.Println(address)
	} else if err := openDefaultBrowser(address); err != nil {
		_ = server.Close()
		return fmt.Errorf("无法打开默认浏览器：%w", err)
	}

	select {
	case err := <-finished:
		if !errors.Is(err, http.ErrServerClosed) {
			return fmt.Errorf("本地服务已停止：%w", err)
		}
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := server.Shutdown(shutdown); err != nil {
			_ = server.Close()
			return fmt.Errorf("本地服务关闭超时：%w", err)
		}
	}
	return nil
}

func prepareDataDirectory(directory string) (string, error) {
	directory, err := filepath.Abs(directory)
	if err != nil {
		return "", fmt.Errorf("数据目录无效：%w", err)
	}
	if err := os.MkdirAll(directory, 0o700); err != nil {
		return "", fmt.Errorf("无法创建账本的数据目录：%w", err)
	}
	// Instances reached through directory aliases share the same lock and session.
	if resolved, err := filepath.EvalSymlinks(directory); err == nil {
		directory = resolved
	}
	return directory, nil
}

func reopenRunningInstance(directory string) error {
	address, version := findRunningInstance(directory)
	if address == "" {
		return errLedgerLocked
	}
	if err := openDefaultBrowser(address); err != nil {
		return fmt.Errorf("无法重新打开浏览器：%w", err)
	}
	if version != appVersion {
		return fmt.Errorf("订阅账本 %s 已在运行。请在打开的页面保存编辑，在设置中退出，再打开 %s。", version, appVersion)
	}
	return nil
}

func findRunningInstance(directory string) (address, version string) {
	transport := &http.Transport{DisableKeepAlives: true}
	client := &http.Client{
		Timeout:   200 * time.Millisecond,
		Transport: transport,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	defer transport.CloseIdleConnections()
	for attempt := 0; attempt < 10; attempt++ {
		if attempt != 0 {
			time.Sleep(125 * time.Millisecond)
		}
		address := readInstanceAddress(directory)
		if address == "" {
			continue
		}
		if version := runningInstanceVersion(client, address, directory); version != "" {
			return address, version
		}
	}
	return "", ""
}

func readInstanceAddress(directory string) string {
	file, err := os.Open(filepath.Join(directory, instanceFile))
	if err != nil {
		return ""
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, 256))
	if err != nil || len(data) == 256 {
		return ""
	}
	address := strings.TrimSpace(string(data))
	if !validInstanceAddress(address) {
		return ""
	}
	return address
}

func validInstanceAddress(address string) bool {
	rest, loopback := strings.CutPrefix(address, "http://127.0.0.1:")
	if !loopback {
		return false
	}
	port, path, hasPath := strings.Cut(rest, "/")
	if !hasPath || len(path) != 33 || path[32] != '/' {
		return false
	}
	value, err := strconv.ParseUint(port, 10, 16)
	if err != nil || value == 0 || port != strconv.FormatUint(value, 10) {
		return false
	}
	token := path[:32]
	_, err = hex.DecodeString(token)
	return err == nil && token == strings.ToLower(token)
}

func runningInstanceVersion(client *http.Client, address, directory string) string {
	response, err := client.Get(address + "api/status")
	if err != nil {
		return ""
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return ""
	}
	var status struct {
		AppVersion    string `json:"appVersion"`
		DataDirectory string `json:"dataDirectory"`
		RepositoryURL string `json:"repositoryURL"`
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 8192)).Decode(&status); err != nil {
		return ""
	}
	sameDirectory := status.DataDirectory == directory
	if runtime.GOOS == "windows" {
		sameDirectory = strings.EqualFold(status.DataDirectory, directory)
	}
	if !sameDirectory || status.RepositoryURL != repositoryURL {
		return ""
	}
	return status.AppVersion
}

type ledgerStore struct {
	mu          sync.RWMutex
	directory   string
	file        string
	ledger      Ledger
	revision    uint64
	unreadable  bool
	lastMessage string
}

func openLedgerStore(directory string) *ledgerStore {
	store := &ledgerStore{
		directory: directory,
		file:      filepath.Join(directory, "ledger.json"),
		ledger:    NewLedger(),
		revision:  1,
	}
	ledger, err := readLedgerFile(store.file)
	if err == nil {
		store.ledger = ledger
	} else if !errors.Is(err, os.ErrNotExist) {
		store.unreadable = true
		store.lastMessage = unreadableMessage
	}
	return store
}

func readLedgerFile(path string) (Ledger, error) {
	file, err := os.Open(path)
	if err != nil {
		return Ledger{}, err
	}
	defer file.Close()
	return DecodeBackup(file)
}

func (s *ledgerStore) current() (Ledger, string, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.ledger, s.etag(), !s.unreadable
}

func (s *ledgerStore) etag() string {
	return `"` + strconv.FormatUint(s.revision, 10) + `"`
}

type requestError struct {
	status  int
	message string
}

func (s *ledgerStore) save(ledger Ledger, expected string, restore bool) (string, *requestError) {
	data, err := EncodeBackup(ledger)
	if err != nil {
		return "", &requestError{http.StatusBadRequest, err.Error()}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.unreadable {
		if !restore || expected != "*" {
			return "", &requestError{http.StatusConflict, unreadableMessage}
		}
	} else if expected != s.etag() {
		return "", &requestError{http.StatusPreconditionFailed, "账本已更新。请重新读取最新数据后再试。"}
	}
	if err := writeLocalFile(s.file, data); err != nil {
		s.lastMessage = saveFailureMessage
		return "", &requestError{http.StatusInternalServerError, saveFailureMessage}
	}
	s.ledger = ledger
	s.unreadable = false
	s.lastMessage = ""
	s.revision++
	return s.etag(), nil
}

func writeLocalFile(path string, data []byte) error {
	file, err := os.CreateTemp(filepath.Dir(path), "."+filepath.Base(path)+"-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	if _, err := file.Write(data); err != nil {
		_ = file.Close()
		return err
	}
	if err := file.Sync(); err != nil {
		_ = file.Close()
		return err
	}
	if err := file.Close(); err != nil {
		return err
	}
	return replaceFile(file.Name(), path)
}

type appHandler struct {
	store  *ledgerStore
	files  http.Handler
	prefix string
	host   string
	quit   func()
}

func newAppHandler(store *ledgerStore, web fs.FS, host, prefix string, quit func()) http.Handler {
	return &appHandler{
		store:  store,
		files:  http.StripPrefix(prefix, http.FileServer(http.FS(web))),
		prefix: prefix,
		host:   host,
		quit:   quit,
	}
}

func (a *appHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("X-Frame-Options", "DENY")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'; object-src 'none'")
	if r.Host != a.host || !strings.HasPrefix(r.URL.Path, a.prefix) {
		http.NotFound(w, r)
		return
	}
	if origin := r.Header.Get("Origin"); origin != "" && origin != "http://"+a.host {
		writeError(w, http.StatusForbidden, "请在本地打开订阅账本后操作。")
		return
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		if site := r.Header.Get("Sec-Fetch-Site"); site != "" && site != "same-origin" {
			writeError(w, http.StatusForbidden, "请从订阅账本界面操作。")
			return
		}
	}
	path := strings.TrimPrefix(r.URL.Path, a.prefix)
	switch path {
	case "api/ledger":
		a.ledger(w, r, false)
	case "api/backup":
		a.ledger(w, r, true)
	case "api/backup/preview":
		a.previewBackup(w, r)
	case "api/csv":
		a.csv(w, r)
	case "api/status":
		if allowMethod(w, r, http.MethodGet) {
			a.status(w)
		}
	case "api/currencies":
		if allowMethod(w, r, http.MethodGet) {
			writeJSON(w, CurrencyCodes())
		}
	case "api/quit":
		if allowMethod(w, r, http.MethodPost) {
			w.WriteHeader(http.StatusNoContent)
			a.quit()
		}
	default:
		if strings.HasPrefix(path, "api/") {
			writeError(w, http.StatusNotFound, "找不到此操作。")
			return
		}
		if allowMethod(w, r, http.MethodGet, http.MethodHead) {
			a.files.ServeHTTP(w, r)
		}
	}
}

func allowMethod(w http.ResponseWriter, r *http.Request, methods ...string) bool {
	for _, method := range methods {
		if r.Method == method {
			return true
		}
	}
	w.Header().Set("Allow", strings.Join(methods, ", "))
	writeError(w, http.StatusMethodNotAllowed, "此操作不支持该请求方式。")
	return false
}

func (a *appHandler) ledger(w http.ResponseWriter, r *http.Request, backup bool) {
	method := http.MethodPut
	if backup {
		method = http.MethodPost
	}
	if !allowMethod(w, r, http.MethodGet, method) {
		return
	}
	if r.Method == http.MethodGet {
		ledger, tag, ready := a.store.current()
		if !ready {
			writeError(w, http.StatusConflict, unreadableMessage)
			return
		}
		w.Header().Set("ETag", tag)
		if backup {
			data, err := EncodeBackup(ledger)
			if err != nil {
				writeError(w, http.StatusInternalServerError, "无法生成 JSON 备份。")
				return
			}
			writeDownload(w, "application/json; charset=utf-8", "SubLedger-backup.json", data)
		} else {
			writeJSON(w, ledger)
		}
		return
	}
	expected := r.Header.Get("If-Match")
	if expected == "" {
		writeError(w, http.StatusPreconditionRequired, "请重新读取当前账本后再保存。")
		return
	}
	decode := DecodeLedger
	if backup {
		decode = DecodeBackup
	}
	ledger, ok := readLedgerRequest(w, r, decode)
	if !ok {
		return
	}
	tag, failure := a.store.save(ledger, expected, backup)
	if failure != nil {
		writeError(w, failure.status, failure.message)
		return
	}
	w.Header().Set("ETag", tag)
	writeJSON(w, ledger)
}

func (a *appHandler) previewBackup(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodPost) {
		return
	}
	ledger, ok := readLedgerRequest(w, r, DecodeBackup)
	if !ok {
		return
	}
	writeJSON(w, struct {
		Subscriptions int `json:"subscriptions"`
		Budgets       int `json:"budgets"`
	}{len(ledger.Subscriptions), len(ledger.Budgets)})
}

func readLedgerRequest(w http.ResponseWriter, r *http.Request, decode func(io.Reader) (Ledger, error)) (Ledger, bool) {
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		writeError(w, http.StatusUnsupportedMediaType, "请提供 JSON 数据。")
		return Ledger{}, false
	}
	if r.ContentLength > maxLedgerSize {
		writeError(w, http.StatusRequestEntityTooLarge, "文件超过 32 MB，无法导入。")
		return Ledger{}, false
	}
	ledger, err := decode(http.MaxBytesReader(w, r.Body, maxLedgerSize))
	if err != nil {
		var limit *http.MaxBytesError
		if errors.As(err, &limit) {
			writeError(w, http.StatusRequestEntityTooLarge, "文件超过 32 MB，无法导入。")
		} else {
			writeError(w, http.StatusBadRequest, err.Error())
		}
		return Ledger{}, false
	}
	return ledger, true
}

func (a *appHandler) csv(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodGet) {
		return
	}
	ledger, _, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	data, err := EncodeCSV(ledger)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法生成 CSV 导出文件。")
		return
	}
	writeDownload(w, "text/csv; charset=utf-8", "SubLedger.csv", data)
}

func (a *appHandler) status(w http.ResponseWriter) {
	a.store.mu.RLock()
	defer a.store.mu.RUnlock()
	state := "ready"
	if a.store.unreadable {
		state = "unreadable"
	}
	writeJSON(w, map[string]string{
		"appVersion":    appVersion,
		"storageState":  state,
		"message":       a.store.lastMessage,
		"dataDirectory": a.store.directory,
		"repositoryURL": repositoryURL,
		"actionsURL":    repositoryURL + "/actions",
		"issuesURL":     repositoryURL + "/issues",
	})
}

func writeDownload(w http.ResponseWriter, mediaType, name string, data []byte) {
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": name}))
	w.Header().Set("Content-Type", mediaType)
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	_, _ = w.Write(data)
}

func writeJSON(w http.ResponseWriter, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, status int, message string) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(struct {
		Message string `json:"message"`
	}{message})
}
