package precision

import (
	"fmt"
	"sort"

	"github.com/merciless-creations/novel-forge/validator/internal/prose"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

type Sample struct {
	Rule           string   `json:"rule"`
	Text           string   `json:"text"`
	ExpectedMatch  string   `json:"expected_match"`
	Genuine        bool     `json:"genuine"`
	CharacterNames []string `json:"character_names,omitempty"`
	Source         string   `json:"source"`
}

type Result struct {
	Rule       string  `json:"rule"`
	Precision  float64 `json:"precision"`
	SampleSize int     `json:"sample_size"`
	RuleHash   string  `json:"rule_hash"`
}

func Measure(registry *rules.Registry, samples []Sample) ([]Result, error) {
	totals := make(map[string]int)
	genuine := make(map[string]int)
	for index, sample := range samples {
		rule, found := registry.Rule(sample.Rule)
		if !found || rule.Kind != rules.KindCandidate {
			return nil, fmt.Errorf("sample %d names unknown candidate rule %q", index, sample.Rule)
		}
		analysis, err := prose.Analyze(sample.Text, []rules.Rule{rule}, sample.CharacterNames, true)
		if err != nil {
			return nil, fmt.Errorf("measure sample %d: %w", index, err)
		}
		if len(analysis.Matches) != 1 || analysis.Matches[0].Text != sample.ExpectedMatch {
			return nil, fmt.Errorf("sample %d for %s produced matches %#v, expected %q", index, sample.Rule, analysis.Matches, sample.ExpectedMatch)
		}
		totals[sample.Rule]++
		if sample.Genuine {
			genuine[sample.Rule]++
		}
	}
	result := make([]Result, 0, len(totals))
	for ruleID, total := range totals {
		rule, _ := registry.Rule(ruleID)
		result = append(result, Result{
			Rule: ruleID, Precision: float64(genuine[ruleID]) / float64(total),
			SampleSize: total, RuleHash: rule.DetectionHash(),
		})
	}
	sort.Slice(result, func(i, j int) bool { return result[i].Rule < result[j].Rule })
	return result, nil
}
