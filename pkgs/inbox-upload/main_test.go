package main

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const (
	testHost  = "upload.example.ts.net"
	testLogin = "me@example.com"
)

var (
	jpegBytes = []byte("\xff\xd8\xff\xe0\x00\x10JFIF\x00 fake jpeg")
	pngBytes  = []byte("\x89PNG\r\n\x1a\n fake png")
	heicBytes = []byte("\x00\x00\x00\x18ftypheic\x00\x00\x00\x00 fake heic")
)

type inbox struct {
	t       *testing.T
	root    string
	h       http.Handler
	convert func(src, dst string) error
}

func newInbox(t *testing.T) *inbox {
	t.Helper()
	b := &inbox{t: t, root: t.TempDir()}
	b.convert = func(src, dst string) error { return os.WriteFile(dst, []byte("converted"), 0o600) }
	b.h = newServer(config{
		Root:         b.root,
		Host:         testHost,
		AllowedLogin: testLogin,
		MaxBytes:     1024,
		ConvertHEIC:  func(src, dst string) error { return b.convert(src, dst) },
		Now:          func() time.Time { return time.Date(2026, 12, 18, 9, 30, 15, 0, time.Local) },
	})
	return b
}

func (b *inbox) upload(name string, body []byte, header map[string]string) *httptest.ResponseRecorder {
	b.t.Helper()
	target := "/upload"
	if name != "" {
		target += "?name=" + name
	}
	r := httptest.NewRequest("POST", target, strings.NewReader(string(body)))
	r.Host = testHost
	r.Header.Set("Tailscale-User-Login", testLogin)
	for k, v := range header {
		if v == "" {
			r.Header.Del(k)
		} else {
			r.Header.Set(k, v)
		}
	}
	w := httptest.NewRecorder()
	b.h.ServeHTTP(w, r)
	return w
}

func (b *inbox) files() []string {
	b.t.Helper()
	var found []string
	filepath.WalkDir(b.root, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			found = append(found, p)
		}
		return nil
	})
	return found
}

func savedPath(t *testing.T, w *httptest.ResponseRecorder) string {
	t.Helper()
	if w.Code != http.StatusCreated {
		t.Fatalf("status = %d, body = %q", w.Code, w.Body.String())
	}
	return strings.TrimSpace(w.Body.String())
}

func TestSavesUploadFromAllowedLoginAndReturnsPath(t *testing.T) {
	b := newInbox(t)

	w := b.upload("IMG_0001.JPG", jpegBytes, nil)

	p := savedPath(t, w)
	if want := filepath.Join(b.root, "2026-12-18", "093015-IMG_0001.JPG"); p != want {
		t.Fatalf("path = %q, want %q", p, want)
	}
	got, err := os.ReadFile(p)
	if err != nil || string(got) != string(jpegBytes) {
		t.Fatalf("saved = %q, %v", got, err)
	}
}

func TestRejectsOtherLogin(t *testing.T) {
	b := newInbox(t)

	w := b.upload("a.jpg", jpegBytes, map[string]string{"Tailscale-User-Login": "someone@example.com"})

	if w.Code != http.StatusForbidden {
		t.Fatalf("status = %d", w.Code)
	}
	if f := b.files(); len(f) != 0 {
		t.Fatalf("saved %v", f)
	}
}

func TestRejectsRequestWithoutTailscaleIdentity(t *testing.T) {
	b := newInbox(t)

	w := b.upload("a.jpg", jpegBytes, map[string]string{"Tailscale-User-Login": ""})

	if w.Code != http.StatusForbidden {
		t.Fatalf("status = %d", w.Code)
	}
}

func TestRejectsCrossSiteBrowserPost(t *testing.T) {
	b := newInbox(t)

	w := b.upload("a.jpg", jpegBytes, map[string]string{"Origin": "https://evil.example.com"})

	if w.Code != http.StatusForbidden {
		t.Fatalf("status = %d", w.Code)
	}
	if f := b.files(); len(f) != 0 {
		t.Fatalf("saved %v", f)
	}
}

