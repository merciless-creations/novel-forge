package yamlmini_test

import (
	"reflect"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/yamlmini"
)

func Test_Parse_flow_sequence_matches_block_sequence(t *testing.T) {
	block, err := yamlmini.Parse([]byte("values:\n  - a\n  - b\n  - c\n"))
	if err != nil {
		t.Fatalf("parse block sequence: %v", err)
	}
	flow, err := yamlmini.Parse([]byte("values: [a, b, c]\n"))
	if err != nil {
		t.Fatalf("parse flow sequence: %v", err)
	}

	if !reflect.DeepEqual(withoutLines(flow), withoutLines(block)) {
		t.Fatalf("flow node = %#v, block node = %#v", flow, block)
	}
}

func Test_Parse_supports_flat_flow_sequence_forms(t *testing.T) {
	tests := []struct {
		name string
		yaml string
		want []string
	}{
		{name: "plain items", yaml: "values: [a, b, c]", want: []string{"a", "b", "c"}},
		{name: "double quoted items", yaml: `values: ["a", "b"]`, want: []string{"a", "b"}},
		{name: "single quoted items", yaml: `values: ['a','b']`, want: []string{"a", "b"}},
		{name: "empty", yaml: "values: []", want: []string{}},
		{name: "single item", yaml: "values: [a]", want: []string{"a"}},
		{name: "quoted delimiters", yaml: `values: ["a,b", "a]b", 'a,b', 'a]b']`, want: []string{"a,b", "a]b", "a,b", "a]b"}},
		{name: "escaped quotes", yaml: `values: ["a\"b", 'it''s']`, want: []string{`a"b`, "it's"}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			document, err := yamlmini.Parse([]byte(test.yaml))
			if err != nil {
				t.Fatalf("Parse(): %v", err)
			}
			values, found := document.Field("values")
			if !found || values.Kind != yamlmini.Sequence {
				t.Fatalf("values = %#v", values)
			}
			got := make([]string, 0, len(values.Sequence))
			for _, item := range values.Sequence {
				value, valueErr := item.String()
				if valueErr != nil {
					t.Fatalf("sequence item: %v", valueErr)
				}
				got = append(got, value)
			}
			if !reflect.DeepEqual(got, test.want) {
				t.Fatalf("values = %#v, want %#v", got, test.want)
			}
		})
	}
}

func Test_Parse_rejects_unsupported_flow_collections_with_location(t *testing.T) {
	tests := []struct {
		name string
		yaml string
		want string
	}{
		{name: "mapping", yaml: "value: {a: 1}", want: "flow mapping"},
		{name: "nested sequence", yaml: "values: [[a], b]", want: "nested flow collection"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			_, err := yamlmini.Parse([]byte(test.yaml))
			if err == nil || !strings.Contains(err.Error(), "line 1") || !strings.Contains(err.Error(), test.want) {
				t.Fatalf("error = %v, want located %q error", err, test.want)
			}
		})
	}
}

func withoutLines(node *yamlmini.Node) *yamlmini.Node {
	if node == nil {
		return nil
	}
	copy := &yamlmini.Node{Kind: node.Kind, Value: node.Value}
	if node.Mapping != nil {
		copy.Mapping = make(map[string]*yamlmini.Node, len(node.Mapping))
		for key, child := range node.Mapping {
			copy.Mapping[key] = withoutLines(child)
		}
	}
	for _, child := range node.Sequence {
		copy.Sequence = append(copy.Sequence, withoutLines(child))
	}
	return copy
}
