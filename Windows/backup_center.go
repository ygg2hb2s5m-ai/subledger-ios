package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	backupTimestampLayout = "20060102T150405.000000000Z"
	backupSettingsMessage = "无法读取自动备份设置。历史备份已保留，可以重新保存设置。"
	backupHistoryMessage  = "无法读取本地备份历史。请检查数据目录。"
	backupCreateMessage   = "无法创建本地备份。请检查数据目录的写入权限和可用空间。"
)

var errCheckpointDamaged = errors.New("此备份无法通过完整性检查。可以尝试其他历史版本。")

type backupSettings struct {
	Enabled   bool `json:"enabled"`
	Retention int  `json:"retention"`
}

func (settings backupSettings) valid() bool {
	switch settings.Retention {
	case 7, 15, 30, 90:
		return true
	default:
		return false
	}
}

type backupEntry struct {
	ID        string    `json:"id"`
	CreatedAt time.Time `json:"createdAt"`
	Kind      string    `json:"kind"`
	Bytes     int64     `json:"bytes"`
	digest    string
}

type backupCenterStatus struct {
	Settings        backupSettings   `json:"settings"`
	Entries         []backupEntry    `json:"entries"`
	LastAutomaticAt *time.Time       `json:"lastAutomaticAt,omitempty"`
	Message         string           `json:"message,omitempty"`
	Integrity       *backupIntegrity `json:"integrity,omitempty"`
}

type backupIntegrity struct {
	State     string    `json:"state"`
	CheckedAt time.Time `json:"checkedAt"`
	Bytes     *int64    `json:"bytes,omitempty"`
	*BackupIntegrityCounts
}

type BackupIntegrityCounts struct {
	Subscriptions              int `json:"subscriptions"`
	Payments                   int `json:"payments"`
	BillingReviews             int `json:"billingReviews"`
	LifecycleEvents            int `json:"lifecycleEvents"`
	DetachedPayments           int `json:"detachedPayments"`
	MissingReviewSubscriptions int `json:"missingReviewSubscriptions"`
	MissingLinkedPayments      int `json:"missingLinkedPayments"`
}

type backupCenter struct {
	mu            sync.Mutex
	directory     string
	writerVersion string
	lastMessage   string
}

func newBackupCenter(directory string) *backupCenter {
	return &backupCenter{directory: filepath.Join(directory, "backup-center")}
}

// startup runs only for a readable, existing ledger. The civil day follows
// the launcher clock while identifiers and API timestamps remain in UTC.
func (c *backupCenter) startup(data []byte, now time.Time) {
	if len(data) == 0 {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	settings, err := c.readSettings()
	if err != nil || !settings.Enabled {
		return
	}
	entries, err := c.entries()
	if err != nil {
		c.lastMessage = backupHistoryMessage
		return
	}
	localDay := now.Format(time.DateOnly)
	for _, entry := range entries {
		if entry.Kind == "daily" && entry.CreatedAt.In(now.Location()).Format(time.DateOnly) == localDay {
			if _, err := c.readEntry(entry); err == nil {
				return
			}
		}
	}
	if err := c.saveCheckpoint(data, now, "daily"); err != nil {
		c.lastMessage = err.Error()
	}
}

// beforeWrite protects the exact bytes read from disk while the ledger's
// mutation lock is held. A failed mandatory checkpoint leaves the old ledger
// untouched. Unknown older app versions receive the same protection.
func (c *backupCenter) beforeWrite(previous []byte, now time.Time) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.writerVersion == "" {
		if stored, err := c.readSmallFile("writer-version"); err == nil {
			c.writerVersion = strings.TrimSpace(string(stored))
		}
	}
	if len(previous) > 0 {
		var header struct {
			Version int `json:"version"`
		}
		if err := json.Unmarshal(bytes.TrimPrefix(previous, []byte("\ufeff")), &header); err != nil {
			return errCheckpointDamaged
		}
		if header.Version < backupVersion || c.writerVersion != appVersion {
			if err := c.preserveBeforeUpgrade(previous, now); err != nil {
				c.lastMessage = err.Error()
				return err
			}
		}
	}
	if c.writerVersion != appVersion {
		c.writerVersion = appVersion
		if err := c.writeFile("writer-version", []byte(appVersion+"\n")); err != nil {
			// An existing ledger has already been checkpointed. If the version
			// marker cannot be stored, its content digest prevents duplicates.
			c.lastMessage = "无法保存备份版本标记。账本的已验证备份仍可使用。"
		}
	}
	return nil
}