func TestAcceptsPostFromOwnPage(t *testing.T) {
	b := newInbox(t)

	w := b.upload("a.jpg", jpegBytes, map[string]string{"Origin": "https://" + testHost})

	savedPath(t, w)
}

func TestRejectsOtherHostName(t *testing.T) {
	b := newInbox(t)

	r := httptest.NewRequest("GET", "/", nil)
	r.Host = "127.0.0.1:9341"
	r.Header.Set("Tailscale-User-Login", testLogin)
	w := httptest.NewRecorder()
	b.h.ServeHTTP(w, r)

	if w.Code != http.StatusMisdirectedRequest {
		t.Fatalf("status = %d", w.Code)
	}
}

func TestConvertsHEICToJPEGAndRemovesOriginal(t *testing.T) {
	b := newInbox(t)

	w := b.upload("IMG_0002.HEIC", heicBytes, nil)

	p := savedPath(t, w)
	if want := filepath.Join(b.root, "2026-12-18", "093015-IMG_0002.jpg"); p != want {
		t.Fatalf("path = %q, want %q", p, want)
	}
	if f := b.files(); len(f) != 1 || f[0] != p {
		t.Fatalf("files = %v", f)
	}
}

func TestKeepsHEICWhenConversionFails(t *testing.T) {
	b := newInbox(t)
	b.convert = func(src, dst string) error { return errors.New("broken") }

	w := b.upload("IMG_0003.HEIC", heicBytes, nil)

	if w.Code != http.StatusInternalServerError {
		t.Fatalf("status = %d", w.Code)
	}
	want := filepath.Join(b.root, "2026-12-18", "093015-IMG_0003.HEIC")
	if f := b.files(); len(f) != 1 || f[0] != want {
		t.Fatalf("files = %v, want %v", f, want)
	}
}

func TestDoesNotWriteOutsideRootEvenIfNameHasPath(t *testing.T) {
	b := newInbox(t)

	w := b.upload("..%2F..%2Fevil.jpg", jpegBytes, nil)

	p := savedPath(t, w)
	if filepath.Dir(p) != filepath.Join(b.root, "2026-12-18") {
		t.Fatalf("path = %q", p)
	}
}

func TestDoesNotOverwriteSameNameInSameSecond(t *testing.T) {
	b := newInbox(t)

	first := savedPath(t, b.upload("a.jpg", jpegBytes, nil))
	second := savedPath(t, b.upload("a.jpg", []byte("\xff\xd8\xff second"), nil))

	if first == second {
		t.Fatalf("both saved to %q", first)
	}
	if got, _ := os.ReadFile(first); string(got) != string(jpegBytes) {
		t.Fatalf("first overwritten: %q", got)
	}
}

func TestNamesFileFromContentWhenNameIsMissing(t *testing.T) {
	b := newInbox(t)

	p := savedPath(t, b.upload("", pngBytes, nil))

	if want := filepath.Join(b.root, "2026-12-18", "093015-photo.png"); p != want {
		t.Fatalf("path = %q, want %q", p, want)
	}
}

func TestRejectsTooLargeUploadWithoutLeavingFile(t *testing.T) {
	b := newInbox(t)

	w := b.upload("big.jpg", append(jpegBytes, make([]byte, 2048)...), nil)

	if w.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("status = %d", w.Code)
	}
	if f := b.files(); len(f) != 0 {
		t.Fatalf("saved %v", f)
	}
}

func TestServesUploadPage(t *testing.T) {
	b := newInbox(t)

	r := httptest.NewRequest("GET", "/", nil)
	r.Host = testHost
	r.Header.Set("Tailscale-User-Login", testLogin)
	w := httptest.NewRecorder()
	b.h.ServeHTTP(w, r)

	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `type="file"`) {
		t.Fatalf("status = %d, body = %q", w.Code, w.Body.String())
	}
}
