package main

import (
	"html"
	"io/fs"
	"log"
	"net/url"
	"path"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

type document struct {
	URL     string
	Path    string
	Title   string
	Updated time.Time
	text    string
}

type parsedHTML struct {
	size     int64
	modTime  time.Time
	title    string
	text     string
	redirect bool
}

type library struct {
	files fs.FS
	mu    sync.Mutex
	cache map[string]parsedHTML
}

// fsnotify で監視しない理由: 数十件なら毎回たどっても一瞬で、監視漏れで一覧が古いままになる心配が無い。
func (l *library) documentsByRecentUpdate() ([]document, error) {
	l.mu.Lock()
	defer l.mu.Unlock()

	var docs []document
	seen := map[string]parsedHTML{}
	topLevel := map[string]time.Time{}
	topLevelIsDir := map[string]bool{}
	hasHTML := map[string]bool{}

	err := fs.WalkDir(l.files, ".", func(name string, entry fs.DirEntry, err error) error {
		if err != nil {
			if name == "." {
				return err
			}
			log.Printf("読めないため一覧に出さない: %v", err)
			if entry != nil && entry.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if name != "." && strings.HasPrefix(entry.Name(), ".") {
			if entry.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if !entry.Type().IsRegular() {
			return nil
		}
		info, err := entry.Info()
		if err != nil {
			return nil
		}
		top, _, nested := strings.Cut(name, "/")
		topLevelIsDir[top] = nested
		if info.ModTime().After(topLevel[top]) {
			topLevel[top] = info.ModTime()
		}
		if !isHTML(name) {
			return nil
		}
		parsed, err := l.parse(name, info)
		if err != nil {
			log.Printf("読めないため一覧に出さない: %v", err)
			return nil
		}
		hasHTML[top] = true
		seen[name] = parsed
		if parsed.redirect {
			return nil
		}
		title := parsed.title
		if title == "" {
			title = name
		}
		docs = append(docs, document{URL: pageURL(name), Path: name, Title: title, Updated: info.ModTime(), text: parsed.text})
		return nil
	})
	if err != nil {
		return nil, err
	}
	l.cache = seen

	for name, updated := range topLevel {
		if hasHTML[name] {
			continue
		}
		shown := name
		if topLevelIsDir[name] {
			shown += "/"
		}
		docs = append(docs, document{URL: escapedURL(shown), Path: shown, Title: shown, Updated: updated})
	}
	sort.Slice(docs, func(i, j int) bool {
		if !docs[i].Updated.Equal(docs[j].Updated) {
			return docs[i].Updated.After(docs[j].Updated)
		}
		return docs[i].Path < docs[j].Path
	})
	return docs, nil
}

func (l *library) parse(name string, info fs.FileInfo) (parsedHTML, error) {
	if cached, ok := l.cache[name]; ok && cached.size == info.Size() && cached.modTime.Equal(info.ModTime()) {
		return cached, nil
	}
	source, err := fs.ReadFile(l.files, name)
	if err != nil {
		return parsedHTML{}, err
	}
	parsed := parseHTML(string(source))
	parsed.size, parsed.modTime = info.Size(), info.ModTime()
	return parsed, nil
}

func isHTML(name string) bool {
	ext := strings.ToLower(path.Ext(name))
	return ext == ".html" || ext == ".htm"
}

func pageURL(name string) string {
	if path.Base(name) == "index.html" {
		name = strings.TrimSuffix(name, "index.html")
	}
	return escapedURL(name)
}

func escapedURL(name string) string { return (&url.URL{Path: "/" + name}).String() }

var (
	titleElement    = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	metaRefresh     = regexp.MustCompile(`(?i)<meta[^>]+http-equiv=["']?refresh`)
	invisibleMarkup = regexp.MustCompile(`(?is)<!--.*?-->|<script\b.*?</script>|<style\b.*?</style>|<title\b.*?</title>`)
	inlineTag       = regexp.MustCompile(`(?i)</?(?:a|b|code|em|i|kbd|mark|ruby|s|small|span|strong|sub|sup|u|wbr)(?:\s[^>]*)?>`)
	anyTag          = regexp.MustCompile(`<[^>]*>`)
)

// golang.org/x/net/html を使わない理由: 検索用に文字を拾うだけなら正規表現で足り、依存を持たずに済む。
func parseHTML(source string) parsedHTML {
	var parsed parsedHTML
	visible := invisibleMarkup.ReplaceAllString(source, " ")
	parsed.redirect = metaRefresh.MatchString(visible)
	if m := titleElement.FindStringSubmatch(source); m != nil {
		parsed.title = plainText(m[1])
	}
	// 行内のタグを空白にしない理由: 「<b>奥</b>行き」のように語の途中で装飾された文字が検索に当たらなくなるため。
	parsed.text = plainText(anyTag.ReplaceAllString(inlineTag.ReplaceAllString(visible, ""), " "))
	return parsed
}

func plainText(s string) string { return strings.Join(strings.Fields(html.UnescapeString(s)), " ") }
