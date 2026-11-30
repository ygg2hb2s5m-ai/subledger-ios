package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"syscall"
	"unsafe"
)

var (
	openURL    = syscall.NewLazyDLL("shell32.dll").NewProc("ShellExecuteW")
	messageBox = syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW")
	kernel32   = syscall.NewLazyDLL("kernel32.dll")
	lockFile   = kernel32.NewProc("LockFileEx")
	moveFile   = kernel32.NewProc("MoveFileExW")
)

func defaultDataDirectory() (string, error) {
	directory := os.Getenv("LOCALAPPDATA")
	if directory == "" {
		var err error
		directory, err = os.UserConfigDir()
		if err != nil {
			return "", err
		}
	}
	return filepath.Join(directory, "SubLedger"), nil
}

func openDefaultBrowser(address string) error {
	verb, _ := syscall.UTF16PtrFromString("open")
	target, err := syscall.UTF16PtrFromString(address)
	if err != nil {
		return err
	}
	const showNormal = 1
	result, _, _ := openURL.Call(0, uintptr(unsafe.Pointer(verb)), uintptr(unsafe.Pointer(target)), 0, 0, showNormal)
	if result <= 32 {
		return fmt.Errorf("Windows 错误代码 %d", result)
	}
	return nil
}

func showStartupError(message string) {
	title, _ := syscall.UTF16PtrFromString("订阅账本")
	text, err := syscall.UTF16PtrFromString(message)
	if err != nil {
		fmt.Fprintln(os.Stderr, message)
		return
	}
	const iconError = 0x10
	messageBox.Call(0, uintptr(unsafe.Pointer(text)), uintptr(unsafe.Pointer(title)), iconError)
}

func lockDataDirectory(directory string) (io.Closer, error) {
	file, err := os.OpenFile(filepath.Join(directory, "ledger.lock"), os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	const (
		failImmediately = 0x1
		exclusiveLock   = 0x2
		lockViolation   = syscall.Errno(33)
	)
	var overlap syscall.Overlapped
	success, _, lockError := lockFile.Call(file.Fd(), failImmediately|exclusiveLock, 0, 1, 0, uintptr(unsafe.Pointer(&overlap)))
	if success == 0 {
		_ = file.Close()
		if errors.Is(lockError, lockViolation) {
			return nil, errLedgerLocked
		}
		return nil, lockError
	}
	return file, nil
}

func replaceFile(source, destination string) error {
	from, err := syscall.UTF16PtrFromString(source)
	if err != nil {
		return err
	}
	to, err := syscall.UTF16PtrFromString(destination)
	if err != nil {
		return err
	}
	const (
		replaceExisting = 0x1
		writeThrough    = 0x8
	)
	success, _, moveError := moveFile.Call(uintptr(unsafe.Pointer(from)), uintptr(unsafe.Pointer(to)), replaceExisting|writeThrough)
	if success == 0 {
		return moveError
	}
	return nil
}
