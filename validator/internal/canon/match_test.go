package canon_test

import (
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/canon"
)

func Test_Match_handles_exact_case_variant_and_absent_terms(t *testing.T) {
	terms := []canon.Term{{Canonical: "Skyfire", Variants: []string{"the Flame"}, Source: "canon/locks.yaml"}}
	tests := []struct {
		name string
		body string
		want int
	}{
		{"exact match", "Skyfire woke.", 0},
		{"case variation", "SKYFIRE woke.", 1},
		{"declared variant", "the Flame woke.", 0},
		{"term absent from canon", "Ashfall woke.", 0},
		{"substring is not an occurrence", "Skyfires woke.", 0},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			findings := canon.Match(test.body, terms)
			if len(findings) != test.want {
				t.Fatalf("findings = %#v, want %d", findings, test.want)
			}
		})
	}
}

func Test_Match_reports_forms_and_location_without_judgement(t *testing.T) {
	terms := []canon.Term{{Canonical: "Skyfire", Source: "canon/locks.yaml"}}

	findings := canon.Match("Before.\nSKYFIRE woke.", terms)

	if len(findings) != 1 {
		t.Fatalf("findings = %#v", findings)
	}
	finding := findings[0]
	if finding.Canonical != "Skyfire" || finding.Observed != "SKYFIRE" || finding.Line != 2 || finding.Column != 1 {
		t.Fatalf("finding = %#v", finding)
	}
	if finding.Message != "declared form \"Skyfire\"; observed form \"SKYFIRE\"" {
		t.Fatalf("message = %q", finding.Message)
	}
}
