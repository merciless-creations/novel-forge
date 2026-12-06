package series

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"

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
		manifest.addReference("style", style.Value, root, style.Line)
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
		m.addReference(field+"."+key, value, base, child.Line)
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
		if book.Outline != "" && book.Outline != "null" {
			m.addReference(fmt.Sprintf("books[%d].outline", index), filepath.ToSlash(filepath.Join(book.Path, book.Outline)), m.Root, item.Line)
		}
		m.addReference(fmt.Sprintf("books[%d].manuscript", index), filepath.ToSlash(filepath.Join(book.Path, book.Manuscript)), m.Root, item.Line)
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

func (m *Manifest) addReference(key, relative, base string, line int) {
	m.References = append(m.References, Reference{
		Key: key, Relative: filepath.ToSlash(filepath.Clean(relative)),
		Absolute: filepath.Clean(filepath.Join(base, filepath.FromSlash(relative))), Line: line,
	})
}
