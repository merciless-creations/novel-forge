package prose

import (
	"fmt"
	"regexp"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/sentence"
)

type Match struct {
	Rule           rules.Rule
	Start          int
	End            int
	Text           string
	Context        string
	ScopeCertainty sentence.Scope
}

type Result struct {
	Matches         []Match
	ReducedCoverage []string
}

func Analyze(body string, active []rules.Rule, characterNames []string, canonNamesAvailable bool) (Result, error) {
	segments := sentence.SegmentText(body)
	passages := sentence.Partition(body)
	result := Result{Matches: make([]Match, 0)}
	for _, rule := range active {
		matches, err := detect(rule, body, segments, passages, characterNames)
		if err != nil {
			return Result{}, fmt.Errorf("run candidate rule %s: %w", rule.Identifier, err)
		}
		result.Matches = append(result.Matches, matches...)
		if rule.Detector == "sentence-opener" && !canonNamesAvailable {
			result.ReducedCoverage = append(result.ReducedCoverage, rule.Identifier+": canon character names unavailable; pronoun coverage only")
		}
	}
	sort.Slice(result.Matches, func(i, j int) bool {
		if result.Matches[i].Start != result.Matches[j].Start {
			return result.Matches[i].Start < result.Matches[j].Start
		}
		return result.Matches[i].Rule.Identifier < result.Matches[j].Rule.Identifier
	})
	return result, nil
}

func detect(rule rules.Rule, body string, segments []sentence.Segment, passages []sentence.Passage, names []string) ([]Match, error) {
	switch rule.Detector {
	case "sentence-opener":
		return openerMatches(rule, body, segments, passages, names), nil
	case "conjunction-opener":
		return openerMatches(rule, body, segments, passages, []string{"And", "But", "So", "Or", "Yet", "For", "Nor"}), nil
	case "adverb":
		return wordPatternMatches(rule, body, passages, regexp.MustCompile(`(?i)\b[[:alpha:]]+ly\b`), exclusionSet(rule.Exclusions), false), nil
	case "filter-verb", "filler", "worn-phrase":
		pattern, err := termsPattern(rule.Terms)
		if err != nil {
			return nil, err
		}
		return wordPatternMatches(rule, body, passages, pattern, nil, false), nil
	case "passive":
		pattern, err := passivePattern(rule.Terms)
		if err != nil {
			return nil, err
		}
		return wordPatternMatches(rule, body, passages, pattern, nil, false), nil
	case "dialogue-tag":
		return dialogueTagMatches(rule, body, segments, passages)
	default:
		return nil, fmt.Errorf("unknown detector %q", rule.Detector)
	}
}

func openerMatches(rule rules.Rule, body string, segments []sentence.Segment, passages []sentence.Passage, names []string) []Match {
	openers := append([]string{"He", "She", "Him", "Her", "His", "They", "It"}, names...)
	if rule.Detector == "conjunction-opener" {
		openers = names
	}
	result := make([]Match, 0)
	for _, segment := range segments {
		start := firstWordOffset(body, segment.Start, segment.End)
		if start >= segment.End {
			continue
		}
		for _, opener := range openers {
			end := start + len(opener)
			if end > segment.End || !strings.EqualFold(body[start:end], opener) || !wordEnd(body, end) {
				continue
			}
			scope := sentence.ScopeAt(passages, start)
			if scope == sentence.ScopeDialogue {
				break
			}
			result = append(result, newMatch(rule, body, start, end, segment.Text, scope))
			break
		}
	}
	return result
}

func wordPatternMatches(rule rules.Rule, body string, passages []sentence.Passage, pattern *regexp.Regexp, exclusions map[string]bool, dialogue bool) []Match {
	result := make([]Match, 0)
	for _, index := range pattern.FindAllStringIndex(body, -1) {
		scope := sentence.ScopeAt(passages, index[0])
		if (dialogue && scope == sentence.ScopeNarration) || (!dialogue && scope == sentence.ScopeDialogue) {
			continue
		}
		text := body[index[0]:index[1]]
		if exclusions[strings.ToLower(text)] {
			continue
		}
		result = append(result, newMatch(rule, body, index[0], index[1], contextFor(body, index[0]), scope))
	}
	return result
}

func dialogueTagMatches(rule rules.Rule, body string, segments []sentence.Segment, passages []sentence.Passage) ([]Match, error) {
	termPattern, err := termsPattern(rule.Terms)
	if err != nil {
		return nil, err
	}
	tagAdverb := regexp.MustCompile(`(?i)\b(?:said|asked)\s+[[:alpha:]]+ly\b`)
	result := make([]Match, 0)
	for _, segment := range segments {
		if !strings.ContainsAny(segment.Text, "\"“”") {
			continue
		}
		for _, pattern := range []*regexp.Regexp{termPattern, tagAdverb} {
			for _, local := range pattern.FindAllStringIndex(segment.Text, -1) {
				start := segment.Start + local[0]
				end := segment.Start + local[1]
				scope := sentence.ScopeAt(passages, start)
				if scope == sentence.ScopeDialogue {
					continue
				}
				result = append(result, newMatch(rule, body, start, end, segment.Text, scope))
			}
		}
	}
	return result, nil
}

func termsPattern(terms []string) (*regexp.Regexp, error) {
	if len(terms) == 0 {
		return nil, fmt.Errorf("term detector has no terms")
	}
	quoted := make([]string, len(terms))
	for index, term := range terms {
		quoted[index] = regexp.QuoteMeta(term)
	}
	return regexp.Compile(`(?i)\b(?:` + strings.Join(quoted, "|") + `)\b`)
}

func passivePattern(participles []string) (*regexp.Regexp, error) {
	quoted := make([]string, len(participles))
	for index, term := range participles {
		quoted[index] = regexp.QuoteMeta(term)
	}
	return regexp.Compile(`(?i)\b(?:(?:was|were|is|are|been|be)|(?:had|has|have)\s+been)\s+(?:` + strings.Join(quoted, "|") + `)\b`)
}

func exclusionSet(values []string) map[string]bool {
	result := make(map[string]bool, len(values))
	for _, value := range values {
		result[strings.ToLower(value)] = true
	}
	return result
}

func firstWordOffset(text string, start, end int) int {
	for start < end {
		character, size := utf8.DecodeRuneInString(text[start:end])
		if unicode.IsLetter(character) {
			return start
		}
		start += size
	}
	return end
}

func wordEnd(text string, end int) bool {
	if end >= len(text) {
		return true
	}
	character, _ := utf8.DecodeRuneInString(text[end:])
	return !unicode.IsLetter(character) && !unicode.IsNumber(character)
}

func newMatch(rule rules.Rule, body string, start, end int, context string, scope sentence.Scope) Match {
	return Match{Rule: rule, Start: start, End: end, Text: body[start:end], Context: context, ScopeCertainty: scope}
}

func contextFor(body string, offset int) string {
	for _, segment := range sentence.SegmentText(body) {
		if offset >= segment.Start && offset < segment.End {
			return segment.Text
		}
	}
	return body
}
