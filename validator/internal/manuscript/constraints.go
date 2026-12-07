package manuscript

import (
	"fmt"
	"os"
	"sort"

	"github.com/merciless-creations/novel-forge/validator/internal/yamlmini"
)

func LoadFrontMatterConstraints(path string) (map[string][]string, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read front matter constraints: %w", err)
	}
	document, err := yamlmini.Parse(data)
	if err != nil {
		return nil, fmt.Errorf("parse front matter constraints: %w", err)
	}
	constraints := make(map[string][]string)
	rulesNode, found := document.Field("front_matter_rules")
	if !found {
		return constraints, nil
	}
	if rulesNode.Kind != yamlmini.Sequence {
		return nil, fmt.Errorf("front_matter_rules must be a sequence")
	}
	for index, ruleNode := range rulesNode.Sequence {
		fieldNode, found := ruleNode.Field("field")
		if !found {
			return nil, fmt.Errorf("front_matter_rules[%d] has no field", index)
		}
		field, err := fieldNode.String()
		if err != nil {
			return nil, err
		}
		values, err := constraintValues(ruleNode)
		if err != nil {
			return nil, fmt.Errorf("front_matter_rules[%d]: %w", index, err)
		}
		constraints[field] = values
	}
	return constraints, nil
}

func constraintValues(ruleNode *yamlmini.Node) ([]string, error) {
	if valueNode, found := ruleNode.Field("value"); found {
		value, err := valueNode.String()
		if err != nil {
			return nil, err
		}
		return []string{value}, nil
	}
	validValues, found := ruleNode.Field("valid_values")
	if !found {
		return nil, fmt.Errorf("requires value or valid_values")
	}
	if validValues.Kind != yamlmini.Sequence {
		return nil, fmt.Errorf("line %d: valid_values must be a sequence", validValues.Line)
	}
	values := make([]string, 0, len(validValues.Sequence))
	for _, valueNode := range validValues.Sequence {
		value, err := valueNode.String()
		if err != nil {
			return nil, err
		}
		values = append(values, value)
	}
	sort.Strings(values)
	return values, nil
}
