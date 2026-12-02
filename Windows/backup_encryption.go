package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"net/http"
)

const (
	backupEnvelopeFormat      = "subledger-encrypted-backup"
	backupEnvelopeKDF         = "pbkdf2-sha256"
	backupEnvelopeVersion     = 1
	backupEnvelopeIterations  = 600_000
	backupEnvelopeMaximumSize = 46 * 1024 * 1024
)

var backupEnvelopeAAD = []byte("SubLedger backup v1")
var backupUnlockError = errors.New("无法解锁备份。请核对密码或选择完整的备份文件。")

type backupEnvelope struct {
	Format     string `json:"format"`
	Version    int    `json:"version"`
	KDF        string `json:"kdf"`
	Iterations int    `json:"iterations"`
	Salt       []byte `json:"salt"`
	Nonce      []byte `json:"nonce"`
	Ciphertext []byte `json:"ciphertext"`
}

// A single PBKDF2 block derives exactly one 256-bit AES key.
func deriveBackupKey(password string, salt []byte) [32]byte {
	mac := hmac.New(sha256.New, []byte(password))
	mac.Write(salt)
	mac.Write([]byte{0, 0, 0, 1})
	var round, key [32]byte
	mac.Sum(round[:0])
	copy(key[:], round[:])
	for i := 1; i < backupEnvelopeIterations; i++ {
		mac.Reset()
		mac.Write(round[:])
		mac.Sum(round[:0])
		for j := range key {
			key[j] ^= round[j]
		}
	}
	return key
}

func backupCipher(password string, salt []byte) (cipher.AEAD, error) {
	key := deriveBackupKey(password, salt)
	block, err := aes.NewCipher(key[:])
	clear(key[:])
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

func makeEncryptedBackup(plaintext []byte, password string) (backupEnvelope, error) {
	if len(plaintext) == 0 || len(plaintext) > maxLedgerSize || len(password) == 0 || len(password) > 1024 {
		return backupEnvelope{}, errors.New("请输入有效的备份密码，长度不得超过 1024 个字节。")
	}
	header := backupEnvelope{
		Format: backupEnvelopeFormat, Version: backupEnvelopeVersion, KDF: backupEnvelopeKDF, Iterations: backupEnvelopeIterations,
		Salt: make([]byte, 16), Nonce: make([]byte, 12),
	}
	if _, err := rand.Read(header.Salt); err != nil {
		return backupEnvelope{}, err
	}
	if _, err := rand.Read(header.Nonce); err != nil {
		return backupEnvelope{}, err
	}
	aead, err := backupCipher(password, header.Salt)
	if err != nil {
		return backupEnvelope{}, err
	}
	header.Ciphertext = aead.Seal(nil, header.Nonce, plaintext, backupEnvelopeAAD)
	return header, nil
}

func unlockEncryptedBackup(header backupEnvelope, password string) (Ledger, error) {
	if header.Format != backupEnvelopeFormat || header.Version != backupEnvelopeVersion ||
		header.KDF != backupEnvelopeKDF || header.Iterations != backupEnvelopeIterations ||
		len(header.Salt) != 16 || len(header.Nonce) != 12 || len(header.Ciphertext) <= 16 ||
		len(header.Ciphertext) > maxLedgerSize+16 || len(password) == 0 || len(password) > 1024 {
		return Ledger{}, backupUnlockError
	}
	aead, err := backupCipher(password, header.Salt)
	if err != nil {
		return Ledger{}, backupUnlockError
	}
	plaintext, err := aead.Open(nil, header.Nonce, header.Ciphertext, backupEnvelopeAAD)
	if err != nil {
		return Ledger{}, backupUnlockError
	}
	defer clear(plaintext)
	return DecodeBackup(bytes.NewReader(plaintext))
}

func (a *appHandler) encryptedBackup(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodPost) {
		return
	}
	var request struct {
		Password string `json:"password"`
	}
	if !readBoundedJSON(w, r, 16_384, &request) {
		return
	}
	if len(request.Password) == 0 || len(request.Password) > 1024 {
		writeError(w, http.StatusBadRequest, "请输入有效的备份密码，长度不得超过 1024 个字节。")
		return
	}
	ledger, _, ready := a.store.current()
	if !ready {
		writeError(w, http.StatusConflict, unreadableMessage)
		return
	}
	data, err := EncodeBackup(ledger)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法生成备份。")
		return
	}
	defer clear(data)
	envelope, err := makeEncryptedBackup(data, request.Password)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法加密备份。")
		return
	}
	body, err := json.Marshal(envelope)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "无法生成加密备份文件。")
		return
	}
	writeDownload(w, "application/json; charset=utf-8", "SubLedger-backup.subledger", body)
}

func (a *appHandler) unlockBackup(w http.ResponseWriter, r *http.Request) {
	if !allowMethod(w, r, http.MethodPost) {
		return
	}
	var request struct {
		Password string         `json:"password"`
		Envelope backupEnvelope `json:"envelope"`
	}
	if !readBoundedJSON(w, r, backupEnvelopeMaximumSize, &request) {
		return
	}
	ledger, err := unlockEncryptedBackup(request.Envelope, request.Password)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	data, err := EncodeBackup(ledger)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	defer clear(data)
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Write(data)
}
