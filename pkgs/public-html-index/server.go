package main

import (
	"bytes"
	_ "embed"
	"fmt"
	"html/template"
	"log"
	"net"
	"net/http"
	"os"
	"sort"
	"strings"
	"time"
)

const recentlyViewedLimit = 5

//go:embed index.html.tmpl
var indexSource string

type viewedDocument struct {
	document
	Viewed time.Time
}

type indexPage struct {
	Query   string
	Viewed  []viewedDocument
	Updated []document
	Results []result
}

type server struct {
	library *library
	views   *viewLog
	files   http.Handler
	index   *template.Template
	now     func() time.Time
}

func newServer(root, statePath string, now func() time.Time) (http.Handler, error) {
	// os.DirFS にしない理由: シンボリックリンクをたどって root の外のファイルまで配信してしまうため。
	dir, err := os.OpenRoot(root)
	if err != nil {
		return nil, err
	}
	s := &server{library: &library{files: dir.FS()}, views: openViewLog(statePath), files: http.FileServerFS(dir.FS()), now: now}
	s.index, err = template.New("index").Funcs(template.FuncMap{
		"when": func(t time.Time) string { return formatWhen(t, now()) },
	}).Parse(indexSource)
	if err != nil {
		return nil, err
	}
	return s, nil
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// ブラウザがキャッシュだけで表示すると、書き換えた資料が古いまま見え、閲覧も記録できないため、毎回確かめさせる。
	w.Header().Set("Cache-Control", "no-cache")
	if r.URL.Path == "/" {
		s.serveIndex(w, r)
		return
	}
	if openedByPerson(r) {
		s.recordView(r.URL.EscapedPath())
	}
	s.files.ServeHTTP(w, r)
}

func (s *server) recordView(url string) {
	docs, err := s.library.documentsByRecentUpdate()
	if err != nil {
		log.Printf("閲覧を記録できない: %v", err)
		return
	}
	for _, doc := range docs {
		if doc.URL == url {
			s.views.record(url, s.now())
			return
		}
	}
}

func (s *server) serveIndex(w http.ResponseWriter, r *http.Request) {
	docs, err := s.library.documentsByRecentUpdate()
	if err != nil {
		log.Printf("一覧を作れない: %v", err)
		http.Error(w, "一覧を作れませんでした", http.StatusInternalServerError)
		return
	}
	page := indexPage{Query: strings.TrimSpace(r.URL.Query().Get("q"))}
	if page.Query != "" {
		page.Results = search(docs, page.Query)
	} else {
		page.Updated = docs
		page.Viewed = recentlyViewed(docs, s.views.snapshot())
	}
	var body bytes.Buffer
	if err := s.index.Execute(&body, page); err != nil {
		log.Printf("一覧を描けない: %v", err)
		http.Error(w, "一覧を作れませんでした", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Write(body.Bytes())
}

func recentlyViewed(docs []document, last map[string]time.Time) []viewedDocument {
	var viewed []viewedDocument
	for _, doc := range docs {
		if at, ok := last[doc.URL]; ok {
			viewed = append(viewed, viewedDocument{doc, at})
		}
	}
	sort.SliceStable(viewed, func(i, j int) bool { return viewed[i].Viewed.After(viewed[j].Viewed) })
	return viewed[:min(len(viewed), recentlyViewedLimit)]
}

func formatWhen(t, now time.Time) string {
	t, now = t.Local(), now.Local()
	switch t.Format(time.DateOnly) {
	case now.Format(time.DateOnly):
		return "今日 " + t.Format("15:04")
	case now.AddDate(0, 0, -1).Format(time.DateOnly):
		return "昨日 " + t.Format("15:04")
	}
	if t.Year() == now.Year() {
		return t.Format("1/2 15:04")
	}
	return fmt.Sprintf("%d/%d/%d", t.Year(), t.Month(), t.Day())
}

// 127.0.0.1 で待ち受けるだけで済ませない理由: この PC のブラウザで開いた外部サイトが、
// 自分のドメインを 127.0.0.1 に向け直すと（DNS rebinding）、同一オリジンとして資料を読めるため。
func onlyHost(allowed string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host := r.Host
		if name, _, err := net.SplitHostPort(host); err == nil {
			host = name
		}
		if !strings.EqualFold(host, allowed) {
			http.Error(w, "このホスト名では配信していません", http.StatusMisdirectedRequest)
			return
		}
		next.ServeHTTP(w, r)
	})
}
