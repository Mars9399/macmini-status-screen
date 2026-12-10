//go:build windows

package main

import (
	"syscall"
	"time"
	"unsafe"
)

var (
	kernel32Serial         = syscall.NewLazyDLL("kernel32.dll")
	procCreateFileW        = kernel32Serial.NewProc("CreateFileW")
	procCloseHandle        = kernel32Serial.NewProc("CloseHandle")
	procReadFile           = kernel32Serial.NewProc("ReadFile")
	procWriteFile          = kernel32Serial.NewProc("WriteFile")
	procGetCommState       = kernel32Serial.NewProc("GetCommState")
	procSetCommState       = kernel32Serial.NewProc("SetCommState")
	procSetCommTimeouts    = kernel32Serial.NewProc("SetCommTimeouts")
	procEscapeCommFunction = kernel32Serial.NewProc("EscapeCommFunction")
)

type port struct{ handle syscall.Handle }

type dcb struct {
	length    uint32
	baud      uint32
	flags     uint32
	reserved  uint16
	xonLim    uint16
	xoffLim   uint16
	byteSize  byte
	parity    byte
	stopBits  byte
	xonChar   byte
	xoffChar  byte
	errorChar byte
	eofChar   byte
	evtChar   byte
	reserved1 uint16
}

type commTimeouts struct {
	readInterval         uint32
	readTotalMultiplier  uint32
	readTotalConstant    uint32
	writeTotalMultiplier uint32
	writeTotalConstant   uint32
}

func openPort(name string) (*port, error) {
	path := name
	if len(path) > 4 {
		path = `\\.\` + name
	}
	wide, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		return nil, err
	}
	r, _, callErr := procCreateFileW.Call(
		uintptr(unsafe.Pointer(wide)),
		uintptr(syscall.GENERIC_READ|syscall.GENERIC_WRITE),
		0,
		0,
		uintptr(syscall.OPEN_EXISTING),
		0,
		0,
	)
	handle := syscall.Handle(r)
	if handle == syscall.InvalidHandle || r == 0 {
		return nil, callErr
	}
	var state dcb
	state.length = uint32(unsafe.Sizeof(state))
	ok, _, callErr := procGetCommState.Call(uintptr(handle), uintptr(unsafe.Pointer(&state)))
	if ok == 0 {
		procCloseHandle.Call(uintptr(handle))
		return nil, callErr
	}
	state.baud = 115200
	state.byteSize = 8
	state.parity = 0
	state.stopBits = 0
	state.flags = 1 // fBinary
	ok, _, callErr = procSetCommState.Call(uintptr(handle), uintptr(unsafe.Pointer(&state)))
	if ok == 0 {
		procCloseHandle.Call(uintptr(handle))
		return nil, callErr
	}
	// Let ReadFile block up to readTotalConstant instead of a tight 8ms poll loop.
	timeouts := commTimeouts{
		readInterval:        0xFFFFFFFF, // MAXDWORD: return as soon as any byte arrives
		readTotalMultiplier: 0,
		readTotalConstant:   40,
		writeTotalConstant:  200,
	}
	procSetCommTimeouts.Call(uintptr(handle), uintptr(unsafe.Pointer(&timeouts)))
	procEscapeCommFunction.Call(uintptr(handle), 6) // CLRDTR
	procEscapeCommFunction.Call(uintptr(handle), 4) // CLRRTS
	return &port{handle: handle}, nil
}

func (p *port) write(b []byte) error {
	var written uint32
	ok, _, err := procWriteFile.Call(
		uintptr(p.handle),
		uintptr(unsafe.Pointer(&b[0])),
		uintptr(len(b)),
		uintptr(unsafe.Pointer(&written)),
		0,
	)
	if ok == 0 {
		return err
	}
	return nil
}

func (p *port) readSome(buf []byte, wait time.Duration) (int, error) {
	deadline := time.Now().Add(wait)
	for {
		var n uint32
		ok, _, err := procReadFile.Call(
			uintptr(p.handle),
			uintptr(unsafe.Pointer(&buf[0])),
			uintptr(len(buf)),
			uintptr(unsafe.Pointer(&n)),
			0,
		)
		if ok != 0 && n > 0 {
			return int(n), nil
		}
		if ok == 0 && err != syscall.Errno(0) {
			return 0, err
		}
		remaining := time.Until(deadline)
		if remaining <= 0 {
			return 0, nil
		}
		// ReadFile already waited ~40ms; coarse sleep avoids busy-wait CPU.
		sleep := 25 * time.Millisecond
		if remaining < sleep {
			sleep = remaining
		}
		time.Sleep(sleep)
	}
}

func (p *port) close() { procCloseHandle.Call(uintptr(p.handle)) }