func (c *backupCenter) preserveBeforeUpgrade(previous []byte, now time.Time) error {
	entries, err := c.entries()
	if err != nil {
		return errors.New(backupHistoryMessage)
	}
	digest := digestOf(previous)
	for _, entry := range entries {
		if entry.Kind == "upgrade" && entry.digest == digest {
			if _, err := c.readEntry(entry); err == nil {
				return nil
			}
		}
	}
	return c.saveCheckpoint(previous, now, "upgrade")
}

func (c *backupCenter) checkpoint(data []byte, now time.Time) (backupCenterStatus, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if err := c.saveCheckpoint(data, now, "manual"); err != nil {
		c.lastMessage = err.Error()
		return backupCenterStatus{}, err
	}
	return c.statusLocked(), nil
}

func (c *backupCenter) saveCheckpoint(data []byte, now time.Time, kind string) error {
	if _, err := DecodeBackup(bytes.NewReader(data)); err != nil {
		return errCheckpointDamaged
	}
	id := now.UTC().Format(backupTimestampLayout) + "-" + kind + "-" + digestOf(data)
	if err := c.writeFile(id+".json", data); err != nil {
		return errors.New(backupCreateMessage)
	}
	c.lastMessage = ""
	if settings, err := c.readSettings(); err == nil {
		c.prune(settings.Retention, id)
	}
	return nil
}

func (c *backupCenter) status() backupCenterStatus {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.statusLocked()
}

func (c *backupCenter) statusLocked() backupCenterStatus {
	settings, settingsError := c.readSettings()
	entries, entryError := c.entries()
	status := backupCenterStatus{Settings: settings, Entries: entries, Message: c.lastMessage}
	if settingsError != nil {
		status.Message = backupSettingsMessage
	}
	if entryError != nil {
		status.Message = backupHistoryMessage
	}
	for _, entry := range entries {
		if entry.Kind == "daily" {
			date := entry.CreatedAt
			status.LastAutomaticAt = &date
			break
		}
	}
	return status
}

func (c *backupCenter) setSettings(settings backupSettings) (backupCenterStatus, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	data, err := json.Marshal(settings)
	if err != nil || c.writeFile("settings.json", data) != nil {
		return backupCenterStatus{}, errors.New("无法保存自动备份设置。请检查数据目录的写入权限。")
	}
	c.lastMessage = ""
	c.prune(settings.Retention, "")
	return c.statusLocked(), nil
}

func (c *backupCenter) readSettings() (backupSettings, error) {
	defaults := backupSettings{Enabled: true, Retention: 30}
	data, err := c.readSmallFile("settings.json")
	if errors.Is(err, os.ErrNotExist) {
		return defaults, nil
	}
	if err != nil {
		return defaults, err
	}
	settings, err := decodeBackupSettings(data)
	if err != nil {
		return defaults, err
	}
	return settings, nil
}

func decodeBackupSettings(data []byte) (backupSettings, error) {
	var document struct {
		Enabled   *bool `json:"enabled"`
		Retention int   `json:"retention"`
	}
	if err := json.Unmarshal(data, &document); err != nil || document.Enabled == nil {
		return backupSettings{}, errors.New("请选择有效的自动备份设置。")
	}
	settings := backupSettings{Enabled: *document.Enabled, Retention: document.Retention}
	if !settings.valid() {
		return backupSettings{}, errors.New("可保留 7、15、30 或 90 个备份版本。")
	}
	return settings, nil
}

func (c *backupCenter) entries() ([]backupEntry, error) {
	entries := []backupEntry{}
	if err := c.checkDirectory(false); errors.Is(err, os.ErrNotExist) {
		return entries, nil
	} else if err != nil {
		return entries, err
	}
	files, err := os.ReadDir(c.directory)
	if err != nil {
		return entries, err
	}
	for _, file := range files {
		id, jsonFile := strings.CutSuffix(file.Name(), ".json")
		entry, recognized := parseBackupEntry(id)
		if !jsonFile || !recognized || !file.Type().IsRegular() {
			continue
		}
		info, err := file.Info()
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		entry.Bytes = info.Size()
		entries = append(entries, entry)
	}
	sort.Slice(entries, func(i, j int) bool { return entries[i].ID > entries[j].ID })
	return entries, nil
}

