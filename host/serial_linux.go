//go:build linux

package main

import (
	"syscall"
	"time"
	"unsafe"
)

type port struct{ fd int }

func openPort(name string) (*port, error) {
	fd, err := syscall.Open(name, syscall.O_RDWR|syscall.O_NOCTTY|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, err
	}
	var tio syscall.Termios
	_, _, errno := syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), uintptr(syscall.TCGETS), uintptr(unsafe.Pointer(&tio)))
	if errno != 0 {
		syscall.Close(fd)
		return nil, errno
	}
	tio.Iflag = 0
	tio.Oflag = 0
	tio.Lflag = 0
	tio.Cflag = syscall.B115200 | syscall.CS8 | syscall.CREAD | syscall.CLOCAL
	tio.Cc[syscall.VMIN] = 0
	tio.Cc[syscall.VTIME] = 0
	_, _, errno = syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), uintptr(syscall.TCSETS), uintptr(unsafe.Pointer(&tio)))
	if errno != 0 {
		syscall.Close(fd)
		return nil, errno
	}
	return &port{fd: fd}, nil
}

func (p *port) write(b []byte) error {
	for len(b) > 0 {
		n, err := syscall.Write(p.fd, b)
		if err != nil {
			return err
		}
		b = b[n:]
	}
	return nil
}

func (p *port) readSome(buf []byte, wait time.Duration) (int, error) {
	deadline := time.Now().Add(wait)
	for {
		n, err := syscall.Read(p.fd, buf)
		if n > 0 {
			return n, nil
		}
		if err != nil && err != syscall.EAGAIN {
			return 0, err
		}
		if time.Now().After(deadline) {
			return 0, nil
		}
		time.Sleep(8 * time.Millisecond)
	}
}

func (p *port) close() { syscall.Close(p.fd) }
