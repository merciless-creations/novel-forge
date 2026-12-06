package precision_test

import (
	"encoding/json"
	"os"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/precision"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func Test_Measure_reproduces_stored_detection_precision_and_sample_sizes(t *testing.T) {
	data, err := os.ReadFile("../../testdata/precision-corpus/labels.json")
	if err != nil {
		t.Fatalf("read labels: %v", err)
	}
	var samples []precision.Sample
	if err := json.Unmarshal(data, &samples); err != nil {
		t.Fatalf("decode labels: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	results, err := precision.Measure(registry, samples)
	if err != nil {
		t.Fatalf("Measure(): %v", err)
	}

	active, _, err := registry.Candidates(rules.ProfileAll)
	if err != nil {
		t.Fatalf("candidate profile: %v", err)
	}
	if len(results) != len(active) {
		t.Fatalf("measured rules = %d, candidate rules = %d", len(results), len(active))
	}
	for _, result := range results {
		rule, found := registry.Rule(result.Rule)
		if !found {
			t.Fatalf("measured unknown rule %q", result.Rule)
		}
		if result.Precision != rule.Measurement.Precision || result.SampleSize != rule.Measurement.SampleSize || result.RuleHash != rule.Measurement.RuleHash {
			t.Fatalf("measurement %s = %#v, stored %#v", result.Rule, result, rule.Measurement)
		}
	}
}

func Test_Default_profile_excludes_only_rules_below_measured_threshold(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	active, excluded, err := registry.Candidates(rules.ProfileDefault)
	if err != nil {
		t.Fatalf("default profile: %v", err)
	}

	if len(active) != 6 || len(excluded) != 2 || excluded[0].Rule != "prose.filler" || excluded[1].Rule != "prose.filter-verb" {
		t.Fatalf("active = %#v, excluded = %#v", active, excluded)
	}
}
