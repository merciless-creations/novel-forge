package rules

import (
	"fmt"
	"sort"
)

type Registration struct {
	Rule       Rule `json:"rule"`
	CodeBacked bool `json:"code_backed"`
}

type Registry struct {
	entries map[string]Registration
}

type Profile string

const (
	ProfileDefault Profile = "default"
	ProfileAll     Profile = "all"
)

type Exclusion struct {
	Rule   string `json:"rule"`
	Reason string `json:"reason"`
}

func NewRegistry() *Registry {
	return &Registry{entries: make(map[string]Registration)}
}

func (r *Registry) RegisterInvariant(rule Rule) error {
	if rule.Kind != KindInvariant {
		return fmt.Errorf("register invariant %q: kind is %q", rule.Identifier, rule.Kind)
	}
	return r.register(Registration{Rule: rule, CodeBacked: true})
}

func (r *Registry) RegisterCandidate(rule Rule) error {
	if rule.Kind != KindCandidate {
		return fmt.Errorf("register candidate %q: kind is %q", rule.Identifier, rule.Kind)
	}
	return r.register(Registration{Rule: rule, CodeBacked: false})
}

func (r *Registry) RegisterUnchecked(rule Rule, codeBacked bool) error {
	return r.register(Registration{Rule: rule, CodeBacked: codeBacked})
}

func (r *Registry) register(entry Registration) error {
	if _, exists := r.entries[entry.Rule.Identifier]; exists {
		return fmt.Errorf("rule %q is registered more than once", entry.Rule.Identifier)
	}
	r.entries[entry.Rule.Identifier] = entry
	return nil
}

func (r *Registry) Validate() error {
	for _, entry := range r.All() {
		if err := entry.Rule.validate(); err != nil {
			return err
		}
		if entry.Rule.Kind == KindInvariant && !entry.CodeBacked {
			return fmt.Errorf("invariant rule %q is not code-backed", entry.Rule.Identifier)
		}
		if entry.Rule.Kind == KindCandidate && entry.CodeBacked {
			return fmt.Errorf("candidate rule %q must be declarative", entry.Rule.Identifier)
		}
	}
	return nil
}

func (r *Registry) All() []Registration {
	entries := make([]Registration, 0, len(r.entries))
	for _, entry := range r.entries {
		entries = append(entries, entry)
	}
	sort.Slice(entries, func(i, j int) bool {
		return entries[i].Rule.Identifier < entries[j].Rule.Identifier
	})
	return entries
}

func (r *Registry) Rule(identifier string) (Rule, bool) {
	entry, found := r.entries[identifier]
	return entry.Rule, found
}

func (r *Registry) Candidates(profile Profile) ([]Rule, []Exclusion, error) {
	if profile != ProfileDefault && profile != ProfileAll {
		return nil, nil, fmt.Errorf("unknown rule profile %q", profile)
	}
	active := make([]Rule, 0)
	excluded := make([]Exclusion, 0)
	for _, entry := range r.All() {
		rule := entry.Rule
		if rule.Kind != KindCandidate {
			continue
		}
		below := rule.Measurement.Precision < *rule.Threshold
		if profile == ProfileDefault && below {
			excluded = append(excluded, Exclusion{
				Rule:   rule.Identifier,
				Reason: fmt.Sprintf("measured precision %.3f is below threshold %.3f", rule.Measurement.Precision, *rule.Threshold),
			})
			continue
		}
		active = append(active, rule)
	}
	return active, excluded, nil
}