func parseBackupEntry(id string) (backupEntry, bool) {
	parts := strings.SplitN(id, "-", 3)
	if len(parts) != 3 || len(parts[2]) != 64 || parts[2] != strings.ToLower(parts[2]) {
		return backupEntry{}, false
	}
	if _, err := hex.DecodeString(parts[2]); err != nil {
		return backupEntry{}, false
	}
	if kind := parts[1]; kind != "daily" && kind != "manual" && kind != "upgrade" {
		return backupEntry{}, false
	}
	date, err := time.Parse(backupTimestampLayout, parts[0])
	if err != nil || date.Format(backupTimestampLayout) != parts[0] {
		return backupEntry{}, false
	}
	return backupEntry{ID: id, CreatedAt: date, Kind: parts[1], digest: parts[2]}, true
}

func (c *backupCenter) download(id string) ([]byte, error) {
	entry, ok := parseBackupEntry(id)
	if !ok {
		return nil, os.ErrNotExist
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.readEntry(entry)
}

func (c *backupCenter) readEntry(entry backupEntry) ([]byte, error) {
	if err := c.checkDirectory(false); err != nil {
		return nil, err
	}
	data, observed, err := readLedgerBytes(filepath.Join(c.directory, entry.ID+".json"))
	if errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	if err != nil || observed.digest != entry.digest {
		return nil, errCheckpointDamaged
	}
	if _, err := DecodeBackup(bytes.NewReader(data)); err != nil {
		return nil, errCheckpointDamaged
	}
	return data, nil
}

func (c *backupCenter) prune(retention int, newestID string) {
	entries, err := c.entries()
	if err != nil {
		c.lastMessage = backupHistoryMessage
		return
	}
	if len(entries) <= retention {
		return
	}
	// Keep a newly written checkpoint even if the system clock moved back.
	// Before deleting old files, make sure at least one retained one works.
	kept := entries[:retention]
	removed := entries[retention:]
	verifiedKeep := false
	for i, entry := range removed {
		if entry.ID == newestID {
			kept[len(kept)-1], removed[i] = removed[i], kept[len(kept)-1]
			verifiedKeep = true
			break
		}
	}
	for _, entry := range kept {
		if verifiedKeep || entry.ID == newestID {
			verifiedKeep = true
			break
		}
		if _, err := c.readEntry(entry); err == nil {
			verifiedKeep = true
			break
		}
	}
	if !verifiedKeep {
		c.lastMessage = "近期备份未能通过完整性检查。其余历史版本已保留。"
		return
	}
	for _, entry := range removed {
		if err := removeFile(filepath.Join(c.directory, entry.ID+".json")); err != nil {
			c.lastMessage = "无法清理过期备份。已保留剩余历史版本。"
		}
	}
}

func (c *backupCenter) checkDirectory(create bool) error {
	if create {
		if err := os.Mkdir(c.directory, 0o700); err != nil && !errors.Is(err, os.ErrExist) {
			return err
		}
	}
	info, err := os.Lstat(c.directory)
	if err != nil {
		return err
	}
	if !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return errors.New(backupHistoryMessage)
	}
	return nil
}

func (c *backupCenter) readSmallFile(name string) ([]byte, error) {
	if err := c.checkDirectory(false); err != nil {
		return nil, err
	}
	file, _, err := openLedgerFile(filepath.Join(c.directory, name))
	if err != nil {
		return nil, err
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, 1025))
	if len(data) > 1024 {
		return nil, errors.New(backupSettingsMessage)
	}
	return data, err
}

func (c *backupCenter) writeFile(name string, data []byte) error {
	if err := c.checkDirectory(true); err != nil {
		return err
	}
	path := filepath.Join(c.directory, name)
	if info, err := os.Lstat(path); err == nil && !info.Mode().IsRegular() {
		return errors.New(backupHistoryMessage)
	} else if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return writeLocalFile(path, data)
}

func (a *appHandler) backupCenter(w http.ResponseWriter, r *http.Request, action string) {
	center := a.store.backups
	switch action {
	case "":
		if allowMethod(w, r, http.MethodGet) {
			status := center.status()
			status.Integrity = a.store.checkBackupIntegrity()
			writeJSON(w, status)
		}
	case "settings":
		if allowMethod(w, r, http.MethodPut) {
			a.updateBackupSettings(w, r, center)
		}
	case "checkpoint":
		if allowMethod(w, r, http.MethodPost) {
			a.createBackupCheckpoint(w, center)
		}
	default:
		id, found := strings.CutPrefix(action, "entries/")
		if !found {
			writeError(w, http.StatusNotFound, "找不到此备份操作。")
			return
		}
		if allowMethod(w, r, http.MethodGet) {
			data, err := center.download(id)
			if errors.Is(err, os.ErrNotExist) {
				writeError(w, http.StatusNotFound, "找不到此备份。请刷新备份列表。")
			} else if err != nil {
				writeError(w, http.StatusConflict, errCheckpointDamaged.Error())
			} else {
				writeDownload(w, "application/json; charset=utf-8", "SubLedger-"+id+".json", data)
			}
		}
	}
}

