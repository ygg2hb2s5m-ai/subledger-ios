package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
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
	"reflect"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"
)

//go:embed web/*
var assets embed.FS

var appVersion = "1.10.6"

const (
	repositoryURL      = "https://github.com/ygg2hb2s5m-ai/subledger-ios"
	instanceFile       = "instance.url"
	rollbackDirName    = "rollback"
	rollbackHeader     = "X-Backup-Undo-Available"
	unreadableMessage  = "账本文件无法读取。请保留原文件，或导入有效的 JSON 备份恢复。"
	saveFailureMessage = "无法保存账本。请检查数据目录的写入权限和可用空间后重试。"
	staleRevision      = "账本已更新。请重新读取最新数据后再试。"
	staleDisk          = "账本文件已在应用外更改。请重新读取后再试。"
	undoUnavailable    = "当前没有可以撤销的导入。"
)

var errLedgerLocked = errors.New("订阅账本已经运行。请稍后重新打开。")

type options struct {
	headless bool
	dataDir  string
}

func main() {
	var opts options
	flag.BoolVar(&opts.headless, "headless", false, "start the local server and print its URL")
	flag.StringVar(&opts.dataDir, "data-dir", "", "use the specified data directory")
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
	mu                sync.RWMutex
	directory         string
	file              string
	ledger            Ledger
	digest            string
	disk              ledgerDiskRevision
	revision          uint64
	unreadable        bool
	rollbackAvailable bool
	lastMessage       string
	backups           *backupCenter
}

func openLedgerStore(directory string) *ledgerStore {
	store := &ledgerStore{
		directory: directory,
		file:      filepath.Join(directory, "ledger.json"),
		ledger:    NewLedger(),
		revision:  1,
		backups:   newBackupCenter(directory),
	}
	data, observed, err := readLedgerBytes(store.file)
	store.disk = observed
	var ledger Ledger
	if err == nil {
		ledger, err = DecodeBackup(bytes.NewReader(data))
	}
	if err == nil {
		store.ledger = ledger
		digest := observed.digest
		store.digest = digest
		store.rollbackAvailable = store.validRollback(digest)
		store.pruneRollbacks(digest)
		store.backups.startup(data, time.Now())
	} else if !errors.Is(err, os.ErrNotExist) {
		store.unreadable = true
		store.lastMessage = unreadableMessage
	}
	return store
}

func readLedgerFile(path string) (Ledger, string, error) {
	data, observed, err := readLedgerBytes(path)
	if err != nil {
		return Ledger{}, "", err
	}
	ledger, err := DecodeBackup(bytes.NewReader(data))
	if err != nil {
		return Ledger{}, "", err
	}
	return ledger, observed.digest, nil
}

type ledgerDiskRevision struct {
	info    os.FileInfo
	digest  string
	missing bool
}

func (d ledgerDiskRevision) matches(now ledgerDiskRevision) bool {
	if d.missing || now.missing {
		return d.missing && now.missing
	}
	if d.digest != "" || now.digest != "" {
		return d.digest == now.digest
	}
	// This fallback protects an oversized or unreadable original without
	// reading it into memory. A file we couldn't identify is never matched.
	return sameFileMetadata(d.info, now.info)
}

func sameFileMetadata(first, second os.FileInfo) bool {
	return first != nil && second != nil && os.SameFile(first, second) &&
		first.Size() == second.Size() && first.ModTime().Equal(second.ModTime()) && first.Mode() == second.Mode()
}

func openLedgerFile(path string) (*os.File, ledgerDiskRevision, error) {
	info, err := os.Lstat(path)
	if err != nil {
		return nil, ledgerDiskRevision{missing: errors.Is(err, os.ErrNotExist)}, err
	}
	observed := ledgerDiskRevision{info: info}
	if !info.Mode().IsRegular() {
		return nil, observed, errors.New("账本的位置不是文件。")
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, observed, err
	}
	opened, err := file.Stat()
	if err != nil || !sameFileMetadata(info, opened) {
		_ = file.Close()
		return nil, ledgerDiskRevision{}, errors.New("读取时账本文件发生变化。")
	}
	return file, ledgerDiskRevision{info: opened}, nil
}

func readLedgerBytes(path string) ([]byte, ledgerDiskRevision, error) {
	file, observed, err := openLedgerFile(path)
	if err != nil {
		return nil, observed, err
	}
	defer file.Close()
	return readOpenLedgerBytes(file, observed)
}

