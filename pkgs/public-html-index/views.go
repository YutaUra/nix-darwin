package main

import (
	"encoding/json"
	"errors"
	"io/fs"
	"log"
	"maps"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

type viewLog struct {
	path string
	mu   sync.Mutex
	last map[string]time.Time
}

func openViewLog(path string) *viewLog {
	v := &viewLog{path: path, last: map[string]time.Time{}}
	data, err := os.ReadFile(path)
	if err == nil {
		err = json.Unmarshal(data, &v.last)
	}
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		log.Printf("閲覧履歴を読めないため空から始める: %v", err)
	}
	if v.last == nil {
		v.last = map[string]time.Time{}
	}
	return v
}

func (v *viewLog) record(url string, at time.Time) {
	v.mu.Lock()
	defer v.mu.Unlock()
	v.last[url] = at
	if err := v.save(); err != nil {
		log.Printf("閲覧履歴を保存できない: %v", err)
	}
}

func (v *viewLog) save() error {
	data, err := json.Marshal(v.last)
	if err != nil {
		return err
	}
	// 直接上書きしない理由: 書き込みの途中で落ちると履歴が全部壊れるため。
	temporary := v.path + ".tmp"
	if err := os.WriteFile(temporary, data, 0o600); err != nil {
		return err
	}
	return os.Rename(temporary, v.path)
}

func (v *viewLog) snapshot() map[string]time.Time {
	v.mu.Lock()
	defer v.mu.Unlock()
	return maps.Clone(v.last)
}

func openedByPerson(r *http.Request) bool {
	return r.Method == http.MethodGet &&
		r.Header.Get("Sec-Fetch-Dest") == "document" &&
		r.Header.Get("Sec-Purpose") == "" &&
		!fromThisMachine(r)
}

// Claude Code がこの PC のブラウザで表示を確かめたものまで「最近見た」に並ぶのを防ぐ。
// User-Agent で見分けない理由: Claude Code は人と同じ Chromium も操作し、UA では区別できないため。
func fromThisMachine(r *http.Request) bool {
	forwarded, _, _ := strings.Cut(r.Header.Get("X-Forwarded-For"), ",")
	client := net.ParseIP(strings.TrimSpace(forwarded))
	if client == nil {
		return true
	}
	addresses, err := net.InterfaceAddrs()
	if err != nil {
		return false
	}
	for _, address := range addresses {
		if network, ok := address.(*net.IPNet); ok && network.IP.Equal(client) {
			return true
		}
	}
	return false
}
