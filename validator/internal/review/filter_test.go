package review_test

import (
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/review"
)

func Test_Apply_withholds_only_matching_suppressions_and_baseline_entries(t *testing.T) {
	findings := []finding.Finding{{Identifier: "nf-a"}, {Identifier: "nf-b"}, {Identifier: "nf-c"}}
	suppressions := review.SuppressionFile{Suppressions: []review.Suppression{
		{Identifier: "nf-a", Reason: "intentional"},
		{Identifier: "nf-missing", Reason: "old"},
	}}
	baseline := review.Baseline{SchemaVersion: 1, Identifiers: []string{"nf-b"}}

	filtered, status := review.Apply(findings, suppressions, baseline)

	if len(filtered) != 1 || filtered[0].Identifier != "nf-c" {
		t.Fatalf("filtered = %#v", filtered)
	}
	if status.Suppressed != 1 || status.Baselined != 1 || len(status.Obsolete) != 1 || status.Obsolete[0] != "nf-missing" {
		t.Fatalf("status = %#v", status)
	}
}

func Test_Apply_reports_reasonless_suppression_as_invalid_without_withholding(t *testing.T) {
	findings := []finding.Finding{{Identifier: "nf-a"}}

	filtered, status := review.Apply(findings, review.SuppressionFile{Suppressions: []review.Suppression{{Identifier: "nf-a"}}}, review.Baseline{})

	if len(filtered) != 1 || status.Suppressed != 0 || len(status.Invalid) != 1 || status.Invalid[0] != "nf-a" {
		t.Fatalf("filtered = %#v, status = %#v", filtered, status)
	}
}

func Test_WriteBaseline_roundtrips_sorted_finding_identifiers(t *testing.T) {
	path := filepath.Join(t.TempDir(), "baseline.json")
	findings := []finding.Finding{{Identifier: "nf-b"}, {Identifier: "nf-a"}}

	if err := review.WriteBaseline(path, findings); err != nil {
		t.Fatalf("WriteBaseline(): %v", err)
	}
	baseline, err := review.LoadBaseline(path)
	if err != nil {
		t.Fatalf("LoadBaseline(): %v", err)
	}

	if len(baseline.Identifiers) != 2 || baseline.Identifiers[0] != "nf-a" || baseline.Identifiers[1] != "nf-b" {
		t.Fatalf("baseline = %#v", baseline)
	}
}
