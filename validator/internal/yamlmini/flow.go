package yamlmini

import (
	"fmt"
	"strings"
)

func parseFlowSequence(raw string, line int) (*Node, error) {
	value := strings.TrimSpace(raw)
	if len(value) < 2 || value[len(value)-1] != ']' {
		return nil, fmt.Errorf("line %d: unterminated flow sequence", line)
	}
	body := value[1 : len(value)-1]
	if strings.TrimSpace(body) == "" {
		return &Node{Kind: Sequence, Line: line}, nil
	}

	items, err := splitFlowSequence(body, line)
	if err != nil {
		return nil, err
	}
	node := &Node{Kind: Sequence, Line: line, Sequence: make([]*Node, 0, len(items))}
	for _, item := range items {
		child, err := scalar(item, line)
		if err != nil {
			return nil, err
		}
		node.Sequence = append(node.Sequence, child)
	}
	return node, nil
}

func splitFlowSequence(body string, line int) ([]string, error) {
	items := make([]string, 0)
	start := 0
	var quote byte
	// Quote state keeps commas and collection delimiters inside scalars literal.
	for index := 0; index < len(body); index++ {
		character := body[index]
		if quote != 0 {
			if quote == '"' && character == '\\' {
				if index+1 < len(body) {
					index++
				}
				continue
			}
			if quote == '\'' && character == '\'' && index+1 < len(body) && body[index+1] == '\'' {
				index++
				continue
			}
			if character == quote {
				quote = 0
			}
			continue
		}
		switch character {
		case '"', '\'':
			quote = character
		case '[', ']', '{', '}':
			return nil, fmt.Errorf("line %d: nested flow collections are not supported", line)
		case ',':
			item, err := flowItem(body[start:index], line)
			if err != nil {
				return nil, err
			}
			items = append(items, item)
			start = index + 1
		}
	}
	if quote != 0 {
		return nil, fmt.Errorf("line %d: unterminated quoted scalar", line)
	}
	item, err := flowItem(body[start:], line)
	if err != nil {
		return nil, err
	}
	return append(items, item), nil
}

func flowItem(raw string, line int) (string, error) {
	item := strings.TrimSpace(raw)
	if item == "" {
		return "", fmt.Errorf("line %d: empty flow sequence item", line)
	}
	return item, nil
}
