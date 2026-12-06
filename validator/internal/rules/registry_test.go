package rules_test

import (
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func Test_Registry_rejects_invalid_rule_metadata_at_startup(t *testing.T) {
	threshold := 0.9
	base := rules.Rule{
		Identifier:   "candidate.test",
		Kind:         rules.KindCandidate,
		Severity:     rules.SeverityAdvisory,
		Scope:        rules.ScopeChapter,
		Description:  "Finds a bounded lexical category.",
		Source:       "test standard",
		BoundedClaim: "A match identifies the lexical form, not whether it is undesirable.",
		Threshold:    &threshold,
	}
	base.Measurement = &rules.Measurement{Precision: 0.95, SampleSize: 20, RuleHash: base.DetectionHash(), Current: true}
	tests := []struct {
		name      string
		mutate    func(*rules.Rule)
		wantError string
	}{
		{"missing kind", func(rule *rules.Rule) { rule.Kind = "" }, "no recorded kind"},
		{"missing bounded claim", func(rule *rules.Rule) { rule.BoundedClaim = "" }, "no bounded claim"},
		{"missing threshold", func(rule *rules.Rule) { rule.Threshold = nil }, "no threshold"},
		{"missing measurement", func(rule *rules.Rule) { rule.Measurement = nil }, "no recorded measurement"},
		{"stale measurement", func(rule *rules.Rule) { rule.Exclusions = []string{"changed"} }, "stale measurement"},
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
		Threshold: &threshold,
	}
	candidate.Measurement = &rules.Measurement{Precision: 0.9, SampleSize: 10, RuleHash: candidate.DetectionHash(), Current: true}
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

func Test_Registry_profiles_exclude_below_threshold_rules_only_by_default(t *testing.T) {
	threshold := 0.8
	definition := rules.Rule{
		Identifier: "candidate.low", Kind: rules.KindCandidate, Severity: rules.SeverityAdvisory,
		Scope: rules.ScopeChapter, Description: "candidate", Source: "source", BoundedClaim: "bounded",
		Threshold: &threshold,
	}
	definition.Measurement = &rules.Measurement{Precision: 0.5, SampleSize: 4, RuleHash: definition.DetectionHash(), Current: true}
	registry := rules.NewRegistry()
	if err := registry.RegisterCandidate(definition); err != nil {
		t.Fatalf("register candidate: %v", err)
	}
	if err := registry.Validate(); err != nil {
		t.Fatalf("validate: %v", err)
	}

	defaultRules, excluded, err := registry.Candidates(rules.ProfileDefault)
	if err != nil {
		t.Fatalf("default profile: %v", err)
	}
	allRules, _, err := registry.Candidates(rules.ProfileAll)
	if err != nil {
		t.Fatalf("all profile: %v", err)
	}

	if len(defaultRules) != 0 || len(excluded) != 1 || excluded[0].Rule != definition.Identifier {
		t.Fatalf("default rules = %#v, exclusions = %#v", defaultRules, excluded)
	}
	if len(allRules) != 1 || allRules[0].Identifier != definition.Identifier {
		t.Fatalf("all rules = %#v", allRules)
	}
}

func Test_Registry_rejects_term_outside_the_rule_category(t *testing.T) {
	threshold := 0.8
	definition := rules.Rule{
		Identifier: "candidate.filter", Kind: rules.KindCandidate, Severity: rules.SeverityAdvisory,
		Scope: rules.ScopeChapter, Description: "candidate", Source: "source", BoundedClaim: "bounded",
		Threshold: &threshold, Detector: "filter-verb", Terms: []string{"could"}, TermCategory: "sensory-filter",
	}
	definition.Measurement = &rules.Measurement{Precision: 1, SampleSize: 1, RuleHash: definition.DetectionHash(), Current: true}
	registry := rules.NewRegistry()
	if err := registry.RegisterCandidate(definition); err != nil {
		t.Fatalf("register candidate: %v", err)
	}

	err := registry.Validate()

	if err == nil || !strings.Contains(err.Error(), "outside category") {
		t.Fatalf("Validate() error = %v", err)
	}
}

func Test_Builtin_sentence_scoped_candidates_record_segmenter_bound(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("Builtin(): %v", err)
	}
	active, _, err := registry.Candidates(rules.ProfileAll)
	if err != nil {
		t.Fatalf("all profile: %v", err)
	}
	for _, rule := range active {
		if !rule.SegmenterBounded {
			t.Fatalf("candidate rule %q does not record the segmenter accuracy bound", rule.Identifier)
		}
	}
}
