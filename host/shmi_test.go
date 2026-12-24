package main

import "testing"

func TestSHMILineHasNoSpacesAndCRLF(t *testing.T) {
	got := shmiLine("cpu", "12%")
	want := "$\"cpu\"=\"12%\";\r\n"
	if got != want {
		t.Fatalf("got %q want %q", got, want)
	}
	if shmiLine("host", "a\"b") != "$\"host\"=\"ab\";\r\n" {
		t.Fatalf("quote not stripped: %q", shmiLine("host", "a\"b"))
	}
}
