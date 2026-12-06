package review

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"sort"

	"github.com/merciless-creations/novel-forge/validator/internal/finding"
)

const BaselineSchemaVersion = 1

type Suppression struct {
	Identifier string `json:"identifier"`
	Reason     string `json:"reason"`
}

type SuppressionFile struct {
	Suppressions []Suppression `json:"suppressions"`
}

type Baseline struct {
	SchemaVersion int      `json:"schema_version"`
	Identifiers   []string `json:"identifiers"`
}

type Status struct {
	Suppressed int
	Baselined  int
	Obsolete   []string
	Invalid    []string
}

func LoadSuppressions(path string) (SuppressionFile, error) {
	var file SuppressionFile
	if err := decodeFile(path, &file); err != nil {
		return SuppressionFile{}, fmt.Errorf("load suppressions: %w", err)
	}
	return file, nil
}

func LoadBaseline(path string) (Baseline, error) {
	var baseline Baseline
	if err := decodeFile(path, &baseline); err != nil {
		return Baseline{}, fmt.Errorf("load baseline: %w", err)
	}
	if baseline.SchemaVersion != BaselineSchemaVersion {
		return Baseline{}, fmt.Errorf("load baseline: unsupported schema version %d", baseline.SchemaVersion)
	}
	return baseline, nil
}

func Apply(findings []finding.Finding, suppressions SuppressionFile, baseline Baseline) ([]finding.Finding, Status) {
	current := make(map[string]bool, len(findings))
	for _, item := range findings {
		current[item.Identifier] = true
	}
	suppressed := make(map[string]bool)
	status := Status{}
	for _, entry := range suppressions.Suppressions {
		if entry.Identifier == "" || entry.Reason == "" {
			status.Invalid = append(status.Invalid, entry.Identifier)
			continue
		}
		if !current[entry.Identifier] {
			status.Obsolete = append(status.Obsolete, entry.Identifier)
			continue
		}
		suppressed[entry.Identifier] = true
	}
	baselined := make(map[string]bool, len(baseline.Identifiers))
	for _, identifier := range baseline.Identifiers {
		baselined[identifier] = true
	}
	filtered := make([]finding.Finding, 0, len(findings))
	for _, item := range findings {
		switch {
		case suppressed[item.Identifier]:
			status.Suppressed++
		case baselined[item.Identifier]:
			status.Baselined++
		default:
			filtered = append(filtered, item)
		}
	}
	sort.Strings(status.Invalid)
	sort.Strings(status.Obsolete)
	return filtered, status
}

func WriteBaseline(path string, findings []finding.Finding) error {
	identifiers := make([]string, len(findings))
	for index, item := range findings {
		identifiers[index] = item.Identifier
	}
	sort.Strings(identifiers)
	data, err := json.MarshalIndent(Baseline{SchemaVersion: BaselineSchemaVersion, Identifiers: identifiers}, "", "  ")
	if err != nil {
		return fmt.Errorf("encode baseline: %w", err)
	}
	data = append(data, '\n')
	if err := os.WriteFile(path, data, 0o644); err != nil {
		return fmt.Errorf("write baseline %s: %w", path, err)
	}
	return nil
}

func decodeFile[T SuppressionFile | Baseline](path string, destination *T) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return fmt.Errorf("read %s: %w", path, err)
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(destination); err != nil {
		return fmt.Errorf("decode %s: %w", path, err)
	}
	if err := decoder.Decode(&struct{}{}); err != io.EOF {
		if err == nil {
			return fmt.Errorf("decode %s: multiple JSON values", path)
		}
		return fmt.Errorf("decode %s: %w", path, err)
	}
	return nil
}
