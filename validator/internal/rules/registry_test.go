package rules_test

import (
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func Test_Registry_rejects_invalid_rule_metadata_at_startup(t *testing.T) {
	threshold := 0.9
	measurement := &rules.Measurement{Precision: 0.95, SampleSize: 20, Current: true}
	base := rules.Rule{
		Identifier:   "candidate.test",
		Kind:         rules.KindCandidate,
		Severity:     rules.SeverityAdvisory,
		Scope:        rules.ScopeChapter,
		Description:  "Finds a bounded lexical category.",
		Source:       "test standard",
		BoundedClaim: "A match identifies the lexical form, not whether it is undesirable.",
		Threshold:    &threshold,
		Measurement:  measurement,
	}
	tests := []struct {
		name      string
		mutate    func(*rules.Rule)
		wantError string
	}{
		{"missing kind", func(rule *rules.Rule) { rule.Kind = "" }, "no recorded kind"},
		{"missing bounded claim", func(rule *rules.Rule) { rule.BoundedClaim = "" }, "no bounded claim"},
		{"missing threshold", func(rule *rules.Rule) { rule.Threshold = nil }, "no threshold"},
		{"missing measurement", func(rule *rules.Rule) { rule.Measurement = nil }, "no recorded measurement"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			definition := base
			test.mutate(&definition)
			registry := rules.NewRegistry()
			if err := registry.RegisterUnchecked(definition, false); err != nil {
				t.Fatalf("register: %v", err)
			}

			err := registry.Validate()

			if err == nil || !strings.Contains(err.Error(), test.wantError) {
				t.Fatalf("Validate() error = %v, want containing %q", err, test.wantError)
			}
		})
	}
}

func Test_Registry_orders_invariants_and_candidates_in_one_table(t *testing.T) {
	threshold := 0.8
	registry := rules.NewRegistry()
	candidate := rules.Rule{
		Identifier: "z.candidate", Kind: rules.KindCandidate, Severity: rules.SeverityAdvisory,
		Scope: rules.ScopeChapter, Description: "candidate", Source: "source", BoundedClaim: "bounded",
		Threshold: &threshold, Measurement: &rules.Measurement{Precision: 0.9, SampleSize: 10, Current: true},
	}
	invariant := rules.Rule{
		Identifier: "a.invariant", Kind: rules.KindInvariant, Severity: rules.SeverityBlocker,
		Scope: rules.ScopeSeries, Description: "invariant", Source: "source",
	}
	if err := registry.RegisterCandidate(candidate); err != nil {
		t.Fatalf("register candidate: %v", err)
	}
	if err := registry.RegisterInvariant(invariant); err != nil {
		t.Fatalf("register invariant: %v", err)
	}

	if err := registry.Validate(); err != nil {
		t.Fatalf("validate: %v", err)
	}
	entries := registry.All()
	if len(entries) != 2 || entries[0].Rule.Identifier != "a.invariant" || entries[1].Rule.Identifier != "z.candidate" {
		t.Fatalf("ordered entries = %#v", entries)
	}
}
