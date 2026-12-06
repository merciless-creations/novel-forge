package prose_test

import (
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/prose"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/sentence"
)

func Test_Analyze_detects_candidate_categories_with_scope_and_exclusions(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	active, _, err := registry.Candidates(rules.ProfileAll)
	if err != nil {
		t.Fatalf("candidate profile: %v", err)
	}
	body := "Mara slowly heard the door was taken. But family waited. \"She just listened,\" she whispered softly. The weight of silence remained."

	result, err := prose.Analyze(body, active, []string{"Mara"}, true)
	if err != nil {
		t.Fatalf("Analyze(): %v", err)
	}

	want := map[string]int{
		"prose.sentence-opener": 1, "prose.conjunction-opener": 1, "prose.adverb": 2,
		"prose.filter-verb": 1, "prose.passive": 1, "prose.dialogue-tag": 1,
		"prose.worn-phrase": 1,
	}
	got := make(map[string]int)
	for _, match := range result.Matches {
		got[match.Rule.Identifier]++
		if match.Rule.BoundedClaim == "" || !match.Rule.SegmenterBounded {
			t.Fatalf("candidate lacks bounded metadata: %#v", match.Rule)
		}
	}
	for rule, count := range want {
		if got[rule] != count {
			t.Fatalf("%s matches = %d, want %d; all = %#v", rule, got[rule], count, result.Matches)
		}
	}
	if got["prose.filler"] != 0 {
		t.Fatalf("dialogue filler produced narration candidate: %#v", result.Matches)
	}
}

func Test_Analyze_matches_every_published_rule_example(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	active, _, err := registry.Candidates(rules.ProfileAll)
	if err != nil {
		t.Fatalf("candidate profile: %v", err)
	}
	for _, rule := range active {
		for _, example := range rule.PublishedExamples {
			result, analyzeErr := prose.Analyze(example, []rules.Rule{rule}, []string{"Mara"}, true)
			if analyzeErr != nil {
				t.Fatalf("%s example %q: %v", rule.Identifier, example, analyzeErr)
			}
			if len(result.Matches) == 0 {
				t.Fatalf("%s did not match published example %q", rule.Identifier, example)
			}
		}
	}
}

func Test_Analyze_passive_rule_matches_all_editorial_examples_including_irregulars(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	rule, found := registry.Rule("prose.passive")
	if !found {
		t.Fatal("passive rule is absent")
	}
	examples := []string{"was taken", "was seen", "were found", "had been told", "was given", "were destroyed"}
	for _, example := range examples {
		result, analyzeErr := prose.Analyze(example, []rules.Rule{rule}, nil, false)
		if analyzeErr != nil {
			t.Fatalf("Analyze(%q): %v", example, analyzeErr)
		}
		if len(result.Matches) != 1 || !strings.EqualFold(result.Matches[0].Text, example) {
			t.Fatalf("passive example %q matches = %#v", example, result.Matches)
		}
	}
}

func Test_Analyze_reports_reduced_name_coverage_without_inferring_names(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	rule, found := registry.Rule("prose.sentence-opener")
	if !found {
		t.Fatal("sentence opener rule is absent")
	}

	result, err := prose.Analyze("Mara crossed the yard.", []rules.Rule{rule}, nil, false)
	if err != nil {
		t.Fatalf("Analyze(): %v", err)
	}

	if len(result.Matches) != 0 || len(result.ReducedCoverage) != 1 {
		t.Fatalf("result = %#v", result)
	}
}

func Test_Analyze_marks_candidate_scope_uncertain_when_quote_is_unclosed(t *testing.T) {
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}
	rule, found := registry.Rule("prose.adverb")
	if !found {
		t.Fatal("adverb rule is absent")
	}

	result, err := prose.Analyze("\"Smoke moved slowly", []rules.Rule{rule}, nil, false)
	if err != nil {
		t.Fatalf("Analyze(): %v", err)
	}

	if len(result.Matches) != 1 || result.Matches[0].ScopeCertainty != sentence.ScopeUncertain {
		t.Fatalf("matches = %#v", result.Matches)
	}
}
