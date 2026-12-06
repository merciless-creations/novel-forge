package cli

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
	"github.com/merciless-creations/novel-forge/validator/internal/version"
)

const usage = "usage: novel-forge-validator [--version|rules|PATH]"

func Run(args []string, stdout, stderr io.Writer) int {
	registry, err := rules.Builtin()
	if err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "validate rule table: %v\n", err); writeErr != nil {
			return 2
		}
		return 2
	}
	if len(args) == 1 && args[0] == "--version" {
		if _, err := fmt.Fprintf(stdout, "novel-forge-validator %s (rule-table %s)\n", version.Build, version.RuleTable); err != nil {
			return 2
		}
		return 0
	}
	if len(args) == 1 && args[0] == "rules" {
		encoder := json.NewEncoder(stdout)
		encoder.SetEscapeHTML(false)
		if err := encoder.Encode(registry.All()); err != nil {
			if _, writeErr := fmt.Fprintf(stderr, "encode rule table: %v\n", err); writeErr != nil {
				return 2
			}
			return 2
		}
		return 0
	}
	flags := flag.NewFlagSet("novel-forge-validator", flag.ContinueOnError)
	flags.SetOutput(stderr)
	tolerance := flags.Int("word-count-tolerance", 0, "allowed absolute difference between declared and computed word count")
	var usageError error
	flags.Usage = func() {
		_, usageError = fmt.Fprintln(stderr, usage)
	}
	if err := flags.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) && usageError == nil {
			return 0
		}
		return 2
	}
	if flags.NArg() != 1 || *tolerance < 0 {
		flags.Usage()
		if usageError != nil {
			return 2
		}
		return 2
	}
	findings, err := validate.Run(flags.Arg(0), validate.Config{WordCountTolerance: *tolerance}, registry)
	if err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "validate manuscript: %v\n", err); writeErr != nil {
			return 2
		}
		return 2
	}
	encoder := json.NewEncoder(stdout)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(findings); err != nil {
		if _, writeErr := fmt.Fprintf(stderr, "encode findings: %v\n", err); writeErr != nil {
			return 2
		}
		return 2
	}
	if len(findings) > 0 {
		return 1
	}
	return 0
}
