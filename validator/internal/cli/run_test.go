package cli_test

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/cli"
	"github.com/merciless-creations/novel-forge/validator/internal/report"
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
	if len(entries) != 21 {
		t.Fatalf("rule count = %d, want 21", len(entries))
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

func Test_Run_returns_advisory_status_for_candidates_without_violations(t *testing.T) {
	root := t.TempDir()
	manuscriptDir := filepath.Join(root, "book", "manuscript")
	if err := os.MkdirAll(manuscriptDir, 0o755); err != nil {
		t.Fatalf("create manuscript directory: %v", err)
	}
	manifest := "series:\n  name: \"Test\"\nbooks:\n  - number: 1\n    title: \"Book\"\n    path: \"book\"\n    manuscript: \"manuscript/\"\n"
	chapter := "---\ntitle: \"Chapter 1\"\nchapter: 1\nstory: \"Book\"\nseries: \"Test\"\npart: \"One\"\npov: \"Mara\"\nword_count: 3\nstatus: \"imported\"\n---\nHe walked slowly.\n"
	if err := os.WriteFile(filepath.Join(root, "SERIES.yaml"), []byte(manifest), 0o600); err != nil {
		t.Fatalf("write manifest: %v", err)
	}
	if err := os.WriteFile(filepath.Join(manuscriptDir, "chapter-01-test.md"), []byte(chapter), 0o600); err != nil {
		t.Fatalf("write chapter: %v", err)
	}
	var stdout bytes.Buffer
	var stderr bytes.Buffer

	exitCode := cli.Run([]string{root}, &stdout, &stderr)

	if exitCode != cli.ExitAdvisory {
		t.Fatalf("exit code = %d, stderr = %q", exitCode, stderr.String())
	}
	var output report.Report
	if err := json.Unmarshal(stdout.Bytes(), &output); err != nil {
		t.Fatalf("decode report: %v", err)
	}
	if output.Summary.Candidates != 2 || output.Summary.Violations != 0 {
		t.Fatalf("summary = %#v", output.Summary)
	}
}

func Test_Run_execution_failure_emits_no_clean_report(t *testing.T) {
	var stdout bytes.Buffer
	var stderr bytes.Buffer

	exitCode := cli.Run([]string{"missing-path"}, &stdout, &stderr)

	if exitCode != cli.ExitFailure || stdout.Len() != 0 || strings.Contains(strings.ToLower(stderr.String()), "clean") {
		t.Fatalf("exit = %d, stdout = %q, stderr = %q", exitCode, stdout.String(), stderr.String())
	}
}