func readOpenLedgerBytes(file *os.File, observed ledgerDiskRevision) ([]byte, ledgerDiskRevision, error) {
	if observed.info.Size() > maxLedgerSize {
		return nil, observed, errors.New("账本文件超过 32 MB。")
	}
	data, err := io.ReadAll(io.LimitReader(file, maxLedgerSize+1))
	if err != nil {
		return nil, observed, err
	}
	if len(data) > maxLedgerSize {
		return nil, ledgerDiskRevision{}, errors.New("账本文件超过 32 MB。")
	}
	if after, err := file.Stat(); err != nil || !sameFileMetadata(observed.info, after) {
		return nil, ledgerDiskRevision{}, errors.New("读取时账本文件发生变化。")
	}
	observed.digest = digestOf(data)
	return data, observed, nil
}

func digestOf(data []byte) string {
	return fmt.Sprintf("%x", sha256.Sum256(data))
}

type ledgerRevision struct {
	tag               string
	rollbackAvailable bool
}

func (s *ledgerStore) current() (Ledger, ledgerRevision, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.ledger, s.currentRevision(), !s.unreadable
}

func (s *ledgerStore) etag() string {
	return `"` + strconv.FormatUint(s.revision, 10) + `"`
}

type requestError struct {
	status  int
	message string
}

func (s *ledgerStore) currentRevision() ledgerRevision {
	return ledgerRevision{s.etag(), s.rollbackAvailable}
}

func (s *ledgerStore) save(ledger *Ledger, expected string, restore bool) (ledgerRevision, *requestError) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.unreadable {
		if !restore || expected != "*" {
			return ledgerRevision{}, &requestError{http.StatusConflict, unreadableMessage}
		}
	} else if expected != s.etag() {
		return ledgerRevision{}, &requestError{http.StatusPreconditionFailed, staleRevision}
	}
	previous, failure := s.expectDiskRevision()
	if failure != nil {
		return ledgerRevision{}, failure
	}
	if !restore {
		updated, err := prepareLedgerUpdate(s.ledger, *ledger, time.Now())
		if err != nil {
			return ledgerRevision{}, s.storageFailure("无法生成订阅历史，请重试。")
		}
		*ledger = updated
	}
	data, err := EncodeBackup(*ledger)
	if err != nil {
		return ledgerRevision{}, &requestError{http.StatusBadRequest, err.Error()}
	}
	digest := digestOf(data)
	if restore && digest == s.digest {
		// Restoring identical bytes leaves the most recent real import undo intact.
		s.revision++
		return s.currentRevision(), nil
	}
	if s.backups != nil && !s.unreadable && digest != s.digest {
		if err := s.backups.beforeWrite(previous, time.Now()); err != nil {
			return ledgerRevision{}, s.storageFailure(err.Error())
		}
	}

	undoPath := s.rollbackFile(digest)
	keepUndo := restore && !s.unreadable
	if keepUndo {
		if failure := s.stageRollback(undoPath, previous); failure != nil {
			return ledgerRevision{}, failure
		}
	} else if err := removeRollback(undoPath); err != nil {
		// Clearing the destination digest first prevents an expired undo from
		// becoming available again if later edits recreate identical contents.
		return ledgerRevision{}, s.storageFailure(saveFailureMessage)
	}

	var corruptArchive string
	if s.unreadable {
		corruptArchive, err = s.archiveUnreadableLedger()
		if err != nil {
			return ledgerRevision{}, s.storageFailure("无法保留原账本文件。请检查数据目录的写入权限和可用空间后重试。")
		}
	}
	if digest != s.digest {
		if failure := s.replaceExpectedDisk(data); failure != nil {
			if keepUndo {
				_ = removeRollback(undoPath)
			}
			if corruptArchive != "" {
				_ = removeFile(corruptArchive)
			}
			return ledgerRevision{}, failure
		}
	}
	s.finishSave(*ledger, digest, keepUndo)
	if corruptArchive != "" {
		s.lastMessage = "账本已恢复。原文件已另存为 " + filepath.Base(corruptArchive) + "。"
	}
	return s.currentRevision(), nil
}

func (s *ledgerStore) storageFailure(message string) *requestError {
	s.lastMessage = message
	return &requestError{http.StatusInternalServerError, message}
}

// The sidecar's name is the SHA-256 of the imported file's exact bytes. It is
// staged before replacing the active file so a restart recognizes only the
// correct version even if the process exits between the two writes.
func (s *ledgerStore) rollbackFile(digest string) string {
	return filepath.Join(s.directory, rollbackDirName, "before-"+digest+".json")
}

