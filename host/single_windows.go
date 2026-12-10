//go:build windows

package main

import (
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

// Named mutex so two usart-status engines cannot fight the same SmartLCD serial port.
// Local\ keeps the lock on this interactive session.
const usartMutexName = `Local\MacStatus.Windows.USART.SingleInstance`

const errorAlreadyExists = 183

var (
	kernel32Single    = syscall.NewLazyDLL("kernel32.dll")
	procCreateMutexW  = kernel32Single.NewProc("CreateMutexW")
	procCloseHandleSI = kernel32Single.NewProc("CloseHandle")
	procSetLastError  = kernel32Single.NewProc("SetLastError")
)

// Held for process lifetime so the named mutex stays owned.
var engineMutexHandle uintptr

func exitIfEngineAlreadyRunning() {
	wide, err := syscall.UTF16PtrFromString(usartMutexName)
	if err != nil {
		return
	}
	// Clear last-error so ERROR_ALREADY_EXISTS is meaningful after CreateMutex.
	procSetLastError.Call(0)
	handle, _, callErr := procCreateMutexW.Call(0, 1, uintptr(unsafe.Pointer(wide)))
	if handle == 0 {
		return
	}
	if callErr == syscall.Errno(errorAlreadyExists) {
		procCloseHandleSI.Call(handle)
		fmt.Fprintln(os.Stderr, "usart-status 已在运行（单实例），退出以避免争用串口。")
		os.Exit(0)
	}
	engineMutexHandle = handle
}
