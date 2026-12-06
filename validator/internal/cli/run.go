package cli

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"

	"github.com/merciless-creations/novel-forge/validator/internal/report"
	"github.com/merciless-creations/novel-forge/validator/internal/review"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
	"github.com/merciless-creations/novel-forge/validator/internal/version"
)

const usage = "usage: novel-forge-validator [--version|rules|rule-docs|[--format json|human] [--profile default|all] PATH]\nexit statuses: 0 clean, 3 advisory candidates only, 1 invariant violation, 2 execution failure"

const (
	ExitClean     = 0
	ExitViolation = 1
	ExitFailure   = 2
	ExitAdvisory  = 3
)

func Run(args []string, stdout, stderr io.Writer) int {
	registry, err := rules.Builtin()
	if err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "validate rule table: %v\n", err); writeErr != nil {
			return ExitFailure
		}
		return ExitFailure
	}
	if len(args) == 1 && args[0] == "--version" {
		if _, err := fmt.Fprintf(stdout, "novel-forge-validator %s (rule-table %s)\n", version.Build, version.RuleTable); err != nil {
			return ExitFailure
		}
		return ExitClean
	}
	if len(args) == 1 && args[0] == "rules" {
		encoder := json.NewEncoder(stdout)
		encoder.SetEscapeHTML(false)
		if err := encoder.Encode(registry.All()); err != nil {
			if _, writeErr := fmt.Fprintf(stderr, "encode rule table: %v\n", err); writeErr != nil {
				return ExitFailure
			}
			return ExitFailure
		}
		return ExitClean
	}
	if len(args) == 1 && args[0] == "rule-docs" {
		if _, err := io.WriteString(stdout, rules.Markdown(registry.All())); err != nil {
			if _, writeErr := fmt.Fprintf(stderr, "render rule documentation: %v\n", err); writeErr != nil {
				return ExitFailure
			}
			return ExitFailure
		}
		return ExitClean
	}
	flags := flag.NewFlagSet("novel-forge-validator", flag.ContinueOnError)
	flags.SetOutput(stderr)
	tolerance := flags.Int("word-count-tolerance", 0, "allowed absolute difference between declared and computed word count")
	format := flags.String("format", "json", "report format: json or human")
	profile := flags.String("profile", string(rules.ProfileDefault), "candidate rule profile: default or all")
	suppressionsPath := flags.String("suppressions", "", "JSON file containing finding identifiers and required reasons")
	baselinePath := flags.String("baseline", "", "JSON baseline used to report only new findings")
	writeBaselinePath := flags.String("write-baseline", "", "write all current finding identifiers as a JSON baseline")
	var usageError error
	flags.Usage = func() {
		_, usageError = fmt.Fprintln(stderr, usage)
	}
	if err := flags.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) && usageError == nil {
			return ExitClean
		}
		return ExitFailure
	}
	if flags.NArg() != 1 || *tolerance < 0 || (*format != "json" && *format != "human") || (*profile != string(rules.ProfileDefault) && *profile != string(rules.ProfileAll)) {
		flags.Usage()
		if usageError != nil {
			return ExitFailure
		}
		return ExitFailure
	}
	result, err := validate.RunReport(flags.Arg(0), validate.Config{WordCountTolerance: *tolerance, Profile: rules.Profile(*profile)}, registry)
	if err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "validate manuscript: %v\n", err); writeErr != nil {
			return ExitFailure
		}
		return ExitFailure
	}
	if *writeBaselinePath != "" {
		if err := review.WriteBaseline(*writeBaselinePath, result.Findings); err != nil {
			if _, writeErr := fmt.Fprintf(stderr, "%v\n", err); writeErr != nil {
				return ExitFailure
			}
			return ExitFailure
		}
	}
	suppressions := review.SuppressionFile{}
	if *suppressionsPath != "" {
		suppressions, err = review.LoadSuppressions(*suppressionsPath)
		if err != nil {
			if _, writeErr := fmt.Fprintf(stderr, "%v\n", err); writeErr != nil {
				return ExitFailure
			}
			return ExitFailure
		}
	}
	baseline := review.Baseline{}
	if *baselinePath != "" {
		baseline, err = review.LoadBaseline(*baselinePath)
		if err != nil {
			if _, writeErr := fmt.Fprintf(stderr, "%v\n", err); writeErr != nil {
				return ExitFailure
			}
			return ExitFailure
		}
	}
	filtered, status := review.Apply(result.Findings, suppressions, baseline)
	result.Findings = filtered
	output := report.New(result)
	output.Summary.Suppressed = status.Suppressed
	output.Summary.Baselined = status.Baselined
	output.Suppressions.Obsolete = status.Obsolete
	output.Suppressions.Invalid = status.Invalid
	if err := output.Validate(); err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "validate report: %v\n", err); writeErr != nil {
			return ExitFailure
		}
		return ExitFailure
	}
	if err := emit(output, *format, stdout); err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "encode report: %v\n", err); writeErr != nil {
			return ExitFailure
		}
		return ExitFailure
	}
	if output.Summary.Violations > 0 {
		return ExitViolation
	}
	if output.Summary.Candidates > 0 {
		return ExitAdvisory
	}
	return ExitClean
}

func emit(output report.Report, format string, writer io.Writer) error {
	if format == "human" {
		_, err := fmt.Fprint(writer, report.Human(output))
		return err
	}
	encoder := json.NewEncoder(writer)
	encoder.SetEscapeHTML(false)
	return encoder.Encode(output)
}