func (s *ledgerStore) validRollback(digest string) bool {
	path := s.rollbackFile(digest)
	if real, _ := isRollbackDirectory(filepath.Dir(path)); !real {
		return false
	}
	_, _, err := readLedgerFile(path)
	return err == nil
}

func (s *ledgerStore) stageRollback(path string, previous []byte) *requestError {
	var err error
	if s.disk.missing {
		previous, err = EncodeBackup(s.ledger)
	}
	directory := filepath.Dir(path)
	message := "无法保留导入前的账本。当前账本已保留，请检查数据目录后重试。"
	if err != nil || os.MkdirAll(directory, 0o700) != nil {
		return s.storageFailure(message)
	}
	real, err := isRollbackDirectory(directory)
	if err != nil || !real || writeLocalFile(path, previous) != nil {
		return s.storageFailure(message)
	}
	return nil
}

func (s *ledgerStore) finishSave(ledger Ledger, digest string, rollbackAvailable bool) {
	s.ledger = ledger
	s.digest = digest
	s.disk = ledgerDiskRevision{digest: digest}
	s.unreadable = false
	s.rollbackAvailable = rollbackAvailable
	s.lastMessage = ""
	s.revision++
	if rollbackAvailable {
		s.pruneRollbacks(digest)
	} else {
		s.pruneRollbacks("")
	}
}

func (s *ledgerStore) pruneRollbacks(keepDigest string) {
	directory := filepath.Join(s.directory, rollbackDirName)
	if real, err := isRollbackDirectory(directory); err != nil || !real {
		return
	}
	entries, err := os.ReadDir(directory)
	if err != nil {
		return
	}
	for _, entry := range entries {
		name := entry.Name()
		digest, prefix := strings.CutPrefix(name, "before-")
		digest, suffix := strings.CutSuffix(digest, ".json")
		if entry.Type().IsRegular() && prefix && suffix && len(digest) == 2*sha256.Size && digest != keepDigest {
			if _, err := hex.DecodeString(digest); err == nil {
				_ = os.Remove(filepath.Join(directory, name))
			}
		}
	}
}

func isRollbackDirectory(path string) (bool, error) {
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return info.IsDir() && info.Mode()&os.ModeSymlink == 0, nil
}

func removeRollback(path string) error {
	if real, err := isRollbackDirectory(filepath.Dir(path)); err != nil || !real {
		return err
	}
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errors.New("撤销文件的位置不是文件。")
	}
	return removeFile(path)
}

func (s *ledgerStore) undoImport(expected string) (Ledger, ledgerRevision, *requestError) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.unreadable {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, undoUnavailable}
	}
	if expected != s.etag() {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusPreconditionFailed, staleRevision}
	}
	if !s.rollbackAvailable {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, undoUnavailable}
	}
	previous, failure := s.expectDiskRevision()
	if failure != nil {
		return Ledger{}, ledgerRevision{}, failure
	}
	path := s.rollbackFile(s.digest)
	if real, err := isRollbackDirectory(filepath.Dir(path)); err != nil || !real {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, "无法读取导入前的账本。"}
	}
	data, _, err := readLedgerBytes(path)
	if err != nil {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, "无法读取导入前的账本。"}
	}
	ledger, err := DecodeBackup(bytes.NewReader(data))
	if err != nil {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, "导入前的账本已损坏。"}
	}
	// Emit the current format even when the previous snapshot originally used
	// v1, so an older app cannot rewrite the restored file without its history.
	data, err = EncodeBackup(ledger)
	if err != nil {
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, err.Error()}
	}
	digest := digestOf(data)
	if s.backups != nil && digest != s.digest {
		if err := s.backups.beforeWrite(previous, time.Now()); err != nil {
			return Ledger{}, ledgerRevision{}, s.storageFailure(err.Error())
		}
	}
	if err := removeRollback(s.rollbackFile(digest)); err != nil {
		return Ledger{}, ledgerRevision{}, s.storageFailure(saveFailureMessage)
	}
	if digest != s.digest {
		if failure := s.replaceExpectedDisk(data); failure != nil {
			return Ledger{}, ledgerRevision{}, failure
		}
	}
	s.finishSave(ledger, digest, false)
	return ledger, s.currentRevision(), nil
}

