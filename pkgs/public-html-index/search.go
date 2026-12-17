package main

import (
	"slices"
	"sort"
	"strings"
	"unicode"
)

const (
	snippetBefore = 30
	snippetLength = 110
)

type segment struct {
	Text string
	Hit  bool
}

type result struct {
	document
	TitleParts []segment
	Snippet    []segment
}

func search(docs []document, query string) []result {
	var terms [][]rune
	for _, term := range strings.Fields(string(foldWidthAndCase(query))) {
		terms = append(terms, []rune(term))
	}
	var inTitle, elsewhere []result
	for _, doc := range docs {
		title, text := foldWidthAndCase(doc.Title), foldWidthAndCase(doc.text)
		if !containsAll(terms, title, text, foldWidthAndCase(doc.Path)) {
			continue
		}
		found := result{document: doc, TitleParts: highlight(doc.Title, terms), Snippet: snippet(doc.text, text, terms)}
		if containsAll(terms, title) {
			inTitle = append(inTitle, found)
		} else {
			elsewhere = append(elsewhere, found)
		}
	}
	return append(inTitle, elsewhere...)
}

// NFKC 正規化にしない理由: 文字数が変わり、当たった位置を元の文章の強調に使えなくなるため。
func foldWidthAndCase(s string) []rune {
	runes := []rune(s)
	for i, r := range runes {
		if r >= '！' && r <= '～' {
			r -= '！' - '!'
		}
		runes[i] = unicode.ToLower(r)
	}
	return runes
}

func containsAll(terms [][]rune, fields ...[]rune) bool {
	for _, term := range terms {
		if !slices.ContainsFunc(fields, func(field []rune) bool { return indexRunes(field, term) >= 0 }) {
			return false
		}
	}
	return true
}

func indexRunes(s, term []rune) int {
	for i := 0; i+len(term) <= len(s); i++ {
		if slices.Equal(s[i:i+len(term)], term) {
			return i
		}
	}
	return -1
}

func snippet(original string, folded []rune, terms [][]rune) []segment {
	for _, term := range terms {
		at := indexRunes(folded, term)
		if at < 0 {
			continue
		}
		runes := []rune(original)
		start := max(0, at-snippetBefore)
		end := min(len(runes), start+snippetLength)
		cut := string(runes[start:end])
		if start > 0 {
			cut = "…" + cut
		}
		if end < len(runes) {
			cut += "…"
		}
		return highlight(cut, terms)
	}
	return nil
}

func highlight(original string, terms [][]rune) []segment {
	terms = slices.Clone(terms)
	sort.SliceStable(terms, func(i, j int) bool { return len(terms[i]) > len(terms[j]) })
	runes, folded := []rune(original), foldWidthAndCase(original)
	var parts []segment
	plainFrom := 0
	flush := func(to int) {
		if to > plainFrom {
			parts = append(parts, segment{Text: string(runes[plainFrom:to])})
		}
	}
	for i := 0; i < len(runes); {
		length := 0
		for _, term := range terms {
			if i+len(term) <= len(folded) && slices.Equal(folded[i:i+len(term)], term) {
				length = len(term)
				break
			}
		}
		if length == 0 {
			i++
			continue
		}
		flush(i)
		parts = append(parts, segment{Text: string(runes[i : i+length]), Hit: true})
		i += length
		plainFrom = i
	}
	flush(len(runes))
	return parts
}
