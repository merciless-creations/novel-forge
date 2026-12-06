package validate

import (
	"strings"
	"unicode/utf8"

	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
	"github.com/merciless-creations/novel-forge/validator/internal/metrics"
	"github.com/merciless-creations/novel-forge/validator/internal/prose"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func addProseResults(relative string, chapter manuscript.Chapter, active []rules.Rule, names []string, namesAvailable bool, collector *findingCollector) (Result, error) {
	analysis, err := prose.Analyze(chapter.Body, active, names, namesAvailable)
	if err != nil {
		return Result{}, err
	}
	for _, match := range analysis.Matches {
		line, column := bodyLocation(chapter, match.Start)
		collector.add(match.Rule.Identifier, relative, line, column, match.Text, match.Context, match.Rule.Description, "")
		collector.findings[len(collector.findings)-1].ScopeCertainty = string(match.ScopeCertainty)
	}
	measured := metrics.Measure(relative, chapter.Body)
	for index := range measured.Outliers {
		measured.Outliers[index].Line += chapter.BodyLine - 1
	}
	return Result{Metrics: []metrics.Chapter{measured}, ReducedCoverage: analysis.ReducedCoverage}, nil
}

func bodyLocation(chapter manuscript.Chapter, offset int) (int, int) {
	prefix := chapter.Body[:offset]
	line := chapter.BodyLine + strings.Count(prefix, "\n")
	lastNewline := strings.LastIndex(prefix, "\n")
	column := utf8.RuneCountInString(prefix[lastNewline+1:]) + 1
	return line, column
}