func (s *ledgerStore) expectDiskRevision() ([]byte, *requestError) {
	data, observed, _ := readLedgerBytes(s.file)
	if !s.disk.matches(observed) {
		s.rollbackAvailable = false
		s.lastMessage = staleDisk
		return nil, &requestError{http.StatusConflict, staleDisk}
	}
	return data, nil
}

func (s *ledgerStore) replaceExpectedDisk(data []byte) *requestError {
	name, err := writeTemporaryFile(s.directory, ".ledger-candidate-*", bytes.NewReader(data))
	if err != nil {
		return s.storageFailure(saveFailureMessage)
	}
	defer os.Remove(name)
	if _, failure := s.expectDiskRevision(); failure != nil {
		return failure
	}
	if err := replaceFile(name, s.file); err != nil {
		return s.storageFailure(saveFailureMessage)
	}
	return nil
}

func (s *ledgerStore) reload() (Ledger, ledgerRevision, *requestError) {
	s.mu.Lock()
	defer s.mu.Unlock()
	data, observed, err := readLedgerBytes(s.file)
	same := s.disk.matches(observed)
	if observed.missing && s.disk.missing && !s.unreadable {
		s.lastMessage = ""
		return s.ledger, s.currentRevision(), nil
	}
	var ledger Ledger
	if err == nil {
		ledger, err = DecodeBackup(bytes.NewReader(data))
	}
	if !same || s.unreadable != (err != nil) {
		s.revision++
	}
	s.disk = observed
	if err != nil {
		s.unreadable = true
		s.digest = ""
		s.rollbackAvailable = false
		s.lastMessage = unreadableMessage
		if observed.missing {
			s.lastMessage = "找不到原账本文件。请恢复原文件，或导入有效的 JSON 备份。"
		}
		return Ledger{}, ledgerRevision{}, &requestError{http.StatusConflict, s.lastMessage}
	}
	s.ledger = ledger
	s.digest = observed.digest
	s.unreadable = false
	s.rollbackAvailable = same && s.rollbackAvailable && s.validRollback(observed.digest)
	if !same {
		// An externally replaced ledger retires the old import undo. Otherwise
		// putting the earlier imported bytes back could re-arm it on restart.
		s.pruneRollbacks("")
	}
	s.lastMessage = ""
	return ledger, s.currentRevision(), nil
}

func (s *ledgerStore) archiveUnreadableLedger() (string, error) {
	file, _, err := openLedgerFile(s.file)
	if errors.Is(err, os.ErrNotExist) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	defer file.Close()
	return writeTemporaryFile(s.directory, "ledger-unreadable-*.json", file)
}

