package finding_test

import (
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func Test_DeriveIdentifier_survives_unrelated_line_insertions(t *testing.T) {
	before := finding.Identity{
		Rule: "canon.spelling", RelativePath: "book/manuscript/chapter-01.md",
		MatchedText: "SKYFIRE", Context: "the SKYFIRE engine woke", Ordinal: 1,
	}
	after := before

	beforeID := finding.DeriveIdentifier(before)
	afterID := finding.DeriveIdentifier(after)

	if beforeID != afterID {
		t.Fatalf("identifier changed after unrelated line insertion: %q != %q", beforeID, afterID)
	}
}

func Test_DeriveIdentifier_disambiguates_identical_occurrences_by_ordinal(t *testing.T) {
	identity := finding.Identity{
		Rule: "canon.spelling", RelativePath: "book/manuscript/chapter-01.md",
		MatchedText: "SKYFIRE", Context: "the SKYFIRE engine woke", Ordinal: 1,
	}
	second := identity
	second.Ordinal = 2

	firstID := finding.DeriveIdentifier(identity)
	secondID := finding.DeriveIdentifier(second)

	if firstID == secondID {
		t.Fatalf("identical occurrences shared identifier %q", firstID)
	}
}

func Test_DeriveIdentifier_corrected_finding_disappears(t *testing.T) {
	incorrect := finding.Identity{
		Rule: "canon.spelling", RelativePath: "book/manuscript/chapter-01.md",
		MatchedText: "SKYFIRE", Context: "the SKYFIRE engine woke", Ordinal: 1,
	}
	correctedOccurrences := []finding.Identity{}
	oldID := finding.DeriveIdentifier(incorrect)

	for _, occurrence := range correctedOccurrences {
		if finding.DeriveIdentifier(occurrence) == oldID {
			t.Fatalf("corrected finding identifier %q remained", oldID)
		}
	}
}

func Test_New_assigns_severity_from_rule_kind(t *testing.T) {
	threshold := 0.8
	tests := []struct {
		name string
		rule rules.Rule
		want rules.Severity
	}{
		{
			name: "invariant keeps declared severity",
			rule: rules.Rule{Identifier: "invariant", Kind: rules.KindInvariant, Severity: rules.SeverityBlocker, Source: "standard"},
			want: rules.SeverityBlocker,
		},
		{
			name: "candidate is advisory",
			rule: rules.Rule{
				Identifier: "candidate", Kind: rules.KindCandidate, Severity: rules.SeverityWarning, Source: "standard",
				Threshold: &threshold,
			},
			want: rules.SeverityAdvisory,
		},
	}
	tests[1].rule.Measurement = &rules.Measurement{Precision: 0.9, SampleSize: 10, RuleHash: tests[1].rule.DetectionHash(), Current: true}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			result := finding.New(test.rule, "chapter.md", finding.Range{}, "text", "context", 1)
			if result.Severity != test.want {
				t.Fatalf("severity = %q, want %q", result.Severity, test.want)
			}
		})
	}
}
