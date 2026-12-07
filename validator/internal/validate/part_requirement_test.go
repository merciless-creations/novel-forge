package validate_test

import (
	"fmt"
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
)

func Test_Run_requires_part_only_for_nested_book_paths(t *testing.T) {
	tests := []struct {
		name         string
		bookPath     string
		wantRequired bool
	}{
		{name: "single segment book", bookPath: "book"},
		{name: "part and book segments", bookPath: "part-one/book", wantRequired: true},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			root := t.TempDir()
			writePartFixture(t, root, test.bookPath, "")
			registry, err := rules.Builtin()
			if err != nil {
				t.Fatalf("rule table: %v", err)
			}

			findings, err := validate.Run(root, validate.Config{}, registry)
			if err != nil {
				t.Fatalf("Run(): %v", err)
			}

			gotRequired := hasFinding(findings, "frontmatter.required", "part")
			if gotRequired != test.wantRequired {
				t.Fatalf("part required finding = %v, want %v; findings = %#v", gotRequired, test.wantRequired, findings)
			}
		})
	}
}

func Test_Run_applies_part_enum_when_optional_part_is_present(t *testing.T) {
	root := t.TempDir()
	writePartFixture(t, root, "book", "part: Wrong\n")
	write(t, filepath.Join(root, "canon", "locks.yaml"), "front_matter_rules:\n  - field: part\n    valid_values:\n      - Right\n")
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	findings, err := validate.Run(root, validate.Config{}, registry)
	if err != nil {
		t.Fatalf("Run(): %v", err)
	}

	if !hasFinding(findings, "frontmatter.enum", "Wrong") {
		t.Fatalf("findings = %#v, want part enum finding", findings)
	}
}

func writePartFixture(t *testing.T, root, bookPath, part string) {
	t.Helper()
	manifest := fmt.Sprintf("series:\n  name: Test\ncanon:\n  locks: canon/locks.yaml\nbooks:\n  - number: 1\n    title: Book\n    path: %s\n    manuscript: manuscript/\n", bookPath)
	write(t, filepath.Join(root, "SERIES.yaml"), manifest)
	write(t, filepath.Join(root, "canon", "locks.yaml"), "front_matter_rules: []\n")
	chapter := "---\ntitle: Chapter 1\nchapter: 1\nstory: Book\nseries: Test\n" + part + "pov: Mara\nword_count: 3\nstatus: imported\n---\nOne two three.\n"
	write(t, filepath.Join(root, filepath.FromSlash(bookPath), "manuscript", "chapter-01-one.md"), chapter)
}

func hasFinding(findings []finding.Finding, rule, matched string) bool {
	for _, item := range findings {
		if item.Rule == rule && item.MatchedText == matched {
			return true
		}
	}
	return false
}
