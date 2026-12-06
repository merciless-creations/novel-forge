package rules

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"strings"
)

type Kind string

const (
	KindInvariant Kind = "invariant"
	KindCandidate Kind = "candidate"
)

type Severity string

const (
	SeverityBlocker  Severity = "blocker"
	SeverityWarning  Severity = "warning"
	SeverityNote     Severity = "note"
	SeverityAdvisory Severity = "advisory"
)

type Scope string

const (
	ScopeSeries  Scope = "series"
	ScopeBook    Scope = "book"
	ScopeChapter Scope = "chapter"
)

type Measurement struct {
	Precision  float64 `json:"precision"`
	SampleSize int     `json:"sample_size"`
	RuleHash   string  `json:"rule_hash"`
	Current    bool    `json:"current"`
}

type Rule struct {
	Identifier         string       `json:"identifier"`
	Kind               Kind         `json:"kind"`
	Severity           Severity     `json:"severity"`
	Scope              Scope        `json:"scope"`
	Description        string       `json:"description"`
	Source             string       `json:"source"`
	BoundedClaim       string       `json:"bounded_claim,omitempty"`
	Exclusions         []string     `json:"exclusions,omitempty"`
	Threshold          *float64     `json:"threshold,omitempty"`
	Measurement        *Measurement `json:"measurement,omitempty"`
	Detector           string       `json:"detector,omitempty"`
	Terms              []string     `json:"terms,omitempty"`
	TermCategory       string       `json:"term_category,omitempty"`
	PublishedExamples  []string     `json:"published_examples,omitempty"`
	AdmissionCriterion string       `json:"admission_criterion,omitempty"`
	SegmenterBounded   bool         `json:"segmenter_bounded,omitempty"`
}

func (r Rule) DetectionHash() string {
	material := strings.Join([]string{
		r.Detector,
		strings.Join(r.Terms, "\x1f"),
		strings.Join(r.Exclusions, "\x1f"),
	}, "\x00")
	sum := sha256.Sum256([]byte(material))
	return hex.EncodeToString(sum[:])
}

func (r Rule) validate() error {
	if r.Identifier == "" {
		return fmt.Errorf("rule identifier is required")
	}
	if r.Kind != KindInvariant && r.Kind != KindCandidate {
		return fmt.Errorf("rule %q has no recorded kind", r.Identifier)
	}
	if r.Severity == "" || r.Scope == "" || r.Description == "" || r.Source == "" {
		return fmt.Errorf("rule %q is missing required metadata", r.Identifier)
	}
	if r.Kind == KindCandidate {
		if r.BoundedClaim == "" {
			return fmt.Errorf("candidate rule %q has no bounded claim", r.Identifier)
		}
		if r.Threshold == nil {
			return fmt.Errorf("candidate rule %q has no threshold", r.Identifier)
		}
		if r.Measurement == nil || r.Measurement.SampleSize <= 0 {
			return fmt.Errorf("candidate rule %q has no recorded measurement", r.Identifier)
		}
		if !r.Measurement.Current || r.Measurement.RuleHash != r.DetectionHash() {
			return fmt.Errorf("candidate rule %q has a stale measurement: stored %s, current %s", r.Identifier, r.Measurement.RuleHash, r.DetectionHash())
		}
		if err := validateTerms(r); err != nil {
			return err
		}
	}
	return nil
}

func validateTerms(rule Rule) error {
	if len(rule.Terms) == 0 {
		return nil
	}
	allowed, found := categoryTerms[rule.TermCategory]
	if !found {
		return fmt.Errorf("candidate rule %q has terms but no known term category", rule.Identifier)
	}
	for _, term := range rule.Terms {
		if !allowed[term] {
			return fmt.Errorf("candidate rule %q term %q is outside category %q", rule.Identifier, term, rule.TermCategory)
		}
	}
	return nil
}

var categoryTerms = map[string]map[string]bool{
	"adverb-exclusion": termSet("ally", "apply", "belly", "bully", "early", "family", "fly", "folly", "holy", "Italy", "jolly", "July", "lily", "lonely", "only", "rally", "reply", "supply", "tally"),
	"sensory-filter":   termSet("feel", "felt", "hear", "heard", "notice", "noticed", "observe", "observed", "see", "saw", "taste", "tasted", "watch", "watched"),
	"past-participle":  termSet("destroyed", "delivered", "found", "given", "seen", "taken", "told", "written"),
	"dialogue-tag":     termSet("announced", "chuckled", "cried", "declared", "exclaimed", "growled", "hissed", "laughed", "murmured", "muttered", "replied", "responded", "shouted", "sighed", "snapped", "whimpered", "whispered"),
	"filler":           termSet("even", "just", "really", "seem", "seemed", "that", "then", "very"),
	"worn-phrase":      termSet("closed her eyes", "closed his eyes", "clung to the", "the edge of", "the memory of", "the promise of", "the weight of"),
}

func termSet(terms ...string) map[string]bool {
	result := make(map[string]bool, len(terms))
	for _, term := range terms {
		result[term] = true
	}
	return result
}
