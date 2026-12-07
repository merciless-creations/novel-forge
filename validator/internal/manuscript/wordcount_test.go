package manuscript_test

import (
	"os"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
)

func Test_CountWords_uses_stable_unicode_tokenization(t *testing.T) {
	tests := []struct {
		name string
		body string
		want int
	}{
		{"plain words", "Ash fell softly.", 3},
		{"internal apostrophe and hyphen", "Mara's smoke-dark coat", 3},
		{"markdown punctuation", "# Ash **fell** [here](path).", 4},
		{"unicode letters", "Élan brûlé 東京", 3},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := manuscript.CountWords(test.body); got != test.want {
				t.Fatalf("CountWords(%q) = %d, want %d", test.body, got, test.want)
			}
		})
	}
}

func Test_Parse_extracts_body_without_front_matter(t *testing.T) {
	data, err := os.ReadFile("testdata/chapters/chapter-01-valid.md")
	if err != nil {
		t.Fatalf("read fixture: %v", err)
	}

	chapter, problems := manuscript.Parse("chapter-01-valid.md", data, manuscript.FrontMatterPolicy{})

	if len(problems) != 0 {
		t.Fatalf("problems = %#v", problems)
	}
	if chapter.Body != "Ash fell.\n" || manuscript.CountWords(chapter.Body) != 2 {
		t.Fatalf("body = %q, count = %d", chapter.Body, manuscript.CountWords(chapter.Body))
	}
}

func Test_WordCountProblem_handles_tolerance_and_absent_declaration(t *testing.T) {
	tests := []struct {
		name      string
		chapter   manuscript.Chapter
		tolerance int
		want      bool
	}{
		{"within tolerance", manuscript.Chapter{Body: "one two three", DeclaredWordCount: 4, HasWordCount: true}, 1, false},
		{"outside tolerance", manuscript.Chapter{Body: "one two three", DeclaredWordCount: 5, HasWordCount: true}, 1, true},
		{"absent declaration", manuscript.Chapter{Body: "one two three"}, 0, false},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			problem := manuscript.WordCountProblem(test.chapter, test.tolerance)
			if (problem != nil) != test.want {
				t.Fatalf("problem = %#v, want finding %v", problem, test.want)
			}
		})
	}
}

func Test_WordCountProblem_reports_declared_computed_and_tolerance(t *testing.T) {
	chapter := manuscript.Chapter{Body: "one two three", DeclaredWordCount: 7, HasWordCount: true}

	problem := manuscript.WordCountProblem(chapter, 1)

	if problem == nil || problem.Message != "declared word count 7 differs from computed count 3 by more than tolerance 1" {
		t.Fatalf("problem = %#v", problem)
	}
}
