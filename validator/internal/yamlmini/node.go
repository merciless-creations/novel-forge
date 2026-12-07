package yamlmini

import (
	"fmt"
	"strconv"
	"strings"
)

type Kind uint8

const (
	Scalar Kind = iota + 1
	Mapping
	Sequence
)

type Node struct {
	Kind     Kind
	Value    string
	Line     int
	Mapping  map[string]*Node
	Sequence []*Node
}

func (n *Node) Field(name string) (*Node, bool) {
	if n == nil || n.Kind != Mapping {
		return nil, false
	}
	value, found := n.Mapping[name]
	return value, found
}

func (n *Node) String() (string, error) {
	if n == nil || n.Kind != Scalar {
		return "", fmt.Errorf("line %d: expected scalar", n.line())
	}
	return n.Value, nil
}

func (n *Node) Int() (int, error) {
	value, err := n.String()
	if err != nil {
		return 0, err
	}
	parsed, err := strconv.Atoi(value)
	if err != nil {
		return 0, fmt.Errorf("line %d: expected integer: %w", n.Line, err)
	}
	return parsed, nil
}

func (n *Node) line() int {
	if n == nil {
		return 0
	}
	return n.Line
}

func scalar(raw string, line int) (*Node, error) {
	value := strings.TrimSpace(raw)
	if value == "{}" {
		return &Node{Kind: Mapping, Line: line, Mapping: make(map[string]*Node)}, nil
	}
	if strings.HasPrefix(value, "{") {
		return nil, fmt.Errorf("line %d: flow mappings are not supported", line)
	}
	if strings.HasPrefix(value, "[") {
		return parseFlowSequence(value, line)
	}
	if len(value) >= 2 && ((value[0] == '"' && value[len(value)-1] == '"') || (value[0] == '\'' && value[len(value)-1] == '\'')) {
		if value[0] == '\'' {
			return &Node{Kind: Scalar, Line: line, Value: strings.ReplaceAll(value[1:len(value)-1], "''", "'")}, nil
		}
		unquoted, err := strconv.Unquote(value)
		if err != nil {
			return nil, fmt.Errorf("line %d: invalid quoted scalar: %w", line, err)
		}
		return &Node{Kind: Scalar, Line: line, Value: unquoted}, nil
	}
	if strings.HasPrefix(value, "\"") || strings.HasPrefix(value, "'") || strings.HasSuffix(value, "\"") || strings.HasSuffix(value, "'") {
		return nil, fmt.Errorf("line %d: unterminated quoted scalar", line)
	}
	return &Node{Kind: Scalar, Line: line, Value: value}, nil
}
