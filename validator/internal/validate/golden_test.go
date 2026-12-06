package validate_test

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
)

type cataloguedFinding struct {
	Rule        string `json:"rule"`
	Path        string `json:"path"`
	MatchedText string `json:"matched_text"`
	Line        int    `json:"line"`
}

func Test_RunReport_matches_golden_corpus_catalogue_exactly(t *testing.T) {
	root, err := filepath.Abs("../../testdata/golden-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	data, err := os.ReadFile(filepath.Join(root, "catalogue.json"))
	if err != nil {
		t.Fatalf("read catalogue: %v", err)
	}
	var want []cataloguedFinding
	if err := json.Unmarshal(data, &want); err != nil {
		t.Fatalf("decode catalogue: %v", err)
	}

	result, err := validate.RunReport(root, validate.Config{Profile: rules.ProfileDefault}, registry)
	if err != nil {
		t.Fatalf("RunReport(): %v", err)
	}
	got := make([]cataloguedFinding, len(result.Findings))
	for index, item := range result.Findings {
		got[index] = cataloguedFinding{Rule: item.Rule, Path: item.Path, MatchedText: item.MatchedText, Line: item.Location.Start.Line}
	}

	if len(got) != len(want) {
		t.Fatalf("catalogued findings = %#v, want %#v", got, want)
	}
	for index := range want {
		if got[index] != want[index] {
			t.Fatalf("finding[%d] = %#v, want %#v", index, got[index], want[index])
		}
	}
}

func Test_RunReport_golden_clean_file_produces_no_findings(t *testing.T) {
	path, err := filepath.Abs("../../testdata/golden-series/book-one/manuscript/chapter-01-clean.md")
	if err != nil {
		t.Fatalf("fixture path: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	result, err := validate.RunReport(path, validate.Config{Profile: rules.ProfileDefault}, registry)
	if err != nil {
		t.Fatalf("RunReport(): %v", err)
	}

	if len(result.Findings) != 0 {
		t.Fatalf("clean findings = %#v", result.Findings)
	}
}
