package main

import "testing"

func TestToPanelRingTitles(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"CPU", "CPU"},
		{"GPU", "GPU"},
		{"内存", "\xc4\xda\xb4\xe6"},
		{"硬盘", "\xd3\xb2\xc5\xcc"},
		{"网络", "\xcd\xf8\xc2\xe7"},
		{"交换", "\xbd\xbb\xbb\xbb"},
		{"电池", "\xb5\xe7\xb3\xd8"},
		{"型号", "\xd0\xcd\xba\xc5"},
		{"充电", "\xb3\xe4\xb5\xe7"},
		{"无", "\xce\xde"},
		{"正常", "\xd5\xfd\xb3\xa3"},
		{"警告", "\xbe\xaf\xb8\xe6"},
		{"临界", "\xc1\xd9\xbd\xe7"},
	}
	for _, tc := range cases {
		got := toPanel(tc.in)
		if got != tc.want {
			t.Fatalf("toPanel(%q)=%q want %q", tc.in, got, tc.want)
		}
		if got == "" {
			t.Fatalf("toPanel(%q) must not be empty (blank ring caption)", tc.in)
		}
	}
}
