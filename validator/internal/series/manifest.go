package series

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/yamlmini"
)

type Reference struct {
	Key      string
	Relative string
	Absolute string
	Line     int
}

type Book struct {
	Number     int
	Title      string
	Path       string
	Outline    string
	Manuscript string
}

// UsesParts derives the series convention from the documented <part>/<book>
// path instead of adding a second manifest setting that could disagree.
func (b Book) UsesParts() bool {
	return len(strings.FieldsFunc(b.Path, func(r rune) bool { return r == '/' || r == '\\' })) > 1
}

type Manifest struct {
	Root       string
	SeriesName string
	References []Reference
	Books      []Book
}

func LoadManifest(root string) (Manifest, error) {
	path := filepath.Join(root, "SERIES.yaml")
	data, err := os.ReadFile(path)
	if err != nil {
		return Manifest{}, fmt.Errorf("read manifest: %w", err)
	}
	document, err := yamlmini.Parse(data)
	if err != nil {
		return Manifest{}, fmt.Errorf("parse manifest: %w", err)
	}
	manifest := Manifest{Root: root}
	seriesNode, found := document.Field("series")
	if !found {
		return Manifest{}, fmt.Errorf("parse manifest: missing series mapping")
	}
	nameNode, found := seriesNode.Field("name")
	if !found {
		return Manifest{}, fmt.Errorf("parse manifest: missing series.name")
	}
	manifest.SeriesName, err = nameNode.String()
	if err != nil {
		return Manifest{}, fmt.Errorf("parse manifest series.name: %w", err)
	}
	if err := manifest.addMappingReferences(document, "canon", root); err != nil {
		return Manifest{}, err
	}
	if err := manifest.addMappingReferences(document, "lore", root); err != nil {
		return Manifest{}, err
	}
	if style, found := document.Field("style"); found && style.Kind == yamlmini.Scalar && style.Value != "null" && style.Value != "" {
		if err := manifest.addReference("style", style.Value, root, style.Line); err != nil {
			return Manifest{}, err
		}
	}
	if err := manifest.parseBooks(document); err != nil {
		return Manifest{}, err
	}
	sort.Slice(manifest.References, func(i, j int) bool { return manifest.References[i].Key < manifest.References[j].Key })
	return manifest, nil
}

