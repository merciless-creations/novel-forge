package canon

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/series"
	"github.com/merciless-creations/novel-forge/validator/internal/yamlmini"
)

func LoadTerms(manifest series.Manifest) ([]Term, error) {
	terms := make([]Term, 0)
	for _, reference := range manifest.References {
		switch reference.Key {
		case "canon.characters":
			loaded, err := loadCharacterTerms(reference)
			if err != nil {
				return nil, err
			}
			terms = append(terms, loaded...)
		case "canon.locks":
			loaded, err := loadLockTerms(reference)
			if err != nil {
				return nil, err
			}
			terms = append(terms, loaded...)
		}
	}
	sort.Slice(terms, func(i, j int) bool {
		if terms[i].Canonical == terms[j].Canonical {
			return terms[i].Source < terms[j].Source
		}
		return terms[i].Canonical < terms[j].Canonical
	})
	return deduplicate(terms), nil
}

func loadCharacterTerms(reference series.Reference) ([]Term, error) {
	file, err := os.Open(reference.Absolute)
	if err != nil {
		return nil, fmt.Errorf("open canon characters: %w", err)
	}
	defer file.Close()
	terms := make([]Term, 0)
	scanner := bufio.NewScanner(file)
	line := 0
	for scanner.Scan() {
		line++
		text := strings.TrimSpace(scanner.Text())
		if !strings.HasPrefix(text, "### ") {
			continue
		}
		name := strings.TrimSpace(strings.TrimPrefix(text, "### "))
		if name != "" && name != "Characters Appearing Across Multiple Books" {
			terms = append(terms, Term{Canonical: name, Source: filepath.ToSlash(reference.Relative), Line: line})
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, fmt.Errorf("scan canon characters: %w", err)
	}
	return terms, nil
}

func loadLockTerms(reference series.Reference) ([]Term, error) {
	data, err := os.ReadFile(reference.Absolute)
	if err != nil {
		return nil, fmt.Errorf("read canon locks: %w", err)
	}
	document, err := yamlmini.Parse(data)
	if err != nil {
		return nil, fmt.Errorf("parse canon locks: %w", err)
	}
	sections := []string{"canon_terms", "proper_nouns", "locked_terms", "name_disambiguation", "identity_aliases"}
	terms := make([]Term, 0)
	for _, section := range sections {
		node, found := document.Field(section)
		if !found {
			continue
		}
		if node.Kind != yamlmini.Sequence {
			return nil, fmt.Errorf("canon locks section %s must be a sequence", section)
		}
		for index, item := range node.Sequence {
			term, err := parseLockTerm(item, filepath.ToSlash(reference.Relative))
			if err != nil {
				return nil, fmt.Errorf("canon locks %s[%d]: %w", section, index, err)
			}
			terms = append(terms, term)
		}
	}
	return terms, nil
}

func parseLockTerm(node *yamlmini.Node, source string) (Term, error) {
	if node.Kind != yamlmini.Mapping {
		return Term{}, fmt.Errorf("term must be a mapping")
	}
	var canonicalNode *yamlmini.Node
	for _, field := range []string{"canonical", "term", "name"} {
		if value, found := node.Field(field); found {
			canonicalNode = value
			break
		}
	}
	if canonicalNode == nil {
		return Term{}, fmt.Errorf("term requires canonical, term, or name")
	}
	canonical, err := canonicalNode.String()
	if err != nil {
		return Term{}, err
	}
	term := Term{Canonical: canonical, Source: source, Line: canonicalNode.Line}
	for _, field := range []string{"variants", "aliases"} {
		variantsNode, found := node.Field(field)
		if !found {
			continue
		}
		if variantsNode.Kind != yamlmini.Sequence {
			return Term{}, fmt.Errorf("%s must be a sequence", field)
		}
		for _, variantNode := range variantsNode.Sequence {
			variant, err := variantNode.String()
			if err != nil {
				return Term{}, err
			}
			term.Variants = append(term.Variants, variant)
		}
	}
	sort.Strings(term.Variants)
	return term, nil
}

func deduplicate(terms []Term) []Term {
	result := make([]Term, 0, len(terms))
	seen := make(map[string]bool)
	for _, term := range terms {
		key := strings.ToLower(term.Canonical)
		if seen[key] {
			continue
		}
		seen[key] = true
		result = append(result, term)
	}
	return result
}
