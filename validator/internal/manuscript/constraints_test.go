package manuscript_test

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
)

func Test_LoadFrontMatterConstraints_accepts_flow_valid_values(t *testing.T) {
	path := filepath.Join(t.TempDir(), "locks.yaml")
	data := []byte("front_matter_rules:\n  - field: status\n    valid_values: [imported, accepted]\n")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatalf("write constraints: %v", err)
	}

	constraints, err := manuscript.LoadFrontMatterConstraints(path)

	if err != nil {
		t.Fatalf("LoadFrontMatterConstraints(): %v", err)
	}
	want := map[string][]string{"status": {"accepted", "imported"}}
	if !reflect.DeepEqual(constraints, want) {
		t.Fatalf("constraints = %#v, want %#v", constraints, want)
	}
}

func Test_LoadFrontMatterConstraints_reports_valid_values_type_at_source_line(t *testing.T) {
	path := filepath.Join(t.TempDir(), "locks.yaml")
	data := []byte("front_matter_rules:\n  - field: status\n    valid_values: imported\n")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatalf("write constraints: %v", err)
	}

	_, err := manuscript.LoadFrontMatterConstraints(path)

	if err == nil || !strings.Contains(err.Error(), "valid_values") || !strings.Contains(err.Error(), "line 3") {
		t.Fatalf("error = %v, want valid_values type error at line 3", err)
	}
}
