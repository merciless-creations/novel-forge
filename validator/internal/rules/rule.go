package rules

import "fmt"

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
	Current    bool    `json:"current"`
}

type Rule struct {
	Identifier   string       `json:"identifier"`
	Kind         Kind         `json:"kind"`
	Severity     Severity     `json:"severity"`
	Scope        Scope        `json:"scope"`
	Description  string       `json:"description"`
	Source       string       `json:"source"`
	BoundedClaim string       `json:"bounded_claim,omitempty"`
	Exclusions   []string     `json:"exclusions,omitempty"`
	Threshold    *float64     `json:"threshold,omitempty"`
	Measurement  *Measurement `json:"measurement,omitempty"`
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
	}
	return nil
}