func (m *Manifest) addMappingReferences(document *yamlmini.Node, field, base string) error {
	node, found := document.Field(field)
	if !found {
		return nil
	}
	if node.Kind != yamlmini.Mapping {
		return fmt.Errorf("parse manifest: %s must be a mapping", field)
	}
	keys := make([]string, 0, len(node.Mapping))
	for key := range node.Mapping {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	for _, key := range keys {
		child := node.Mapping[key]
		value, err := child.String()
		if err != nil {
			return fmt.Errorf("parse manifest %s.%s: %w", field, key, err)
		}
		if err := m.addReference(field+"."+key, value, base, child.Line); err != nil {
			return err
		}
	}
	return nil
}

func (m *Manifest) parseBooks(document *yamlmini.Node) error {
	node, found := document.Field("books")
	if !found || node.Kind != yamlmini.Sequence {
		return fmt.Errorf("parse manifest: books must be a sequence")
	}
	for index, item := range node.Sequence {
		book, err := parseBook(item)
		if err != nil {
			return fmt.Errorf("parse manifest books[%d]: %w", index, err)
		}
		m.Books = append(m.Books, book)
		if err := validateManifestRelative(book.Path); err != nil {
			return fmt.Errorf("manifest entry books[%d].path %q: %w", index, book.Path, err)
		}
		if err := validateManifestRelative(book.Manuscript); err != nil {
			return fmt.Errorf("manifest entry books[%d].manuscript %q: %w", index, book.Manuscript, err)
		}
		if book.Outline != "" && book.Outline != "null" {
			if err := validateManifestRelative(book.Outline); err != nil {
				return fmt.Errorf("manifest entry books[%d].outline %q: %w", index, book.Outline, err)
			}
			if err := m.addReference(fmt.Sprintf("books[%d].outline", index), filepath.ToSlash(filepath.Join(book.Path, book.Outline)), m.Root, item.Line); err != nil {
				return err
			}
		}
		if err := m.addReference(fmt.Sprintf("books[%d].manuscript", index), filepath.ToSlash(filepath.Join(book.Path, book.Manuscript)), m.Root, item.Line); err != nil {
			return err
		}
	}
	return nil
}

func parseBook(node *yamlmini.Node) (Book, error) {
	if node.Kind != yamlmini.Mapping {
		return Book{}, fmt.Errorf("book entry must be a mapping")
	}
	numberNode, numberFound := node.Field("number")
	titleNode, titleFound := node.Field("title")
	pathNode, pathFound := node.Field("path")
	manuscriptNode, manuscriptFound := node.Field("manuscript")
	if !numberFound || !titleFound || !pathFound || !manuscriptFound {
		return Book{}, fmt.Errorf("book requires number, title, path, and manuscript")
	}
	number, err := numberNode.Int()
	if err != nil {
		return Book{}, err
	}
	title, err := titleNode.String()
	if err != nil {
		return Book{}, err
	}
	bookPath, err := pathNode.String()
	if err != nil {
		return Book{}, err
	}
	manuscript, err := manuscriptNode.String()
	if err != nil {
		return Book{}, err
	}
	book := Book{Number: number, Title: title, Path: bookPath, Manuscript: manuscript}
	if outline, found := node.Field("outline"); found && outline.Kind == yamlmini.Scalar {
		book.Outline = outline.Value
	}
	return book, nil
}

func (m *Manifest) addReference(key, relative, base string, line int) error {
	absolute, err := resolveManifestPath(base, relative)
	if err != nil {
		return fmt.Errorf("manifest entry %s %q: %w", key, relative, err)
	}
	m.References = append(m.References, Reference{
		Key: key, Relative: filepath.ToSlash(filepath.Clean(relative)),
		Absolute: absolute, Line: line,
	})
	return nil
}

func resolveManifestPath(root, relative string) (string, error) {
	if err := validateManifestRelative(relative); err != nil {
		return "", err
	}
	absoluteRoot, err := filepath.Abs(root)
	if err != nil {
		return "", fmt.Errorf("resolve series root: %w", err)
	}
	candidate := filepath.Clean(filepath.Join(absoluteRoot, filepath.FromSlash(relative)))
	if !pathContainedBy(absoluteRoot, candidate) {
		return "", fmt.Errorf("path escapes series root")
	}
	resolvedRoot, err := filepath.EvalSymlinks(absoluteRoot)
	if err != nil {
		return "", fmt.Errorf("resolve series root links: %w", err)
	}
	resolvedCandidate, err := resolveExistingManifestPrefix(absoluteRoot, candidate)
	if err != nil {
		return "", err
	}
	if !pathContainedBy(resolvedRoot, resolvedCandidate) {
		return "", fmt.Errorf("path escapes series root through a symbolic link")
	}
	return candidate, nil
}

func validateManifestRelative(relative string) error {
	local := filepath.FromSlash(relative)
	if filepath.IsAbs(local) {
		return fmt.Errorf("absolute paths are not allowed")
	}
	for _, component := range strings.FieldsFunc(relative, func(r rune) bool { return r == '/' || r == '\\' }) {
		if component == ".." {
			return fmt.Errorf("parent traversal is not allowed")
		}
	}
	return nil
}

func resolveExistingManifestPrefix(root, candidate string) (string, error) {
	relative, err := filepath.Rel(root, candidate)
	if err != nil {
		return "", fmt.Errorf("resolve manifest path: %w", err)
	}
	current := root
	parts := strings.Split(relative, string(filepath.Separator))
	for index, part := range parts {
		next := filepath.Join(current, part)
		if _, err := os.Lstat(next); err != nil {
			if !os.IsNotExist(err) {
				return "", fmt.Errorf("inspect manifest path: %w", err)
			}
			resolved, resolveErr := filepath.EvalSymlinks(current)
			if resolveErr != nil {
				return "", fmt.Errorf("resolve manifest path links: %w", resolveErr)
			}
			return filepath.Join(append([]string{resolved}, parts[index:]...)...), nil
		}
		current = next
	}
	resolved, err := filepath.EvalSymlinks(candidate)
	if err != nil {
		return "", fmt.Errorf("resolve manifest path links: %w", err)
	}
	return resolved, nil
}

func pathContainedBy(root, candidate string) bool {
	relative, err := filepath.Rel(root, candidate)
	if err != nil || filepath.IsAbs(relative) || relative == ".." {
		return false
	}
	return !strings.HasPrefix(relative, ".."+string(filepath.Separator))
}
