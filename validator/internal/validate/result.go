package validate

import (
	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/metrics"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

type Result struct {
	Findings        []finding.Finding
	Metrics         []metrics.Chapter
	ExcludedRules   []rules.Exclusion
	ReducedCoverage []string
}
