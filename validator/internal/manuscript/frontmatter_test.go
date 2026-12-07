package manuscript_test

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
)

func Test_Parse_reports_front_matter_invariants(t *testing.T) {
	constraints, err := manuscript.LoadFrontMatterConstraints("testdata/locks.yaml")
	if err != nil {
		t.Fatalf("load constraints: %v", err)
	}
	tests := []struct {
		name      string
		fixture   string
		path      string
		wantRules []string
	}{
		{"valid", "chapter-01-valid.md", "chapter-01-valid.md", nil},
		{"malformed suppresses downstream", "chapter-02-malformed.md.txt", "chapter-02-malformed.md", []string{"frontmatter.malformed"}},
		{"missing required field", "chapter-03-missing.md", "chapter-03-missing.md", []string{"frontmatter.required"}},
		{"enum outside permitted values", "chapter-04-enum.md", "chapter-04-enum.md", []string{"frontmatter.enum"}},
		{"filename pattern", "chapter-01-valid.md", "chapter-one.md", []string{"chapter.filename"}},
		{"filename number disagreement", "chapter-01-valid.md", "chapter-02-valid.md", []string{"chapter.number"}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			data, readErr := os.ReadFile(filepath.Join("testdata", "chapters", test.fixture))
			if readErr != nil {
				t.Fatalf("read fixture: %v", readErr)
			}

			_, problems := manuscript.Parse(test.path, data, manuscript.FrontMatterPolicy{Constraints: constraints, RequirePart: true})

			if len(problems) != len(test.wantRules) {
				t.Fatalf("problems = %#v, want rules %#v", problems, test.wantRules)
			}
			for index, wantRule := range test.wantRules {
				if problems[index].Rule != wantRule {
					t.Fatalf("problem[%d].Rule = %q, want %q", index, problems[index].Rule, wantRule)
				}
			}
		})
	}
}

func Test_Parse_reports_malformed_yaml_location(t *testing.T) {
	data, err := os.ReadFile("testdata/chapters/chapter-02-malformed.md.txt")
	if err != nil {
		t.Fatalf("read fixture: %v", err)
	}

	_, problems := manuscript.Parse("chapter-02-malformed.md", data, manuscript.FrontMatterPolicy{})

	if len(problems) != 1 || problems[0].Line != 2 || problems[0].Column != 1 {
		t.Fatalf("problems = %#v", problems)
	}
}
