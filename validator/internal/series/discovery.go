package series

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
)

func LocateRoot(input string) (string, error) {
	absolute, err := filepath.Abs(input)
	if err != nil {
		return "", fmt.Errorf("resolve input path: %w", err)
	}
	info, err := os.Stat(absolute)
	if err != nil {
		return "", fmt.Errorf("inspect input path: %w", err)
	}
	current := absolute
	if !info.IsDir() {
		current = filepath.Dir(current)
	}
	for {
		manifest := filepath.Join(current, "SERIES.yaml")
		if manifestInfo, statErr := os.Stat(manifest); statErr == nil && !manifestInfo.IsDir() {
			return current, nil
		}
		parent := filepath.Dir(current)
		if parent == current {
			return "", fmt.Errorf("no SERIES.yaml found above %s", input)
		}
		current = parent
	}
}

func MissingReferences(manifest Manifest) []Reference {
	missing := make([]Reference, 0)
	for _, reference := range manifest.References {
		if _, err := os.Stat(reference.Absolute); err != nil && os.IsNotExist(err) {
			missing = append(missing, reference)
		}
	}
	return missing
}

// .forge holds the forge's own staging, transaction and recovery trees, which
// contain copies of manuscript directories. Walking it reports the forge's
// scratch space back to the author as series defects.
func isInternalDir(name string) bool {
	return name == ".forge" || name == ".git"
}

func UndeclaredManuscriptDirs(manifest Manifest) ([]string, error) {
	declared := make(map[string]bool, len(manifest.Books))
	for _, book := range manifest.Books {
		declared[filepath.Clean(filepath.Join(manifest.Root, filepath.FromSlash(book.Path), filepath.FromSlash(book.Manuscript)))] = true
	}
	found := make([]string, 0)
	err := filepath.WalkDir(manifest.Root, func(path string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if entry.IsDir() && isInternalDir(entry.Name()) {
			return fs.SkipDir
		}
		if entry.IsDir() && entry.Name() == "manuscript" && !declared[filepath.Clean(path)] {
			relative, err := filepath.Rel(manifest.Root, path)
			if err != nil {
				return err
			}
			found = append(found, filepath.ToSlash(relative))
		}
		return nil
	})
	if err != nil {
		return nil, fmt.Errorf("scan manuscript directories: %w", err)
	}
	sort.Strings(found)
	return found, nil
}

func ManuscriptFiles(input string, manifest Manifest) ([]string, error) {
	absolute, err := filepath.Abs(input)
	if err != nil {
		return nil, fmt.Errorf("resolve input path: %w", err)
	}
	info, err := os.Stat(absolute)
	if err != nil {
		return nil, fmt.Errorf("inspect input path: %w", err)
	}
	if !info.IsDir() {
		if filepath.Ext(absolute) != ".md" {
			return nil, fmt.Errorf("input file %s is not Markdown", input)
		}
		return []string{absolute}, nil
	}
	files := make([]string, 0)
	err = filepath.WalkDir(absolute, func(path string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if !entry.IsDir() && filepath.Ext(entry.Name()) == ".md" && pathWithinDeclaredManuscript(path, manifest) {
			files = append(files, path)
		}
		return nil
	})
	if err != nil {
		return nil, fmt.Errorf("scan manuscript files: %w", err)
	}
	sort.Strings(files)
	return files, nil
}

func pathWithinDeclaredManuscript(path string, manifest Manifest) bool {
	_, found := BookForManuscript(path, manifest)
	return found
}

func BookForManuscript(path string, manifest Manifest) (Book, bool) {
	cleanPath := filepath.Clean(path)
	for _, book := range manifest.Books {
		directory := filepath.Clean(filepath.Join(manifest.Root, filepath.FromSlash(book.Path), filepath.FromSlash(book.Manuscript)))
		relative, err := filepath.Rel(directory, cleanPath)
		if err == nil && relative != ".." && !filepath.IsAbs(relative) && relative != "." && len(relative) >= 3 && relative[:3] != ".."+string(filepath.Separator) {
			return book, true
		}
	}
	return Book{}, false
}