func (a *appHandler) updateBackupSettings(w http.ResponseWriter, r *http.Request, center *backupCenter) {
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		writeError(w, http.StatusUnsupportedMediaType, "请提供 JSON 数据。")
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1024))
	if err != nil {
		var limit *http.MaxBytesError
		if errors.As(err, &limit) {
			writeError(w, http.StatusRequestEntityTooLarge, "备份设置的数据过大。")
		} else {
			writeError(w, http.StatusBadRequest, "无法读取备份设置。")
		}
		return
	}
	settings, err := decodeBackupSettings(data)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	status, err := center.setSettings(settings)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	status.Integrity = a.store.checkBackupIntegrity()
	writeJSON(w, status)
}

func (a *appHandler) createBackupCheckpoint(w http.ResponseWriter, center *backupCenter) {
	status, failure := a.store.createBackupCheckpoint(center)
	if failure != nil {
		writeError(w, failure.status, failure.message)
		return
	}
	writeJSON(w, status)
}

func (s *ledgerStore) createBackupCheckpoint(center *backupCenter) (backupCenterStatus, *requestError) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.unreadable {
		return backupCenterStatus{}, &requestError{http.StatusConflict, unreadableMessage}
	}
	data, failure := s.expectDiskRevision()
	if failure != nil {
		return backupCenterStatus{}, failure
	}
	bytesOnDisk := int64(len(data))
	if len(data) == 0 {
		var err error
		data, err = EncodeBackup(s.ledger)
		if err != nil {
			return backupCenterStatus{}, &requestError{http.StatusInternalServerError, backupCreateMessage}
		}
	}
	status, err := center.checkpoint(data, time.Now())
	if err != nil {
		return backupCenterStatus{}, &requestError{http.StatusInternalServerError, err.Error()}
	}
	status.Integrity = inspectLedger(&s.ledger)
	status.Integrity.Bytes = &bytesOnDisk
	return status, nil
}

func (s *ledgerStore) checkBackupIntegrity() *backupIntegrity {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.unreadable {
		return inspectLedger(nil)
	}
	// Do not report that a stale in-memory snapshot verified a changed file.
	data, observed, err := readLedgerBytes(s.file)
	if (err != nil && !errors.Is(err, os.ErrNotExist)) || !s.disk.matches(observed) {
		return inspectLedger(nil)
	}
	report := inspectLedger(&s.ledger)
	bytesOnDisk := int64(len(data))
	report.Bytes = &bytesOnDisk
	return report
}

func inspectLedger(ledger *Ledger) *backupIntegrity {
	report := &backupIntegrity{State: "unreadable", CheckedAt: time.Now().UTC()}
	if ledger == nil {
		return report
	}
	report.State = "ready"
	report.BackupIntegrityCounts = &BackupIntegrityCounts{
		Subscriptions: len(ledger.Subscriptions), Payments: len(ledger.Payments),
		BillingReviews: len(ledger.BillingReviews), LifecycleEvents: len(ledger.LifecycleEvents),
	}
	subscriptions := make(map[string]bool, len(ledger.Subscriptions))
	for _, subscription := range ledger.Subscriptions {
		subscriptions[strings.ToUpper(subscription.ID)] = true
	}
	payments := make(map[string]bool, len(ledger.Payments))
	for _, payment := range ledger.Payments {
		payments[strings.ToUpper(payment.ID)] = true
		if !subscriptions[strings.ToUpper(payment.SubscriptionID)] {
			report.DetachedPayments++
		}
	}
	for _, deleted := range ledger.RecentlyDeleted {
		subscriptions[strings.ToUpper(deleted.Subscription.ID)] = true
	}
	for _, review := range ledger.BillingReviews {
		if !subscriptions[strings.ToUpper(review.SubscriptionID)] {
			report.MissingReviewSubscriptions++
		}
	}
	for _, event := range ledger.LifecycleEvents {
		if event.LinkedPaymentID != nil && !payments[strings.ToUpper(*event.LinkedPaymentID)] {
			report.MissingLinkedPayments++
		}
	}
	return report
}