func removeFile(path string) error {
	err := os.Remove(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}

func writeLocalFile(path string, data []byte) error {
	name, err := writeTemporaryFile(filepath.Dir(path), "."+filepath.Base(path)+"-*", bytes.NewReader(data))
	if err != nil {
		return err
	}
	defer os.Remove(name)
	return replaceFile(name, path)
}

func writeTemporaryFile(directory, pattern string, data io.Reader) (string, error) {
	file, err := os.CreateTemp(directory, pattern)
	if err != nil {
		return "", err
	}
	_, err = io.Copy(file, data)
	if err == nil {
		err = file.Sync()
	}
	if closeErr := file.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		_ = os.Remove(file.Name())
		return "", err
	}
	return file.Name(), nil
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
	w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'; object-src 'none'")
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
	case "api/backup/rollback":
		a.rollbackBackup(w, r)
	case "api/backup/encrypted":
		a.encryptedBackup(w, r)
	case "api/backup/unlock":
		a.unlockBackup(w, r)
	case "api/action-center":
		a.actionCenter(w, r)
	case "api/bills":
		a.bills(w, r)
	case "api/deleted/restore", "api/deleted/purge":
		a.deletedSubscription(w, r, path == "api/deleted/purge")
	case "api/backup-center":
		a.backupCenter(w, r, "")
	case "api/reload":
		a.reload(w, r)
	case "api/recovery/raw":
		a.downloadUnreadableLedger(w, r)
	case "api/csv":
		a.csv(w, r, "SubLedger.csv", EncodeCSV)
	case "api/payments.csv":
		a.csv(w, r, "SubLedger-payments.csv", EncodePaymentsCSV)
	case "api/calendar.ics":
		a.forecastDownload(w, r, EncodeForecastICalendar, "text/calendar; charset=utf-8", "SubLedger-90-days.ics")
	case "api/forecast.csv":
		a.forecastDownload(w, r, EncodeForecastCSV, "text/csv; charset=utf-8", "SubLedger-90-days.csv")
	case "api/preferences":
		a.preferences(w, r)
	case "api/status":
		if allowMethod(w, r, http.MethodGet) {
			a.status(w)
		}
	case "api/diagnostics":
		if allowMethod(w, r, http.MethodGet) {
			a.diagnostics(w)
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
		if action, ok := strings.CutPrefix(path, "api/backup-center/"); ok {
			a.backupCenter(w, r, action)
			return
		}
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
		ledger, revision, ready := a.store.current()
		if !ready {
			writeError(w, http.StatusConflict, unreadableMessage)
			return
		}
		writeLedgerRevision(w, revision)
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
	revision, failure := a.store.save(&ledger, expected, backup)
	if failure != nil {
		writeError(w, failure.status, failure.message)
		return
	}
	writeLedgerRevision(w, revision)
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
	statusCounts := make(map[string]int, len(statusTitles))
	for status := range statusTitles {
		statusCounts[status] = 0
	}
	currencyCounts := make(map[string]int)
	for _, record := range ledger.Subscriptions {
		statusCounts[record.Status]++
		currencyCounts[record.CurrencyCode]++
	}
	current, _, ready := a.store.current()
	var changes *backupChangeSummary
	if ready {
		summary := compareBackups(current, ledger)
		changes = &summary
	}
	writeJSON(w, struct {
		Subscriptions   int                  `json:"subscriptions"`
		Budgets         int                  `json:"budgets"`
		StatusCounts    map[string]int       `json:"statusCounts"`
		CurrencyCounts  map[string]int       `json:"currencyCounts"`
		Payments        int                  `json:"payments,omitempty"`
		BillingReviews  int                  `json:"billingReviews,omitempty"`
		LifecycleEvents int                  `json:"lifecycleEvents,omitempty"`
		Changes         *backupChangeSummary `json:"changes,omitempty"`
	}{len(ledger.Subscriptions), len(ledger.Budgets), statusCounts, currencyCounts, len(ledger.Payments), len(ledger.BillingReviews), len(ledger.LifecycleEvents), changes})
}

type backupChangeCounts struct {
	Added   int `json:"added"`
	Updated int `json:"updated"`
	Removed int `json:"removed"`
}

type backupChangeSummary struct {
	Subscriptions   backupChangeCounts  `json:"subscriptions"`
	Payments        backupChangeCounts  `json:"payments"`
	Budgets         backupChangeCounts  `json:"budgets"`
	BillingReviews  *backupChangeCounts `json:"billingReviews,omitempty"`
	LifecycleEvents *backupChangeCounts `json:"lifecycleEvents,omitempty"`
	RecentlyDeleted *backupChangeCounts `json:"recentlyDeleted,omitempty"`
	ActionCenter    *backupChangeCounts `json:"actionCenter,omitempty"`
}

func compareBackups(current, incoming Ledger) backupChangeSummary {
	return backupChangeSummary{
		Subscriptions: backupDiff(indexForBackup(current.Subscriptions, func(row Subscription) string { return strings.ToUpper(row.ID) }),
			indexForBackup(incoming.Subscriptions, func(row Subscription) string { return strings.ToUpper(row.ID) })),
		Payments: backupDiff(indexForBackup(current.Payments, func(row Payment) string { return strings.ToUpper(row.ID) }),
			indexForBackup(incoming.Payments, func(row Payment) string { return strings.ToUpper(row.ID) })),
		Budgets: backupDiff(current.Budgets, incoming.Budgets),
		BillingReviews: optionalBackupChange(backupDiff(indexForBackup(current.BillingReviews, func(row BillingReview) string { return billKey(row.SubscriptionID, row.Date) }),
			indexForBackup(incoming.BillingReviews, func(row BillingReview) string { return billKey(row.SubscriptionID, row.Date) }))),
		LifecycleEvents: optionalBackupChange(backupDiff(indexForBackup(current.LifecycleEvents, func(row LifecycleEvent) string { return strings.ToUpper(row.ID) }),
			indexForBackup(incoming.LifecycleEvents, func(row LifecycleEvent) string { return strings.ToUpper(row.ID) }))),
		RecentlyDeleted: optionalBackupChange(backupDiff(indexForBackup(current.RecentlyDeleted, func(row DeletedSubscription) string { return strings.ToUpper(row.Subscription.ID) }),
			indexForBackup(incoming.RecentlyDeleted, func(row DeletedSubscription) string { return strings.ToUpper(row.Subscription.ID) }))),
		ActionCenter: optionalBackupChange(backupActionCenterDiff(current.ActionCenter, incoming.ActionCenter)),
	}
}

func backupActionCenterDiff(current, incoming *LocalActionSettings) backupChangeCounts {
	switch {
	case current == nil && incoming != nil:
		return backupChangeCounts{Added: 1}
	case current != nil && incoming == nil:
		return backupChangeCounts{Removed: 1}
	case !reflect.DeepEqual(current, incoming):
		return backupChangeCounts{Updated: 1}
	default:
		return backupChangeCounts{}
	}
}

func optionalBackupChange(counts backupChangeCounts) *backupChangeCounts {
	if counts == (backupChangeCounts{}) {
		return nil
	}
	return &counts
}

func indexForBackup[T any](rows []T, key func(T) string) map[string]T {
	index := make(map[string]T, len(rows))
	for _, row := range rows {
		index[key(row)] = row
	}
	return index
}

func backupDiff[T any](old, new map[string]T) backupChangeCounts {
	var counts backupChangeCounts
	for key, original := range old {
		replacement, exists := new[key]
		if !exists {
			counts.Removed++
		} else if !reflect.DeepEqual(original, replacement) {
			counts.Updated++
		}
	}
	for key := range new {
		if _, found := old[key]; !found {
			counts.Added++
		}
	}
	return counts
}

func (a *appHandler) rollbackBackup(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodPost) {
		return
	}
	expected := r.Header.Get("If-Match")
	if expected == "" {
		writeError(w, http.StatusPreconditionRequired, "请重新读取当前账本后再撤销导入。")
		return
	}
	ledger, revision, failure := a.store.undoImport(expected)
	if failure != nil {
		writeError(w, failure.status, failure.message)
		return
	}
	writeLedgerRevision(w, revision)
	writeJSON(w, ledger)
}

