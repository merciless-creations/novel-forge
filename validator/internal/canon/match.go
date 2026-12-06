package canon

import (
	"fmt"
	"regexp"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"
)

func Match(body string, terms []Term) []Discrepancy {
	findings := make([]Discrepancy, 0)
	for _, term := range terms {
		forms := append([]string{term.Canonical}, term.Variants...)
		sort.Slice(forms, func(i, j int) bool { return len(forms[i]) > len(forms[j]) })
		quoted := make([]string, len(forms))
		for index, form := range forms {
			quoted[index] = regexp.QuoteMeta(form)
		}
		pattern := regexp.MustCompile(`(?i)(?:` + strings.Join(quoted, "|") + `)`)
		for _, match := range pattern.FindAllStringIndex(body, -1) {
			if !wordBoundaries(body, match[0], match[1]) {
				continue
			}
			observed := body[match[0]:match[1]]
			if observed == term.Canonical || exactVariant(observed, term.Variants) {
				continue
			}
			line, column := lineColumn(body, match[0])
			findings = append(findings, Discrepancy{
				Canonical: term.Canonical, Observed: observed, Source: term.Source,
				Line: line, Column: column, Context: contextWindow(body, match[0], match[1]),
				Message: fmt.Sprintf("declared form %q; observed form %q", term.Canonical, observed),
			})
		}
	}
	sort.Slice(findings, func(i, j int) bool {
		if findings[i].Line == findings[j].Line {
			if findings[i].Column == findings[j].Column {
				return findings[i].Canonical < findings[j].Canonical
			}
			return findings[i].Column < findings[j].Column
		}
		return findings[i].Line < findings[j].Line
	})
	return findings
}

func exactVariant(observed string, variants []string) bool {
	for _, variant := range variants {
		if observed == variant {
			return true
		}
	}
	return false
}

func wordBoundaries(text string, start, end int) bool {
	if start > 0 {
		before, _ := utf8.DecodeLastRuneInString(text[:start])
		if unicode.IsLetter(before) || unicode.IsNumber(before) {
			return false
		}
	}
	if end < len(text) {
		after, _ := utf8.DecodeRuneInString(text[end:])
		if unicode.IsLetter(after) || unicode.IsNumber(after) {
			return false
		}
	}
	return true
}

func lineColumn(text string, offset int) (int, int) {
	prefix := text[:offset]
	line := strings.Count(prefix, "\n") + 1
	lastNewline := strings.LastIndex(prefix, "\n")
	column := utf8.RuneCountInString(prefix[lastNewline+1:]) + 1
	return line, column
}

func contextWindow(text string, start, end int) string {
	const radius = 40
	windowStart := start - radius
	if windowStart < 0 {
		windowStart = 0
	}
	windowEnd := end + radius
	if windowEnd > len(text) {
		windowEnd = len(text)
	}
	for windowStart > 0 && !utf8.RuneStart(text[windowStart]) {
		windowStart--
	}
	for windowEnd < len(text) && !utf8.RuneStart(text[windowEnd]) {
		windowEnd++
	}
	return strings.Join(strings.Fields(text[windowStart:windowEnd]), " ")
}
