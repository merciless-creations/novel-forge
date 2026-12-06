package validate_test

import (
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
	"github.com/merciless-creations/novel-forge/validator/internal/validate"
)

func Test_Run_validates_series_through_real_file_surface(t *testing.T) {
	root, err := filepath.Abs("../series/testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	findings, err := validate.Run(root, validate.Config{WordCountTolerance: 0}, registry)

	if err != nil {
		t.Fatalf("Run(): %v", err)
	}
	if len(findings) != 1 || findings[0].Rule != "manifest.undeclared-manuscript" {
		t.Fatalf("findings = %#v", findings)
	}
}

func Test_Run_is_byte_order_deterministic_at_finding_boundary(t *testing.T) {
	root, err := filepath.Abs("../series/testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	registry, err := rules.Builtin()
	if err != nil {
		t.Fatalf("rule table: %v", err)
	}

	first, err := validate.Run(root, validate.Config{}, registry)
	if err != nil {
		t.Fatalf("first Run(): %v", err)
	}
	second, err := validate.Run(root, validate.Config{}, registry)
	if err != nil {
		t.Fatalf("second Run(): %v", err)
	}

	if len(first) != len(second) {
		t.Fatalf("finding lengths differ: %d != %d", len(first), len(second))
	}
	for index := range first {
		if first[index] != second[index] {
			t.Fatalf("finding[%d] differs: %#v != %#v", index, first[index], second[index])
		}
	}
}