func (a *appHandler) reload(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodPost) {
		return
	}
	ledger, revision, failure := a.store.reload()
	if failure != nil {
		writeError(w, failure.status, failure.message)
		return
	}
	writeLedgerRevision(w, revision)
	writeJSON(w, ledger)
}

func (a *appHandler) downloadUnreadableLedger(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodGet) {
		return
	}
	a.store.mu.RLock()
	defer a.store.mu.RUnlock()
	if !a.store.unreadable {
		writeError(w, http.StatusConflict, "当前没有需要下载的损坏账本文件。")
		return
	}
	file, observed, err := openLedgerFile(a.store.file)
	if err != nil {
		writeError(w, http.StatusConflict, "无法打开原账本文件。")
		return
	}
	defer file.Close()
	const (
		filename  = "SubLedger-unreadable-ledger.json"
		mediaType = "application/octet-stream"
	)
	if observed.info.Size() <= maxLedgerSize {
		data, observed, err := readOpenLedgerBytes(file, observed)
		if err != nil || !a.store.disk.matches(observed) {
			writeError(w, http.StatusConflict, staleDisk)
			return
		}
		writeDownload(w, mediaType, filename, data)
		return
	}
	if !a.store.disk.matches(observed) {
		writeError(w, http.StatusConflict, staleDisk)
		return
	}
	writeDownloadHeaders(w, mediaType, filename)
	http.ServeContent(w, r, filename, time.Time{}, file)
}

func writeLedgerRevision(w http.ResponseWriter, revision ledgerRevision) {
	w.Header().Set("ETag", revision.tag)
	w.Header().Set(rollbackHeader, strconv.FormatBool(revision.rollbackAvailable))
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

func (a *appHandler) csv(w http.ResponseWriter, r *http.Request, filename string, encode func(Ledger) ([]byte, error)) {
	if !allowMethod(w, r, http.MethodGet) {
		return
	}
	ledger, _, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	data, err := encode(ledger)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法生成 CSV 导出文件。")
		return
	}
	writeDownload(w, "text/csv; charset=utf-8", filename, data)
}

