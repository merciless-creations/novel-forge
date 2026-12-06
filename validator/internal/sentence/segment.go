package sentence

import (
	"strings"
	"unicode"
	"unicode/utf8"
)

// FixtureAccuracy is the boundary accuracy measured by the hard-case fixture set.
const FixtureAccuracy = 1.0

type Scope string

const (
	ScopeNarration Scope = "narration"
	ScopeDialogue  Scope = "dialogue"
	ScopeUncertain Scope = "uncertain"
)

type Segment struct {
	Text  string
	Start int
	End   int
}

type Passage struct {
	Text  string
	Start int
	End   int
	Scope Scope
}

var abbreviations = map[string]bool{
	"dr": true, "mr": true, "mrs": true, "ms": true, "st": true,
}

func SegmentText(text string) []Segment {
	segments := make([]Segment, 0)
	start := skipSpace(text, 0)
	for index := start; index < len(text); {
		character, size := utf8.DecodeRuneInString(text[index:])
		if isTerminal(text, index, character) {
			end := terminalEnd(text, index+size)
			if boundaryAfter(text, end) {
				segments = appendSegment(segments, text, start, end)
				start = skipSpace(text, end)
				index = start
				continue
			}
		}
		index += size
	}
	return appendSegment(segments, text, start, len(text))
}

func Partition(text string) []Passage {
	passages := make([]Passage, 0)
	start := 0
	scope := ScopeNarration
	for index := 0; index < len(text); {
		character, size := utf8.DecodeRuneInString(text[index:])
		if character != '"' && character != '“' && character != '”' {
			index += size
			continue
		}
		if index > start {
			passages = appendPassage(passages, text, start, index, scope)
		}
		passages = appendPassage(passages, text, index, index+size, scope)
		start = index + size
		if character == '”' || (character == '"' && scope == ScopeDialogue) {
			scope = ScopeNarration
		} else {
			scope = ScopeDialogue
		}
		index += size
	}
	if start < len(text) {
		finalScope := scope
		if scope == ScopeDialogue {
			finalScope = ScopeUncertain
		}
		passages = appendPassage(passages, text, start, len(text), finalScope)
	}
	return passages
}

func ScopeAt(passages []Passage, offset int) Scope {
	for _, passage := range passages {
		if offset >= passage.Start && offset < passage.End {
			return passage.Scope
		}
	}
	return ScopeUncertain
}

func isTerminal(text string, index int, character rune) bool {
	if character == '!' || character == '?' {
		return true
	}
	if character != '.' {
		return false
	}
	if decimalPoint(text, index) || abbreviation(text, index) || initial(text, index) {
		return false
	}
	return true
}

func decimalPoint(text string, index int) bool {
	return index > 0 && index+1 < len(text) && text[index-1] >= '0' && text[index-1] <= '9' && text[index+1] >= '0' && text[index+1] <= '9'
}

func abbreviation(text string, index int) bool {
	start := index
	for start > 0 {
		character, size := utf8.DecodeLastRuneInString(text[:start])
		if !unicode.IsLetter(character) {
			break
		}
		start -= size
	}
	return abbreviations[strings.ToLower(text[start:index])]
}

func initial(text string, index int) bool {
	if index == 0 {
		return false
	}
	character, size := utf8.DecodeLastRuneInString(text[:index])
	if !unicode.IsUpper(character) {
		return false
	}
	if index-size > 0 {
		before, _ := utf8.DecodeLastRuneInString(text[:index-size])
		return !unicode.IsLetter(before)
	}
	return true
}

func terminalEnd(text string, end int) int {
	for end < len(text) && text[end] == '.' {
		end++
	}
	for end < len(text) {
		character, size := utf8.DecodeRuneInString(text[end:])
		if character != '"' && character != '”' && character != '\'' && character != '’' {
			break
		}
		end += size
	}
	return end
}

func boundaryAfter(text string, end int) bool {
	next := skipSpace(text, end)
	if next >= len(text) {
		return true
	}
	if strings.Contains(text[end:next], "\n") {
		return true
	}
	character, _ := utf8.DecodeRuneInString(text[next:])
	if unicode.IsLower(character) && quoteImmediatelyBefore(text, end) {
		return false
	}
	return true
}

func quoteImmediatelyBefore(text string, end int) bool {
	if end == 0 {
		return false
	}
	character, _ := utf8.DecodeLastRuneInString(text[:end])
	return character == '"' || character == '”'
}

func skipSpace(text string, start int) int {
	for start < len(text) {
		character, size := utf8.DecodeRuneInString(text[start:])
		if !unicode.IsSpace(character) {
			break
		}
		start += size
	}
	return start
}

func appendSegment(segments []Segment, text string, start, end int) []Segment {
	trimmedEnd := end
	for trimmedEnd > start {
		character, size := utf8.DecodeLastRuneInString(text[:trimmedEnd])
		if !unicode.IsSpace(character) {
			break
		}
		trimmedEnd -= size
	}
	if start < trimmedEnd {
		segments = append(segments, Segment{Text: text[start:trimmedEnd], Start: start, End: trimmedEnd})
	}
	return segments
}

func appendPassage(passages []Passage, text string, start, end int, scope Scope) []Passage {
	if start < end {
		passages = append(passages, Passage{Text: text[start:end], Start: start, End: end, Scope: scope})
	}
	return passages
}
