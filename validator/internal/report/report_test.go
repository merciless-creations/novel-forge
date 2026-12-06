package report_test

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/report"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
)

func Test_Report_machine_and_human_forms_describe_same_findings(t *testing.T) {
	input := validate.Result{Findings: []finding.Finding{{
		Identifier: "nf-1", Rule: "prose.adverb", Kind: rules.KindCandidate, Severity: rules.SeverityAdvisory,
		Path: "chapter.md", Location: finding.Range{Start: finding.Position{Line: 2, Column: 3}, End: finding.Position{Line: 2, Column: 9}},
		MatchedText: "slowly", Source: "AI Prompt.md", BoundedClaim: "bounded", Precision: 0.8, PrecisionSampleSize: 5,
	}}}
	structured := report.New(input)

	machine, err := json.Marshal(structured)
	if err != nil {
		t.Fatalf("marshal report: %v", err)
	}
	var decoded report.Report
	if err := json.Unmarshal(machine, &decoded); err != nil {
		t.Fatalf("decode report: %v", err)
	}
	human := report.Human(structured)

	if err := decoded.Validate(); err != nil {
		t.Fatalf("schema validation: %v", err)
	}
	for _, item := range decoded.Findings {
		if !strings.Contains(human, item.Identifier) || !strings.Contains(human, string(item.Severity)) {
			t.Fatalf("human report omits machine finding: %q", human)
		}
	}
}

func Test_Report_separates_candidate_and_violation_totals(t *testing.T) {
	base := finding.Finding{
		Identifier: "nf-1", Rule: "rule", Severity: rules.SeverityAdvisory, Path: "chapter.md",
		Location:    finding.Range{Start: finding.Position{Line: 1, Column: 1}, End: finding.Position{Line: 1, Column: 2}},
		MatchedText: "x", Source: "source",
	}
	candidate := base
	candidate.Kind = rules.KindCandidate
	violation := base
	violation.Identifier = "nf-2"
	violation.Kind = rules.KindInvariant

	output := report.New(validate.Result{Findings: []finding.Finding{candidate, violation}})

	if output.Summary.Candidates != 1 || output.Summary.Violations != 1 {
		t.Fatalf("summary = %#v", output.Summary)
	}
}