type appPreferences struct {
	AppLanguage            string `json:"appLanguage"`
	AppearanceMode         string `json:"appearanceMode"`
	HomeView               string `json:"homeView"`
	CardDensity            string `json:"cardDensity"`
	CardDefaultPreset      string `json:"cardDefaultPreset"`
	CardDynamicBackgrounds bool   `json:"cardDynamicBackgrounds"`
	CardGloss              bool   `json:"cardGloss"`
	CardTilt               bool   `json:"cardTilt"`
	CardParallax           bool   `json:"cardParallax"`
	CardHaptics            bool   `json:"cardHaptics"`
	CardReduceOnLowPower   bool   `json:"cardReduceOnLowPower"`
	CardSounds             bool   `json:"cardSounds"`
	CardDeleteEffect       string `json:"cardDeleteEffect"`
	CardAnimationSpeed     string `json:"cardAnimationSpeed"`
}

const maxPreferencesBytes = 1024

type preferenceUpdate struct {
	AppLanguage            *string `json:"appLanguage"`
	AppearanceMode         *string `json:"appearanceMode"`
	HomeView               *string `json:"homeView"`
	CardDensity            *string `json:"cardDensity"`
	CardDefaultPreset      *string `json:"cardDefaultPreset"`
	CardDynamicBackgrounds *bool   `json:"cardDynamicBackgrounds"`
	CardGloss              *bool   `json:"cardGloss"`
	CardTilt               *bool   `json:"cardTilt"`
	CardParallax           *bool   `json:"cardParallax"`
	CardHaptics            *bool   `json:"cardHaptics"`
	CardReduceOnLowPower   *bool   `json:"cardReduceOnLowPower"`
	CardSounds             *bool   `json:"cardSounds"`
	CardDeleteEffect       *string `json:"cardDeleteEffect"`
	CardAnimationSpeed     *string `json:"cardAnimationSpeed"`
}

func readPreferenceUpdate(input io.Reader) (preferenceUpdate, error) {
	var update preferenceUpdate
	data, err := io.ReadAll(io.LimitReader(input, maxPreferencesBytes+1))
	if err != nil {
		return update, err
	}
	if len(data) > maxPreferencesBytes || json.Unmarshal(data, &update) != nil || update == (preferenceUpdate{}) {
		return preferenceUpdate{}, errors.New("请选择有效的启动或卡片显示设置。")
	}
	if !optionalOption(update.AppLanguage, "system", "zh-Hans", "zh-Hant", "en", "es", "fr", "de", "pt-BR", "ja", "ko", "ar", "hi", "id", "ru") {
		return preferenceUpdate{}, errors.New("请选择有效的应用语言。")
	}
	if !optionalOption(update.HomeView, "dashboard", "deck", "calendar") || !optionalOption(update.CardDensity, "compact", "standard", "spacious") {
		return preferenceUpdate{}, errors.New("请选择有效的启动页面和卡片密度。")
	}
	if !optionalOption(update.AppearanceMode, "system", "light", "dark") ||
		(update.CardDefaultPreset != nil && *update.CardDefaultPreset != "" && !validCardPreset(*update.CardDefaultPreset)) ||
		!optionalOption(update.CardDeleteEffect, "shred", "pixel", "paper", "fade", "none") ||
		!optionalOption(update.CardAnimationSpeed, "simple", "standard", "immersive") {
		return preferenceUpdate{}, errors.New("请选择有效的外观和动画设置。")
	}
	return update, nil
}

func (update preferenceUpdate) apply(preferences appPreferences) appPreferences {
	if update.AppLanguage != nil {
		preferences.AppLanguage = *update.AppLanguage
	}
	if update.AppearanceMode != nil {
		preferences.AppearanceMode = *update.AppearanceMode
	}
	if update.HomeView != nil {
		preferences.HomeView = *update.HomeView
	}
	if update.CardDensity != nil {
		preferences.CardDensity = *update.CardDensity
	}
	if update.CardDefaultPreset != nil {
		preferences.CardDefaultPreset = *update.CardDefaultPreset
	}
	if update.CardDynamicBackgrounds != nil {
		preferences.CardDynamicBackgrounds = *update.CardDynamicBackgrounds
	}
	if update.CardGloss != nil {
		preferences.CardGloss = *update.CardGloss
	}
	if update.CardTilt != nil {
		preferences.CardTilt = *update.CardTilt
	}
	if update.CardParallax != nil {
		preferences.CardParallax = *update.CardParallax
	}
	if update.CardHaptics != nil {
		preferences.CardHaptics = *update.CardHaptics
	}
	if update.CardReduceOnLowPower != nil {
		preferences.CardReduceOnLowPower = *update.CardReduceOnLowPower
	}
	if update.CardSounds != nil {
		preferences.CardSounds = *update.CardSounds
	}
	if update.CardDeleteEffect != nil {
		preferences.CardDeleteEffect = *update.CardDeleteEffect
	}
	if update.CardAnimationSpeed != nil {
		preferences.CardAnimationSpeed = *update.CardAnimationSpeed
	}
	return preferences
}

