package report

import (
	"fmt"
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/metrics"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
)

const SchemaVersion = 1

type Summary struct {
	Candidates          int `json:"candidates"`
	Violations          int `json:"violations"`
	Suppressed          int `json:"suppressed"`
	Baselined           int `json:"baselined"`
	ExcludedForAccuracy int `json:"excluded_for_accuracy"`
}

type SuppressionStatus struct {
	Obsolete []string `json:"obsolete,omitempty"`
	Invalid  []string `json:"invalid,omitempty"`
}

type Report struct {
	SchemaVersion   int               `json:"schema_version"`
	Findings        []finding.Finding `json:"findings"`
	Metrics         []metrics.Chapter `json:"metrics"`
	Summary         Summary           `json:"summary"`
	ExcludedRules   []rules.Exclusion `json:"excluded_rules"`
	ReducedCoverage []string          `json:"reduced_coverage"`
	Suppressions    SuppressionStatus `json:"suppressions"`
}

func New(result validate.Result) Report {
	output := Report{
		SchemaVersion: SchemaVersion,
		Findings:      nonNilFindings(result.Findings), Metrics: nonNilMetrics(result.Metrics),
		ExcludedRules: nonNilExclusions(result.ExcludedRules), ReducedCoverage: nonNilStrings(result.ReducedCoverage),
	}
	for _, item := range output.Findings {
		if item.Kind == rules.KindCandidate {
			output.Summary.Candidates++
		} else {
			output.Summary.Violations++
		}
	}
	output.Summary.ExcludedForAccuracy = len(output.ExcludedRules)
	return output
}

func (r Report) Validate() error {
	if r.SchemaVersion != SchemaVersion {
		return fmt.Errorf("unsupported report schema version %d", r.SchemaVersion)
	}
	for index, item := range r.Findings {
		if item.Identifier == "" || item.Rule == "" || item.Kind == "" || item.Severity == "" || item.Path == "" || item.MatchedText == "" || item.Source == "" {
			return fmt.Errorf("finding %d is missing a required field", index)
		}
		if item.Location.Start.Line < 1 || item.Location.Start.Column < 1 || item.Location.End.Line < 1 || item.Location.End.Column < 1 {
			return fmt.Errorf("finding %d has an invalid location", index)
		}
	}
	return nil
}

func Human(r Report) string {
	var output strings.Builder
	fmt.Fprintf(&output, "Novel Forge manuscript validation\nCandidates: %d  Violations: %d  Suppressed: %d  Baselined: %d\n", r.Summary.Candidates, r.Summary.Violations, r.Summary.Suppressed, r.Summary.Baselined)
	for _, exclusion := range r.ExcludedRules {
		fmt.Fprintf(&output, "Excluded %s: %s\n", exclusion.Rule, exclusion.Reason)
	}
	for _, coverage := range r.ReducedCoverage {
		fmt.Fprintf(&output, "Reduced coverage: %s\n", coverage)
	}
	for _, identifier := range r.Suppressions.Invalid {
		fmt.Fprintf(&output, "Invalid suppression (reason required): %s\n", identifier)
	}
	for _, identifier := range r.Suppressions.Obsolete {
		fmt.Fprintf(&output, "Obsolete suppression: %s\n", identifier)
	}
	for _, item := range r.Findings {
		fmt.Fprintf(&output, "[%s] %s %s %s:%d:%d %q (%s)\n", item.Severity, item.Kind, item.Rule, item.Path, item.Location.Start.Line, item.Location.Start.Column, item.MatchedText, item.Identifier)
		if item.BoundedClaim != "" {
			fmt.Fprintf(&output, "  Claim: %s Precision: %.3f (n=%d)\n", item.BoundedClaim, item.Precision, item.PrecisionSampleSize)
		}
	}
	for _, chapter := range r.Metrics {
		fmt.Fprintf(&output, "Metrics %s: sentences avg %.2f target %d-%d; paragraphs avg %.2f target <=%d; outliers %d\n", chapter.Path, chapter.Sentences.Average, chapter.Sentences.TargetMin, chapter.Sentences.TargetMax, chapter.Paragraphs.Average, chapter.Paragraphs.TargetMax, len(chapter.Outliers))
	}
	return output.String()
}

func nonNilFindings(values []finding.Finding) []finding.Finding {
	if values == nil {
		return []finding.Finding{}
	}
	return values
}

func nonNilMetrics(values []metrics.Chapter) []metrics.Chapter {
	if values == nil {
		return []metrics.Chapter{}
	}
	return values
}

func nonNilExclusions(values []rules.Exclusion) []rules.Exclusion {
	if values == nil {
		return []rules.Exclusion{}
	}
	return values
}

func nonNilStrings(values []string) []string {
	if values == nil {
		return []string{}
	}
	return values
}
