package precision

import (
	"fmt"
	"sort"

	"github.com/merciless-creations/novel-forge/validator/internal/prose"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

type Corpus struct {
	Passages []Passage `json:"passages"`
	Labels   []Label   `json:"labels"`
}

type Passage struct {
	ID             string   `json:"id"`
	File           string   `json:"file"`
	Source         string   `json:"source"`
	CharacterNames []string `json:"character_names,omitempty"`
	Text           string   `json:"-"`
}

type Label struct {
	Rule       string `json:"rule"`
	Passage    string `json:"passage"`
	Text       string `json:"text"`
	Occurrence int    `json:"occurrence"`
	Genuine    bool   `json:"genuine"`
	Note       string `json:"note,omitempty"`
}

type MatchID struct {
	Rule       string `json:"rule"`
	Passage    string `json:"passage"`
	Text       string `json:"text"`
	Occurrence int    `json:"occurrence"`
}

type Result struct {
	Rule       string    `json:"rule"`
	Precision  float64   `json:"precision"`
	SampleSize int       `json:"sample_size"`
	Genuine    int       `json:"genuine"`
	Unlabelled []MatchID `json:"unlabelled,omitempty"`
	RuleHash   string    `json:"rule_hash"`
}

func Measure(registry *rules.Registry, corpus Corpus) ([]Result, error) {
	passages, err := indexPassages(corpus.Passages)
	if err != nil {
		return nil, err
	}
	labels, err := indexLabels(registry, passages, corpus.Labels)
	if err != nil {
		return nil, err
	}
	candidates, _, err := registry.Candidates(rules.ProfileAll)
	if err != nil {
		return nil, fmt.Errorf("list candidate rules: %w", err)
	}

	results := make([]Result, 0, len(candidates))
	seenLabels := make(map[MatchID]bool, len(labels))
	for _, rule := range candidates {
		result := Result{Rule: rule.Identifier, RuleHash: rule.DetectionHash()}
		for _, passage := range corpus.Passages {
			analysis, err := prose.Analyze(passage.Text, []rules.Rule{rule}, passage.CharacterNames, true)
			if err != nil {
				return nil, fmt.Errorf("measure %s in passage %q: %w", rule.Identifier, passage.ID, err)
			}
			occurrences := make(map[string]int)
			for _, match := range analysis.Matches {
				occurrences[match.Text]++
				identity := MatchID{
					Rule: rule.Identifier, Passage: passage.ID,
					Text: match.Text, Occurrence: occurrences[match.Text],
				}
				result.SampleSize++
				label, found := labels[identity]
				if !found {
					result.Unlabelled = append(result.Unlabelled, identity)
					continue
				}
				seenLabels[identity] = true
				if label.Genuine {
					result.Genuine++
				}
			}
		}
		if result.SampleSize > 0 {
			result.Precision = float64(result.Genuine) / float64(result.SampleSize)
		}
		results = append(results, result)
	}
	for identity := range labels {
		if !seenLabels[identity] {
			return nil, fmt.Errorf("label for %s in passage %q, text %q occurrence %d has no matching detection", identity.Rule, identity.Passage, identity.Text, identity.Occurrence)
		}
	}
	sort.Slice(results, func(i, j int) bool { return results[i].Rule < results[j].Rule })
	return results, nil
}

func indexPassages(passages []Passage) (map[string]Passage, error) {
	result := make(map[string]Passage, len(passages))
	for index, passage := range passages {
		if passage.ID == "" || passage.Source == "" || passage.Text == "" {
			return nil, fmt.Errorf("passage %d requires id, source, and text", index)
		}
		if _, exists := result[passage.ID]; exists {
			return nil, fmt.Errorf("passage id %q is duplicated", passage.ID)
		}
		result[passage.ID] = passage
	}
	return result, nil
}

func indexLabels(registry *rules.Registry, passages map[string]Passage, labels []Label) (map[MatchID]Label, error) {
	result := make(map[MatchID]Label, len(labels))
	for index, label := range labels {
		rule, found := registry.Rule(label.Rule)
		if !found || rule.Kind != rules.KindCandidate {
			return nil, fmt.Errorf("label %d names unknown candidate rule %q", index, label.Rule)
		}
		if _, found := passages[label.Passage]; !found {
			return nil, fmt.Errorf("label %d names unknown passage %q", index, label.Passage)
		}
		if label.Text == "" || label.Occurrence < 1 {
			return nil, fmt.Errorf("label %d requires text and a positive occurrence", index)
		}
		identity := MatchID{Rule: label.Rule, Passage: label.Passage, Text: label.Text, Occurrence: label.Occurrence}
		if _, exists := result[identity]; exists {
			return nil, fmt.Errorf("label %d duplicates match %#v", index, identity)
		}
		result[identity] = label
	}
	return result, nil
}
