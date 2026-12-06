package precision_test

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/precision"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func Test_Measure_reproduces_stored_precision_from_every_detected_match(t *testing.T) {
	corpus := loadCorpus(t)
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	results, err := precision.Measure(registry, corpus)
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
		if len(result.Unlabelled) != 0 {
			t.Errorf("measurement %s has unlabelled matches: %#v", result.Rule, result.Unlabelled)
			continue
		}
		rule, found := registry.Rule(result.Rule)
		if !found {
			t.Fatalf("measured unknown rule %q", result.Rule)
		}
		if result.Precision != rule.Measurement.Precision || result.SampleSize != rule.Measurement.SampleSize || result.RuleHash != rule.Measurement.RuleHash {
			t.Errorf("measurement %s = %#v, stored %#v", result.Rule, result, rule.Measurement)
		}
	}
}

func Test_Measure_counts_unlabelled_and_repeated_matches_conservatively(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	corpus := precision.Corpus{
		Passages: []precision.Passage{{
			ID: "passage", Source: "test fixture", Text: "He moved slowly and spoke slowly.",
		}},
		Labels: []precision.Label{{
			Rule: "prose.adverb", Passage: "passage", Text: "slowly", Occurrence: 1, Genuine: true,
		}},
	}

	results, err := precision.Measure(registry, corpus)
	if err != nil {
		t.Fatalf("Measure(): %v", err)
	}
	result := resultFor(t, results, "prose.adverb")

	if result.SampleSize != 2 || result.Genuine != 1 || result.Precision != 0.5 {
		t.Fatalf("adverb result = %#v, want 1 genuine of 2 matches", result)
	}
	wantUnlabelled := precision.MatchID{Rule: "prose.adverb", Passage: "passage", Text: "slowly", Occurrence: 2}
	if len(result.Unlabelled) != 1 || result.Unlabelled[0] != wantUnlabelled {
		t.Fatalf("unlabelled matches = %#v, want %#v", result.Unlabelled, wantUnlabelled)
	}
	if passive := resultFor(t, results, "prose.passive"); passive.SampleSize != 0 {
		t.Fatalf("passive result = %#v, want zero matches", passive)
	}
}

func loadCorpus(t *testing.T) precision.Corpus {
	t.Helper()
	root := "../../testdata/precision-corpus"
	data, err := os.ReadFile(filepath.Join(root, "labels.json"))
	if err != nil {
		t.Fatalf("read labels: %v", err)
	}
	var corpus precision.Corpus
	if err := json.Unmarshal(data, &corpus); err != nil {
		t.Fatalf("decode labels: %v", err)
	}
	for index := range corpus.Passages {
		passage := &corpus.Passages[index]
		data, err := os.ReadFile(filepath.Join(root, passage.File))
		if err != nil {
			t.Fatalf("read passage %q: %v", passage.ID, err)
		}
		passage.Text = string(data)
	}
	return corpus
}

func resultFor(t *testing.T, results []precision.Result, rule string) precision.Result {
	t.Helper()
	for _, result := range results {
		if result.Rule == rule {
			return result
		}
	}
	t.Fatalf("no result for %q in %#v", rule, results)
	return precision.Result{}
}
