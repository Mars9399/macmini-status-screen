package main

import "unicode/utf8"

// Labels the panel must receive as GBK. Values (numbers, names, addresses) stay ASCII.
// Unmapped CJK runes are dropped by toPanel — missing entries show as blank captions.
var gbkLabel = map[string]string{
	"主机":   "\xd6\xf7\xbb\xfa",
	"已接":   "\xd2\xd1\xbd\xd3",
	"未接":   "\xce\xb4\xbd\xd3",
	"内存":   "\xc4\xda\xb4\xe6",
	"磁盘":   "\xb4\xc5\xc5\xcc",
	"硬盘":   "\xd3\xb2\xc5\xcc",
	"交换":   "\xbd\xbb\xbb\xbb",
	"外设":   "\xcd\xe2\xc9\xe8",
	"网络":   "\xcd\xf8\xc2\xe7",
	"负载":   "\xb8\xba\xd4\xd8",
	"地址":   "\xb5\xd8\xd6\xb7",
	"运行":   "\xd4\xcb\xd0\xd0",
	"压力":   "\xd1\xb9\xc1\xa6",
	"读写":   "\xb6\xc1\xd0\xb4",
	"进程":   "\xbd\xf8\xb3\xcc",
	"核数":   "\xba\xcb\xca\xfd",
	"键盘":   "\xbc\xfc\xc5\xcc",
	"鼠标":   "\xca\xf3\xb1\xea",
	"在线":   "\xd4\xda\xcf\xdf",
	"无":    "\xce\xde",
	"正常":   "\xd5\xfd\xb3\xa3",
	"警告":   "\xbe\xaf\xb8\xe6",
	"临界":   "\xc1\xd9\xbd\xe7",
	"电池":   "\xb5\xe7\xb3\xd8",
	"型号":   "\xd0\xcd\xba\xc5",
	"充电":   "\xb3\xe4\xb5\xe7",
	"HDMI": "HDMI",
	"CPU":  "CPU",
	"GPU":  "GPU",
}

func toPanel(s string) string {
	if encoded, ok := gbkLabel[s]; ok {
		return encoded
	}
	var out []byte
	for len(s) > 0 {
		r, size := utf8.DecodeRuneInString(s)
		part := s[:size]
		if encoded, ok := gbkLabel[part]; ok {
			out = append(out, encoded...)
		} else if r < 128 {
			out = append(out, byte(r))
		}
		s = s[size:]
	}
	return string(out)
}
