package validate_test

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
)

func Test_Run_validates_series_through_real_file_surface(t *testing.T) {
	root, err := filepath.Abs("../series/testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	findings, err := validate.Run(root, validate.Config{WordCountTolerance: 0}, registry)

	if err != nil {
		t.Fatalf("Run(): %v", err)
	}
	if len(findings) != 1 || findings[0].Rule != "manifest.undeclared-manuscript" {
		t.Fatalf("findings = %#v", findings)
	}
}

func Test_Run_is_byte_order_deterministic_at_finding_boundary(t *testing.T) {
	root, err := filepath.Abs("../series/testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	first, err := validate.Run(root, validate.Config{}, registry)
	if err != nil {
		t.Fatalf("first Run(): %v", err)
	}
	second, err := validate.Run(root, validate.Config{}, registry)
	if err != nil {
		t.Fatalf("second Run(): %v", err)
	}

	if len(first) != len(second) {
		t.Fatalf("finding lengths differ: %d != %d", len(first), len(second))
	}
	for index := range first {
		if first[index] != second[index] {
			t.Fatalf("finding[%d] differs: %#v != %#v", index, first[index], second[index])
		}
	}
}

func Test_Run_word_count_finding_explains_itself_without_quoting_the_chapter(t *testing.T) {
	root := t.TempDir()
	writeSeriesWithChapter(t, root, 4000, "Smoke crossed the yard and the gate stood open.")
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	findings, err := validate.Run(root, validate.Config{WordCountTolerance: 5}, registry)
	if err != nil {
		t.Fatalf("Run(): %v", err)
	}

	var found *finding.Finding
	for index := range findings {
		if findings[index].Rule == "chapter.word-count" {
			found = &findings[index]
			break
		}
	}
	if found == nil {
		t.Fatalf("no word-count finding in %#v", findings)
	}
	if !strings.Contains(found.Message, "4000") || !strings.Contains(found.Message, "declared word count") {
		t.Fatalf("message does not explain the mismatch: %q", found.Message)
	}
	if strings.Contains(found.Message, "Smoke crossed the yard") {
		t.Fatalf("message quotes the chapter body: %q", found.Message)
	}
	if len(found.Message) > 200 {
		t.Fatalf("message is %d bytes; a word-count mismatch needs two numbers", len(found.Message))
	}
}

func writeSeriesWithChapter(t *testing.T, root string, declared int, body string) {
	t.Helper()
	manifest := "series:\n  name: \"Ash\"\nbooks:\n  - number: 1\n    title: \"One\"\n" +
		"    path: \"book-one\"\n    manuscript: \"manuscript/\"\n"
	write(t, filepath.Join(root, "SERIES.yaml"), manifest)
	chapter := fmt.Sprintf("---\ntitle: \"Chapter 1: One\"\nchapter: 1\nstory: \"One\"\n"+
		"series: \"Ash\"\npart: \"Part One\"\npov: \"Mara\"\nword_count: %d\nstatus: \"imported\"\n---\n%s\n",
		declared, body)
	write(t, filepath.Join(root, "book-one", "manuscript", "chapter-01-one.md"), chapter)
}

func write(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatalf("mkdir %s: %v", path, err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatalf("write %s: %v", path, err)
	}
}
