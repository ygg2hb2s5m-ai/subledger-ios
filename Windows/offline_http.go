package main

import (
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"slices"
	"strings"
	"time"
)

func readBoundedJSON[T any](w http.ResponseWriter, r *http.Request, limit int64, result *T) bool {
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		writeError(w, http.StatusUnsupportedMediaType, "请提供 JSON 数据。")
		return false
	}
	if r.ContentLength > limit {
		writeError(w, http.StatusRequestEntityTooLarge, "数据超过支持的大小。")
		return false
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	if err := decoder.Decode(result); err != nil {
		var sizeError *http.MaxBytesError
		if errors.As(err, &sizeError) {
			writeError(w, http.StatusRequestEntityTooLarge, "数据超过支持的大小。")
		} else {
			writeError(w, http.StatusBadRequest, "无法读取提供的数据。")
		}
		return false
	}
	var trailing json.RawMessage
	if decoder.Decode(&trailing) != io.EOF {
		writeError(w, http.StatusBadRequest, "请求只应包含一个 JSON 对象。")
		return false
	}
	return true
}

func (a *appHandler) bills(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodGet) {
		return
	}
	ledger, revision, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	now := time.Now()
	today := billingDay(now)
	first, last := billingDay(now.AddDate(0, 0, -30)), billingDay(now.AddDate(0, 0, 30))
	query := r.URL.Query()
	var err error
	if query.Has("from") {
		first, err = parseCivilDate(query.Get("from"))
	}
	if err == nil && query.Has("through") {
		last, err = parseCivilDate(query.Get("through"))
	}
	if err != nil || first.order() > last.order() || !last.utcDate().Before(first.utcDate().AddDate(0, 0, maxScheduleDays)) {
		writeError(w, http.StatusBadRequest, "请选择有效的账单日期，范围最多 366 天。")
		return
	}
	writeLedgerRevision(w, revision)
	writeJSON(w, struct {
		Bills []ExpectedBill `json:"bills"`
	}{expectedBills(ledger, first, last, today, !query.Has("from") && !query.Has("through"))})
}

func (a *appHandler) actionCenter(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodGet, http.MethodPut) {
		return
	}
	ledger, revision, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	if r.Method == http.MethodPut {
		expected := r.Header.Get("If-Match")
		if expected == "" {
			writeError(w, http.StatusPreconditionRequired, "请重新读取当前账本后再修改待办。")
			return
		}
		var settings LocalActionSettings
		if !readBoundedJSON(w, r, 2*1024*1024, &settings) {
			return
		}
		if err := settings.validate(); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		ledger.ActionCenter = &settings
		next, failure := a.store.save(&ledger, expected, false)
		if failure != nil {
			writeError(w, failure.status, failure.message)
			return
		}
		revision = next
	}
	var backupIssue string
	if a.store.backups != nil {
		status := a.store.backups.status()
		backupIssue = status.Message
		if backupIssue == "" && status.Settings.Enabled && len(ledger.Subscriptions) > 0 &&
			(status.LastAutomaticAt == nil || status.LastAutomaticAt.Before(time.Now().AddDate(0, 0, -7))) {
			backupIssue = "近 7 天没有成功的自动备份。"
		}
	}
	writeLedgerRevision(w, revision)
	writeJSON(w, computeActions(ledger, billingDay(time.Now()), backupIssue))
}

func (a *appHandler) deletedSubscription(w http.ResponseWriter, r *http.Request, purge bool) {
	if !allowMethod(w, r, http.MethodPost) {
		return
	}
	expected := r.Header.Get("If-Match")
	if expected == "" {
		writeError(w, http.StatusPreconditionRequired, "请重新读取当前账本后再操作。")
		return
	}
	var input struct {
		ID string `json:"id"`
	}
	if !readBoundedJSON(w, r, 1024, &input) {
		return
	}
	if !validIdentifier(input.ID) {
		writeError(w, http.StatusBadRequest, "订阅编号无效。")
		return
	}
	ledger, revision, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	if expected != revision.tag {
		writeError(w, http.StatusPreconditionFailed, staleRevision)
		return
	}
	today := billingDay(time.Now())
	for _, item := range ledger.RecentlyDeleted {
		if !strings.EqualFold(item.Subscription.ID, input.ID) || !deletedStillRestorable(item, today) {
			continue
		}
		if purge {
			ledger.purgeDeletedID = strings.ToLower(input.ID)
		} else {
			ledger.Subscriptions = append(slices.Clone(ledger.Subscriptions), item.Subscription)
		}
		next, failure := a.store.save(&ledger, expected, false)
		if failure != nil {
			writeError(w, failure.status, failure.message)
			return
		}
		writeLedgerRevision(w, next)
		writeJSON(w, ledger)
		return
	}
	writeError(w, http.StatusNotFound, "找不到可处理的最近删除记录。")
}
