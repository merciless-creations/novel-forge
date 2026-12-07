package yamlmini

import (
	"fmt"
	"strings"
)

type sourceLine struct {
	number int
	indent int
	text   string
}

func Parse(data []byte) (*Node, error) {
	lines, err := prepareLines(string(data))
	if err != nil {
		return nil, err
	}
	if len(lines) == 0 {
		return nil, fmt.Errorf("line 1: empty YAML document")
	}
	if lines[0].indent != 0 {
		return nil, fmt.Errorf("line %d: document starts with indentation", lines[0].number)
	}
	node, next, err := parseBlock(lines, 0, 0)
	if err != nil {
		return nil, err
	}
	if next != len(lines) {
		return nil, fmt.Errorf("line %d: unexpected indentation", lines[next].number)
	}
	return node, nil
}

func prepareLines(data string) ([]sourceLine, error) {
	rawLines := strings.Split(strings.ReplaceAll(data, "\r\n", "\n"), "\n")
	lines := make([]sourceLine, 0, len(rawLines))
	for index, raw := range rawLines {
		if strings.Contains(raw, "\t") {
			return nil, fmt.Errorf("line %d: tabs are not permitted in YAML indentation", index+1)
		}
		content := stripComment(raw)
		if strings.TrimSpace(content) == "" || strings.TrimSpace(content) == "---" {
			continue
		}
		indent := len(content) - len(strings.TrimLeft(content, " "))
		lines = append(lines, sourceLine{number: index + 1, indent: indent, text: strings.TrimSpace(content)})
	}
	return lines, nil
}

func stripComment(line string) string {
	var quote rune
	for index, character := range line {
		switch {
		case quote == 0 && (character == '\'' || character == '"'):
			quote = character
		case quote == character:
			quote = 0
		case quote == 0 && character == '#':
			return strings.TrimRight(line[:index], " ")
		}
	}
	return strings.TrimRight(line, " ")
}

func parseBlock(lines []sourceLine, start, indent int) (*Node, int, error) {
	if strings.HasPrefix(lines[start].text, "- ") || lines[start].text == "-" {
		return parseSequence(lines, start, indent)
	}
	if strings.HasPrefix(lines[start].text, "{") {
		return nil, start, fmt.Errorf("line %d: flow mappings are not supported", lines[start].number)
	}
	if strings.HasPrefix(lines[start].text, "[") {
		node, err := scalar(lines[start].text, lines[start].number)
		return node, start + 1, err
	}
	return parseMapping(lines, start, indent)
}

func parseMapping(lines []sourceLine, start, indent int) (*Node, int, error) {
	node := &Node{Kind: Mapping, Line: lines[start].number, Mapping: make(map[string]*Node)}
	index := start
	for index < len(lines) && lines[index].indent == indent && !strings.HasPrefix(lines[index].text, "- ") {
		key, rawValue, err := splitField(lines[index])
		if err != nil {
			return nil, index, err
		}
		if _, exists := node.Mapping[key]; exists {
			return nil, index, fmt.Errorf("line %d: duplicate key %q", lines[index].number, key)
		}
		value, next, err := parseValue(lines, index, indent, rawValue)
		if err != nil {
			return nil, index, err
		}
		node.Mapping[key] = value
		index = next
	}
	return node, index, nil
}

func parseSequence(lines []sourceLine, start, indent int) (*Node, int, error) {
	node := &Node{Kind: Sequence, Line: lines[start].number}
	index := start
	for index < len(lines) && lines[index].indent == indent && (strings.HasPrefix(lines[index].text, "- ") || lines[index].text == "-") {
		rest := strings.TrimSpace(strings.TrimPrefix(lines[index].text, "-"))
		if rest == "" {
			if index+1 >= len(lines) || lines[index+1].indent <= indent {
				return nil, index, fmt.Errorf("line %d: empty sequence item", lines[index].number)
			}
			child, next, err := parseBlock(lines, index+1, lines[index+1].indent)
			if err != nil {
				return nil, index, err
			}
			node.Sequence = append(node.Sequence, child)
			index = next
			continue
		}
		if strings.HasPrefix(rest, "{") {
			return nil, index, fmt.Errorf("line %d: flow mappings are not supported", lines[index].number)
		}
		if strings.Contains(rest, ":") {
			item, next, err := parseSequenceMapping(lines, index, indent, rest)
			if err != nil {
				return nil, index, err
			}
			node.Sequence = append(node.Sequence, item)
			index = next
			continue
		}
		value, err := scalar(rest, lines[index].number)
		if err != nil {
			return nil, index, err
		}
		node.Sequence = append(node.Sequence, value)
		index++
	}
	return node, index, nil
}

func parseSequenceMapping(lines []sourceLine, start, indent int, first string) (*Node, int, error) {
	key, rawValue, err := splitText(first, lines[start].number)
	if err != nil {
		return nil, start, err
	}
	value, err := scalar(rawValue, lines[start].number)
	if err != nil {
		return nil, start, err
	}
	node := &Node{Kind: Mapping, Line: lines[start].number, Mapping: map[string]*Node{key: value}}
	index := start + 1
	if index < len(lines) && lines[index].indent > indent {
		continuationIndent := lines[index].indent
		continuation, next, err := parseMapping(lines, index, continuationIndent)
		if err != nil {
			return nil, start, err
		}
		for field, child := range continuation.Mapping {
			if _, exists := node.Mapping[field]; exists {
				return nil, start, fmt.Errorf("line %d: duplicate key %q", child.Line, field)
			}
			node.Mapping[field] = child
		}
		index = next
	}
	return node, index, nil
}

func parseValue(lines []sourceLine, index, indent int, rawValue string) (*Node, int, error) {
	if rawValue == ">" || rawValue == "|" {
		parts := make([]string, 0)
		next := index + 1
		for next < len(lines) && lines[next].indent > indent {
			parts = append(parts, lines[next].text)
			next++
		}
		return &Node{Kind: Scalar, Line: lines[index].number, Value: strings.Join(parts, " ")}, next, nil
	}
	if rawValue != "" {
		value, err := scalar(rawValue, lines[index].number)
		return value, index + 1, err
	}
	if index+1 >= len(lines) || lines[index+1].indent <= indent {
		return &Node{Kind: Mapping, Line: lines[index].number, Mapping: make(map[string]*Node)}, index + 1, nil
	}
	return parseBlock(lines, index+1, lines[index+1].indent)
}

func splitField(line sourceLine) (string, string, error) {
	return splitText(line.text, line.number)
}

func splitText(text string, line int) (string, string, error) {
	colon := strings.Index(text, ":")
	if colon <= 0 {
		return "", "", fmt.Errorf("line %d: expected key: value", line)
	}
	key := strings.TrimSpace(text[:colon])
	if strings.ContainsAny(key, "[]{}") {
		return "", "", fmt.Errorf("line %d: invalid mapping key %q", line, key)
	}
	return key, strings.TrimSpace(text[colon+1:]), nil
}
