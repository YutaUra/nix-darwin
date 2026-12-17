package main

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type site struct {
	t     *testing.T
	root  string
	state string
	now   time.Time
	h     http.Handler
}

func newSite(t *testing.T) *site {
	t.Helper()
	s := &site{t: t, root: t.TempDir(), state: filepath.Join(t.TempDir(), "views.json"), now: time.Date(2026, 12, 17, 12, 0, 0, 0, time.Local)}
	s.start()
	return s
}

func (s *site) start() {
	s.t.Helper()
	h, err := newServer(s.root, s.state, func() time.Time { return s.now })
	if err != nil {
		s.t.Fatal(err)
	}
	s.h = h
}

func (s *site) put(name, body string, updated time.Time) {
	s.t.Helper()
	p := filepath.Join(s.root, name)
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		s.t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
		s.t.Fatal(err)
	}
	if err := os.Chtimes(p, updated, updated); err != nil {
		s.t.Fatal(err)
	}
}

func (s *site) get(path string, header map[string]string) *httptest.ResponseRecorder {
	r := httptest.NewRequest("GET", path, nil)
	for k, v := range header {
		r.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	s.h.ServeHTTP(w, r)
	return w
}

func (s *site) open(path string) *httptest.ResponseRecorder {
	return s.get(path, map[string]string{"Sec-Fetch-Dest": "document", "X-Forwarded-For": "100.64.0.9"})
}

func (s *site) search(q string) string { return s.get("/?q="+url.QueryEscape(q), nil).Body.String() }

func assertOrder(t *testing.T, body string, parts ...string) {
	t.Helper()
	at := 0
	for _, p := range parts {
		i := strings.Index(body[at:], p)
		if i < 0 {
			t.Fatalf("%q が期待した順番に無い:\n%s", p, body)
		}
		at += i + len(p)
	}
}

func assertHas(t *testing.T, body, part string, want bool) {
	t.Helper()
	if strings.Contains(body, part) != want {
		t.Fatalf("%q を含むか: 期待 %v\n%s", part, want, body)
	}
}

func TestトップはHTMLを更新が新しい順にタイトルで並べる(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>古い資料</title>", s.now.Add(-48*time.Hour))
	s.put("b/index.html", "<title>新しい資料</title>", s.now.Add(-time.Hour))
	s.put("b/detail.html", "<title>中間の資料</title>", s.now.Add(-24*time.Hour))
	assertOrder(t, s.get("/", nil).Body.String(), "最近更新", `href="/b/"`, "新しい資料", `href="/b/detail.html"`, "中間の資料", `href="/a/"`, "古い資料")
}

func Testタイトルの無いHTMLはパスを見出しにする(t *testing.T) {
	s := newSite(t)
	s.put("a/memo.html", "<p>x</p>", s.now)
	assertHas(t, s.get("/", nil).Body.String(), ">a/memo.html<", true)
}

func Test転送するだけのHTMLは並べない(t *testing.T) {
	s := newSite(t)
	s.put("a/old.html", `<meta http-equiv="refresh" content="0; url=./">`, s.now)
	assertHas(t, s.get("/", nil).Body.String(), "a/old.html", false)
}

func TestHTMLの無いディレクトリも一覧から開ける(t *testing.T) {
	s := newSite(t)
	s.put("photos/1.png", "x", s.now)
	assertHas(t, s.get("/", nil).Body.String(), `href="/photos/"`, true)
}

func Test後から置いた資料と書き換えた資料がすぐ反映される(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>初版</title>", s.now.Add(-time.Hour))
	s.get("/", nil)
	s.put("a/index.html", "<title>第二版</title>", s.now)
	body := s.get("/", nil).Body.String()
	assertHas(t, body, "第二版", true)
	assertHas(t, body, "初版", false)
}

func Test検索はタイトルと本文とパスを対象にし全部の語を含むものだけ返す(t *testing.T) {
	s := newSite(t)
	s.put("rack-3d/index.html", "<title>ラック比較</title><p>奥行き 45cm</p>", s.now)
	s.put("room/index.html", "<title>部屋</title><p>奥行き 90cm</p>", s.now)
	for q, want := range map[string]bool{"ラック": true, "45cm": true, "rack": true, "奥行き ラック": true, "奥行き　45CM": true, "４５ｃｍ": true, "部屋 45cm": false} {
		assertHas(t, s.search(q), `href="/rack-3d/"`, want)
	}
}

func Test検索はスクリプトとスタイルの中身には当たらない(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>A</title><style>.zebra{}</style><script>let zebra</script>", s.now)
	assertHas(t, s.search("zebra"), `href="/a/"`, false)
}

func Test検索はタイトルに当たったものを本文だけのものより先に出す(t *testing.T) {
	s := newSite(t)
	s.put("body/index.html", "<title>A</title>予算の話", s.now)
	s.put("title/index.html", "<title>予算</title>", s.now.Add(-time.Hour))
	assertOrder(t, s.search("予算"), `href="/title/"`, `href="/body/"`)
}

func Test本文に当たったときは前後の文を強調付きで見せる(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>A</title><p>棚の奥行きは &lt;45cm&gt; とする</p>", s.now)
	assertHas(t, s.search("奥行き"), "棚の<mark>奥行き</mark>は &lt;45cm&gt; とする", true)
}

func Test見つからないときはその旨を出し検索語はエスケープする(t *testing.T) {
	s := newSite(t)
	body := s.search("<b>x")
	assertHas(t, body, "見つかりません", true)
	assertHas(t, body, "<b>x", false)
}

func Testブラウザで開いた資料が最近見たに新しい順で並び再起動後も残る(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>資料A</title>", s.now.Add(-time.Hour))
	s.put("b/b.html", "<title>資料B</title>", s.now.Add(-2*time.Hour))
	assertHas(t, s.get("/", nil).Body.String(), "最近見た", false)
	s.open("/b/b.html")
	s.now = s.now.Add(time.Minute)
	s.open("/a/")
	s.start()
	assertOrder(t, s.get("/", nil).Body.String(), "最近見た", "資料A", "資料B", "最近更新")
}

func Test人が開いたのではないアクセスは最近見たに入れない(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>資料A</title>", s.now)
	for name, header := range map[string]map[string]string{
		"curl":         {"X-Forwarded-For": "100.64.0.9"},
		"iframe":       {"X-Forwarded-For": "100.64.0.9", "Sec-Fetch-Dest": "iframe"},
		"先読み":          {"X-Forwarded-For": "100.64.0.9", "Sec-Fetch-Dest": "document", "Sec-Purpose": "prefetch"},
		"この PC 上のブラウザ": {"X-Forwarded-For": "127.0.0.1", "Sec-Fetch-Dest": "document"},
	} {
		s.get("/a/", header)
		if strings.Contains(s.get("/", nil).Body.String(), "最近見た") {
			t.Fatalf("%s が記録された", name)
		}
	}
}

func Testブラウザのキャッシュが有効だった閲覧も記録する(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>資料A</title>", s.now.Add(-time.Hour))
	w := s.get("/a/", map[string]string{"Sec-Fetch-Dest": "document", "X-Forwarded-For": "100.64.0.9", "If-Modified-Since": s.now.UTC().Format(http.TimeFormat)})
	if w.Code != 304 {
		t.Fatalf("status = %d", w.Code)
	}
	assertHas(t, s.get("/", nil).Body.String(), "最近見た", true)
}

func Test消した資料は最近見たからも消える(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>資料A</title>", s.now)
	s.open("/a/")
	os.RemoveAll(filepath.Join(s.root, "a"))
	assertHas(t, s.get("/", nil).Body.String(), "資料A", false)
}

func Test壊れた閲覧履歴があっても起動する(t *testing.T) {
	s := newSite(t)
	os.WriteFile(s.state, []byte("{"), 0o600)
	s.start()
	if code := s.get("/", nil).Code; code != 200 {
		t.Fatalf("status = %d", code)
	}
}

func Test資料は部分取得でき毎回更新を確かめさせる(t *testing.T) {
	s := newSite(t)
	s.put("a/v.mp4", "0123456789", s.now)
	w := s.get("/a/v.mp4", map[string]string{"Range": "bytes=2-4"})
	if w.Code != 206 || w.Body.String() != "234" || w.Header().Get("Cache-Control") != "no-cache" {
		t.Fatalf("%d %q %v", w.Code, w.Body.String(), w.Header())
	}
}

func Test外を指すシンボリックリンクは配信も一覧もしない(t *testing.T) {
	s := newSite(t)
	secret := filepath.Join(t.TempDir(), "secret.html")
	os.WriteFile(secret, []byte("<title>秘密</title>"), 0o644)
	s.put("a/index.html", "<title>A</title>", s.now)
	if err := os.Symlink(secret, filepath.Join(s.root, "a", "link.html")); err != nil {
		t.Fatal(err)
	}
	if w := s.open("/a/link.html"); w.Code == 200 || strings.Contains(w.Body.String(), "秘密") {
		t.Fatalf("配信された: %d", w.Code)
	}
	assertHas(t, s.get("/", nil).Body.String(), "秘密", false)
}

func Test想定したホスト名以外のリクエストは拒否する(t *testing.T) {
	s := newSite(t)
	s.put("a/index.html", "<title>資料A</title>", s.now)
	h := onlyHost("pc.example.ts.net", s.h)
	for host, want := range map[string]int{
		"pc.example.ts.net":      200,
		"pc.example.ts.net:8444": 200,
		"PC.example.ts.net":      200,
		"evil.example":           421,
		"evil.example:9340":      421,
		"127.0.0.1:9340":         421,
		"":                       421,
	} {
		for _, path := range []string{"/", "/a/"} {
			r := httptest.NewRequest("GET", path, nil)
			r.Host = host
			w := httptest.NewRecorder()
			h.ServeHTTP(w, r)
			if w.Code != want || (want != 200 && strings.Contains(w.Body.String(), "資料A")) {
				t.Errorf("Host %q の %s: %d（期待 %d）", host, path, w.Code, want)
			}
		}
	}
}
