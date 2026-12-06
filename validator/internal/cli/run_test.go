package cli_test

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/cli"
	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

func Test_Run_reports_build_and_rule_table_versions(t *testing.T) {
	var stdout bytes.Buffer
	var stderr bytes.Buffer

	exitCode := cli.Run([]string{"--version"}, &stdout, &stderr)

	if exitCode != 0 {
		t.Fatalf("exit code = %d, want 0", exitCode)
	}
	if !strings.Contains(stdout.String(), "dev") || !strings.Contains(stdout.String(), "rule-table 1") {
		t.Fatalf("version output = %q", stdout.String())
	}
	if stderr.Len() != 0 {
		t.Fatalf("stderr = %q, want empty", stderr.String())
	}
}

func Test_Run_dumps_machine_readable_rule_table(t *testing.T) {
	var stdout bytes.Buffer
	var stderr bytes.Buffer

	exitCode := cli.Run([]string{"rules"}, &stdout, &stderr)

	if exitCode != 0 {
		t.Fatalf("exit code = %d, stderr = %q", exitCode, stderr.String())
	}
	var entries []rules.Registration
	if err := json.Unmarshal(stdout.Bytes(), &entries); err != nil {
		t.Fatalf("decode rule table: %v", err)
	}
	if len(entries) != 13 {
		t.Fatalf("rule count = %d, want 13", len(entries))
	}
	if entries[0].Rule.Identifier != "canon.spelling" {
		t.Fatalf("first rule = %q, want canon.spelling", entries[0].Rule.Identifier)
	}
}

func Test_Run_validates_a_series_path(t *testing.T) {
	var stdout bytes.Buffer
	var stderr bytes.Buffer

	exitCode := cli.Run([]string{"../series/testdata/valid-series"}, &stdout, &stderr)

	if exitCode != 1 {
		t.Fatalf("exit code = %d, stderr = %q", exitCode, stderr.String())
	}
	if !strings.Contains(stdout.String(), "manifest.undeclared-manuscript") {
		t.Fatalf("stdout = %q", stdout.String())
	}
}

func Test_Run_help_is_successful(t *testing.T) {
	var stdout bytes.Buffer
	var stderr bytes.Buffer

	exitCode := cli.Run([]string{"--help"}, &stdout, &stderr)

	if exitCode != 0 {
		t.Fatalf("exit code = %d, stderr = %q", exitCode, stderr.String())
	}
	if !strings.Contains(stderr.String(), "usage: novel-forge-validator") {
		t.Fatalf("stderr = %q", stderr.String())
	}
}
