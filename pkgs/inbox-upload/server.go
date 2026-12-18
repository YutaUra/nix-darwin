package main

import (
	"bytes"
	_ "embed"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

//go:embed upload.html
var uploadPage []byte

type config struct {
	Root         string
	Host         string
	AllowedLogin string
	MaxBytes     int64
	ConvertHEIC  func(src, dst string) error
	Now          func() time.Time
}

type server struct{ config }

func newServer(c config) http.Handler { return &server{c} }

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	host := r.Host
	if name, _, err := net.SplitHostPort(host); err == nil {
		host = name
	}
	if !strings.EqualFold(host, s.Host) {
		http.Error(w, "このホスト名では受け付けていません", http.StatusMisdirectedRequest)
		return
	}
	// tailscale serve が付けるヘッダーで送り主を確かめる。tailnet の中でも本人以外の端末からは受け付けない。
	if r.Header.Get("Tailscale-User-Login") != s.AllowedLogin {
		http.Error(w, "送れるのは本人の端末からだけです", http.StatusForbidden)
		return
	}
	switch {
	case r.Method == http.MethodGet && r.URL.Path == "/":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(uploadPage)
	case r.Method == http.MethodPost && r.URL.Path == "/upload":
		s.upload(w, r)
	default:
		http.NotFound(w, r)
	}
}

func (s *server) upload(w http.ResponseWriter, r *http.Request) {
	// 別のサイトを開いたブラウザから勝手に送らせないため。iOS のショートカットは Origin を付けないので通る。
	if origin := r.Header.Get("Origin"); origin != "" && !strings.EqualFold(origin, "https://"+s.Host) {
		http.Error(w, "別のサイトからは送れません", http.StatusForbidden)
		return
	}
	dir := filepath.Join(s.Root, s.Now().Format("2006-01-02"))
	if err := os.MkdirAll(dir, 0o700); err != nil {
		fail(w, err)
		return
	}
	tmp, err := receive(dir, http.MaxBytesReader(w, r.Body, s.MaxBytes))
	if err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			http.Error(w, "ファイルが大きすぎます", http.StatusRequestEntityTooLarge)
			return
		}
		fail(w, err)
		return
	}
	head, err := readHead(tmp)
	if err != nil {
		os.Remove(tmp)
		fail(w, err)
		return
	}
	stem, ext := fileName(r.URL.Query().Get("name"), head)
	prefix := s.Now().Format("150405") + "-" + stem
	saved, err := claim(dir, prefix, ext, func(p string) error { return os.Link(tmp, p) })
	os.Remove(tmp)
	if err != nil {
		fail(w, err)
		return
	}
	if isHEIC(head) {
		// Claude が読めるのは JPEG / PNG / GIF / WebP だけなので、HEIC はここで JPEG にする。
		jpeg, err := claim(dir, prefix, ".jpg", func(p string) error {
			f, err := os.OpenFile(p, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
			if err == nil {
				f.Close()
			}
			return err
		})
		if err == nil {
			if err = s.ConvertHEIC(saved, jpeg); err != nil {
				os.Remove(jpeg)
			}
		}
		if err != nil {
			log.Printf("%s を JPEG にできませんでした: %v", saved, err)
			http.Error(w, fmt.Sprintf("JPEG への変換に失敗しました（HEIC のまま %s に置きました）", saved), http.StatusInternalServerError)
			return
		}
		os.Remove(saved)
		saved = jpeg
	}
	w.WriteHeader(http.StatusCreated)
	fmt.Fprintln(w, saved)
}

func receive(dir string, body io.Reader) (string, error) {
	f, err := os.CreateTemp(dir, ".receiving-*")
	if err != nil {
		return "", err
	}
	_, err = io.Copy(f, body)
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(f.Name())
		return "", err
	}
	return f.Name(), nil
}

func readHead(path string) ([]byte, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	head := make([]byte, 512)
	n, err := io.ReadFull(f, head)
	if err != nil && !errors.Is(err, io.ErrUnexpectedEOF) && !errors.Is(err, io.EOF) {
		return nil, err
	}
	return head[:n], nil
}

// 存在確認と作成を分けない理由: 同じ秒に同じ名前で届いたとき、後から来た方が上書きしてしまうため。
func claim(dir, prefix, ext string, create func(string) error) (string, error) {
	for i := 0; i < 100; i++ {
		name := prefix + ext
		if i > 0 {
			name = fmt.Sprintf("%s-%d%s", prefix, i, ext)
		}
		p := filepath.Join(dir, name)
		err := create(p)
		if err == nil {
			return p, nil
		}
		if !errors.Is(err, os.ErrExist) {
			return "", err
		}
	}
	return "", fmt.Errorf("%s に空いている名前がありません", filepath.Join(dir, prefix+ext))
}

var unsafeChars = regexp.MustCompile(`[^A-Za-z0-9._-]+`)

func fileName(requested string, head []byte) (stem, ext string) {
	base := unsafeChars.ReplaceAllString(filepath.Base(filepath.ToSlash(requested)), "_")
	base = strings.TrimLeft(base, ".")
	ext = filepath.Ext(base)
	stem = strings.TrimSuffix(base, ext)
	if len(stem) > 80 {
		stem = stem[:80]
	}
	if stem == "" {
		stem = "photo"
	}
	if ext == "" {
		ext = extensionOf(head)
	}
	return stem, ext
}

func extensionOf(head []byte) string {
	if isHEIC(head) {
		return ".heic"
	}
	switch http.DetectContentType(head) {
	case "image/jpeg":
		return ".jpg"
	case "image/png":
		return ".png"
	case "image/gif":
		return ".gif"
	case "image/webp":
		return ".webp"
	}
	return ".bin"
}

func isHEIC(head []byte) bool {
	if len(head) < 12 || !bytes.Equal(head[4:8], []byte("ftyp")) {
		return false
	}
	switch string(head[8:12]) {
	case "heic", "heix", "hevc", "heim", "heis", "mif1", "msf1":
		return true
	}
	return false
}

func fail(w http.ResponseWriter, err error) {
	log.Print(err)
	http.Error(w, "保存に失敗しました", http.StatusInternalServerError)
}
