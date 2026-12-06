package manuscript

import (
	"fmt"
	"unicode"
)

// CountWords counts contiguous Unicode letters or numbers as words. An apostrophe
// or hyphen remains inside a word only when it is surrounded by letters or numbers.
// Markdown punctuation has no special status, so the method is deterministic and
// independent of renderer behavior.
func CountWords(body string) int {
	runes := []rune(body)
	count := 0
	inWord := false
	for index, character := range runes {
		if unicode.IsLetter(character) || unicode.IsNumber(character) {
			if !inWord {
				count++
				inWord = true
			}
			continue
		}
		if inWord && isJoiner(character) && index+1 < len(runes) && (unicode.IsLetter(runes[index+1]) || unicode.IsNumber(runes[index+1])) {
			continue
		}
		inWord = false
	}
	return count
}

func WordCountProblem(chapter Chapter, tolerance int) *Problem {
	if !chapter.HasWordCount {
		return nil
	}
	computed := CountWords(chapter.Body)
	difference := chapter.DeclaredWordCount - computed
	if difference < 0 {
		difference = -difference
	}
	if difference <= tolerance {
		return nil
	}
	return &Problem{
		Rule: "chapter.word-count", Line: 1, Column: 1,
		Matched: fmt.Sprintf("%d", chapter.DeclaredWordCount),
		Message: fmt.Sprintf(
			"declared word count %d differs from computed count %d by more than tolerance %d",
			chapter.DeclaredWordCount, computed, tolerance,
		),
	}
}

func isJoiner(character rune) bool {
	return character == '\'' || character == '’' || character == '-'
}