func readPreferences(path string) appPreferences {
	preferences := appPreferences{
		AppLanguage: "system", AppearanceMode: "system", HomeView: "dashboard", CardDensity: "standard",
		CardDynamicBackgrounds: true, CardGloss: true, CardTilt: true, CardParallax: true,
		CardHaptics: true, CardReduceOnLowPower: true, CardDeleteEffect: "shred", CardAnimationSpeed: "standard",
	}
	file, _, err := openLedgerFile(path)
	if err != nil {
		return preferences
	}
	defer file.Close()
	update, err := readPreferenceUpdate(file)
	if err != nil {
		return preferences
	}
	return update.apply(preferences)
}

func savePreferences(path string, preferences appPreferences) error {
	data, err := json.Marshal(preferences)
	if err != nil {
		return err
	}
	return writeLocalFile(path, data)
}

func (a *appHandler) preferences(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodGet, http.MethodPut) {
		return
	}
	path := filepath.Join(a.store.directory, "preferences.json")
	if r.Method == http.MethodGet {
		a.store.mu.RLock()
		preferences := readPreferences(path)
		a.store.mu.RUnlock()
		writeJSON(w, preferences)
		return
	}
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		writeError(w, http.StatusUnsupportedMediaType, "请提供 JSON 数据。")
		return
	}
	update, err := readPreferenceUpdate(http.MaxBytesReader(w, r.Body, maxPreferencesBytes))
	if err != nil {
		var limit *http.MaxBytesError
		if errors.As(err, &limit) {
			writeError(w, http.StatusRequestEntityTooLarge, "启动设置的数据过大。")
		} else {
			writeError(w, http.StatusBadRequest, err.Error())
		}
		return
	}
	a.store.mu.Lock()
	preferences := update.apply(readPreferences(path))
	err = savePreferences(path, preferences)
	a.store.mu.Unlock()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法保存显示设置。")
		return
	}
	writeJSON(w, preferences)
}

func (a *appHandler) forecastDownload(w http.ResponseWriter, r *http.Request, encode func(Ledger, BillingDay) ([]byte, error), mediaType, filename string) {
	if !allowMethod(w, r, http.MethodGet) {
		return
	}
	ledger, _, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	now := time.Now()
	start := BillingDay{Year: now.Year(), Month: int(now.Month()), Day: now.Day()}
	data, err := encode(ledger, start)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法生成扣费预测文件。")
		return
	}
	writeDownload(w, mediaType, filename, data)
}

func (a *appHandler) status(w http.ResponseWriter) {
	a.store.mu.RLock()
	defer a.store.mu.RUnlock()
	state := "ready"
	if a.store.unreadable {
		state = "unreadable"
	}
	writeJSON(w, map[string]any{
		"appVersion":        appVersion,
		"storageState":      state,
		"message":           a.store.lastMessage,
		"dataDirectory":     a.store.directory,
		"repositoryURL":     repositoryURL,
		"actionsURL":        repositoryURL + "/actions",
		"issuesURL":         repositoryURL + "/issues",
		"rollbackAvailable": a.store.rollbackAvailable,
	})
}

func (a *appHandler) diagnostics(w http.ResponseWriter) {
	ledger, revision, ready := a.store.current()
	report := struct {
		AppVersion        string `json:"appVersion"`
		StorageState      string `json:"storageState"`
		SubscriptionCount *int   `json:"subscriptionCount"`
		BudgetCount       *int   `json:"budgetCount"`
		RollbackAvailable bool   `json:"rollbackAvailable"`
	}{AppVersion: appVersion, StorageState: "unreadable"}
	if ready {
		subscriptions, budgets := len(ledger.Subscriptions), len(ledger.Budgets)
		report.StorageState = "ready"
		report.SubscriptionCount = &subscriptions
		report.BudgetCount = &budgets
		report.RollbackAvailable = revision.rollbackAvailable
	}
	writeJSON(w, report)
}

func writeDownload(w http.ResponseWriter, mediaType, name string, data []byte) {
	writeDownloadHeaders(w, mediaType, name)
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	_, _ = w.Write(data)
}

func writeDownloadHeaders(w http.ResponseWriter, mediaType, name string) {
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": name}))
	w.Header().Set("Content-Type", mediaType)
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
