package validate

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"

	"github.com/merciless-creations/novel-forge/validator/internal/canon"
	"github.com/merciless-creations/novel-forge/validator/internal/finding"
	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/series"
)

type Config struct {
	WordCountTolerance int
	Profile            rules.Profile
}

func Run(input string, config Config, registry *rules.Registry) ([]finding.Finding, error) {
	result, err := RunReport(input, config, registry)
	return result.Findings, err
}

func RunReport(input string, config Config, registry *rules.Registry) (Result, error) {
	root, err := series.LocateRoot(input)
	if err != nil {
		return Result{}, err
	}
	inspection := series.Inspect(root)
	collector := newCollector(registry)
	for _, problem := range inspection.Problems {
		collector.add(problem.Rule, problem.Path, problem.Line, 1, problem.Matched, problem.Message, problem.Message, "")
	}
	if !inspection.Ready {
		return Result{Findings: collector.sorted()}, nil
	}
	constraints, err := loadConstraints(inspection.Manifest)
	if err != nil {
		return Result{}, err
	}
	terms, err := loadCanonTerms(inspection.Manifest)
	if err != nil {
		return Result{}, err
	}
	names, namesAvailable, err := canon.LoadCharacterNames(inspection.Manifest)
	if err != nil {
		return Result{}, err
	}
	profile := config.Profile
	if profile == "" {
		profile = rules.ProfileDefault
	}
	active, excluded, err := registry.Candidates(profile)
	if err != nil {
		return Result{}, err
	}
	paths, err := series.ManuscriptFiles(input, inspection.Manifest)
	if err != nil {
		return Result{}, err
	}
	result := Result{ExcludedRules: excluded}
	chapters := make([]manuscript.Chapter, 0, len(paths))
	for _, path := range paths {
		book, found := series.BookForManuscript(path, inspection.Manifest)
		if !found {
			return Result{}, fmt.Errorf("resolve manifest book for manuscript %s", path)
		}
		policy := manuscript.FrontMatterPolicy{Constraints: constraints, RequirePart: book.UsesParts()}
		chapter, malformed, chapterResult, err := validateChapter(path, root, policy, terms, active, names, namesAvailable, config, collector)
		if err != nil {
			return Result{}, err
		}
		result.Metrics = append(result.Metrics, chapterResult.Metrics...)
		result.ReducedCoverage = append(result.ReducedCoverage, chapterResult.ReducedCoverage...)
		if !malformed {
			chapters = append(chapters, chapter)
		}
	}
	bookTitles := make([]string, 0, len(inspection.Manifest.Books))
	for _, book := range inspection.Manifest.Books {
		bookTitles = append(bookTitles, book.Title)
	}
	for _, problem := range manuscript.SequenceProblems(chapters, bookTitles) {
		collector.add(problem.Rule, "SERIES.yaml", problem.Line, problem.Column, problem.Matched, problem.Message, problem.Message, "")
	}
	result.Findings = collector.sorted()
	return result, nil
}

func validateChapter(path, root string, policy manuscript.FrontMatterPolicy, terms []canon.Term, active []rules.Rule, names []string, namesAvailable bool, config Config, collector *findingCollector) (manuscript.Chapter, bool, Result, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return manuscript.Chapter{}, false, Result{}, fmt.Errorf("read manuscript %s: %w", path, err)
	}
	relative, err := filepath.Rel(root, path)
	if err != nil {
		return manuscript.Chapter{}, false, Result{}, fmt.Errorf("resolve manuscript path: %w", err)
	}
	relative = filepath.ToSlash(relative)
	chapter, problems := manuscript.Parse(relative, data, policy)
	malformed := false
	for _, problem := range problems {
		collector.add(problem.Rule, relative, problem.Line, problem.Column, problem.Matched, problem.Message, problem.Message, "")
		if problem.Rule == "frontmatter.malformed" {
			malformed = true
		}
	}
	if malformed {
		return chapter, true, Result{}, nil
	}
	if problem := manuscript.WordCountProblem(chapter, config.WordCountTolerance); problem != nil {
		collector.add(problem.Rule, relative, problem.Line, problem.Column, problem.Matched, problem.Message, problem.Message, "")
	}
	for _, discrepancy := range canon.Match(chapter.Body, terms) {
		collector.add(
			"canon.spelling", relative, discrepancy.Line+chapter.BodyLine-1, discrepancy.Column,
			discrepancy.Observed, discrepancy.Context, discrepancy.Message, discrepancy.Source,
		)
	}
	chapterResult, err := addProseResults(relative, chapter, active, names, namesAvailable, collector)
	if err != nil {
		return manuscript.Chapter{}, false, Result{}, err
	}
	return chapter, false, chapterResult, nil
}

func loadConstraints(manifest series.Manifest) (map[string][]string, error) {
	for _, reference := range manifest.References {
		if reference.Key != "canon.locks" {
			continue
		}
		if _, err := os.Stat(reference.Absolute); os.IsNotExist(err) {
			return map[string][]string{}, nil
		}
		return manuscript.LoadFrontMatterConstraints(reference.Absolute)
	}
	return map[string][]string{}, nil
}

func loadCanonTerms(manifest series.Manifest) ([]canon.Term, error) {
	available := manifest
	available.References = make([]series.Reference, 0, len(manifest.References))
	for _, reference := range manifest.References {
		if reference.Key != "canon.characters" && reference.Key != "canon.locks" {
			continue
		}
		if _, err := os.Stat(reference.Absolute); err == nil {
			available.References = append(available.References, reference)
		}
	}
	return canon.LoadTerms(available)
}

type findingCollector struct {
	registry *rules.Registry
	ordinals map[string]int
	findings []finding.Finding
}

func newCollector(registry *rules.Registry) *findingCollector {
	return &findingCollector{registry: registry, ordinals: make(map[string]int)}
}

func (c *findingCollector) add(ruleID, path string, line, column int, matched, context, message, source string) {
	rule, found := c.registry.Rule(ruleID)
	if !found {
		return
	}
	identity := finding.Identity{Rule: ruleID, RelativePath: path, MatchedText: matched, Context: context}
	base := finding.DeriveIdentifier(identity)
	c.ordinals[base]++
	location := finding.Range{
		Start: finding.Position{Line: line, Column: column},
		End:   finding.Position{Line: line, Column: column + len([]rune(matched))},
	}
	result := finding.New(rule, path, location, matched, context, c.ordinals[base])
	result.Message = message
	if source != "" {
		result.Source = source
	}
	c.findings = append(c.findings, result)
}

func (c *findingCollector) sorted() []finding.Finding {
	sort.Slice(c.findings, func(i, j int) bool {
		left, right := c.findings[i], c.findings[j]
		if left.Path != right.Path {
			return left.Path < right.Path
		}
		if left.Location.Start.Line != right.Location.Start.Line {
			return left.Location.Start.Line < right.Location.Start.Line
		}
		if left.Location.Start.Column != right.Location.Start.Column {
			return left.Location.Start.Column < right.Location.Start.Column
		}
		if left.Rule != right.Rule {
			return left.Rule < right.Rule
		}
		return left.Identifier < right.Identifier
	})
	return c.findings
}
