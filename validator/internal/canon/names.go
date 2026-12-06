package canon

import (
	"bufio"
	"fmt"
	"os"
	"sort"
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/series"
)

func LoadCharacterNames(manifest series.Manifest) ([]string, bool, error) {
	for _, reference := range manifest.References {
		if reference.Key != "canon.characters" {
			continue
		}
		file, err := os.Open(reference.Absolute)
		if err != nil {
			if os.IsNotExist(err) {
				return nil, false, nil
			}
			return nil, false, fmt.Errorf("open canon character names: %w", err)
		}
		names, scanErr := scanCharacterNames(file)
		closeErr := file.Close()
		if scanErr != nil {
			return nil, false, scanErr
		}
		if closeErr != nil {
			return nil, false, fmt.Errorf("close canon character names: %w", closeErr)
		}
		return names, true, nil
	}
	return nil, false, nil
}

func scanCharacterNames(file *os.File) ([]string, error) {
	names := make(map[string]bool)
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		text := strings.TrimSpace(scanner.Text())
		if strings.HasPrefix(text, "### ") {
			addNameForms(names, strings.TrimSpace(strings.TrimPrefix(text, "### ")))
			continue
		}
		text = strings.TrimSpace(strings.TrimPrefix(text, "-"))
		lower := strings.ToLower(text)
		for _, label := range []string{"aliases", "titles"} {
			marker := "**" + label + ":**"
			if !strings.HasPrefix(lower, marker) {
				continue
			}
			for _, value := range strings.Split(strings.TrimSpace(text[len(marker):]), ",") {
				addNameForms(names, strings.TrimSpace(value))
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, fmt.Errorf("scan canon character names: %w", err)
	}
	result := make([]string, 0, len(names))
	for name := range names {
		result = append(result, name)
	}
	sort.Slice(result, func(i, j int) bool {
		if len(result[i]) != len(result[j]) {
			return len(result[i]) > len(result[j])
		}
		return result[i] < result[j]
	})
	return result, nil
}

func addNameForms(names map[string]bool, value string) {
	if value == "" || value == "Characters Appearing Across Multiple Books" {
		return
	}
	names[value] = true
	for _, part := range strings.Fields(value) {
		names[strings.Trim(part, ".")] = true
	}
}
