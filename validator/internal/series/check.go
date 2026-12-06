package series

import (
	"fmt"
	"path/filepath"
	"sort"
)

type Problem struct {
	Rule    string
	Path    string
	Line    int
	Matched string
	Message string
}

type Inspection struct {
	Manifest Manifest
	Problems []Problem
	Ready    bool
}

func Inspect(root string) Inspection {
	manifest, err := LoadManifest(root)
	if err != nil {
		return Inspection{Problems: []Problem{{
			Rule: "manifest.malformed", Path: "SERIES.yaml", Line: 1,
			Matched: "SERIES.yaml", Message: err.Error(),
		}}}
	}
	inspection := Inspection{Manifest: manifest, Ready: true}
	for _, reference := range MissingReferences(manifest) {
		inspection.Problems = append(inspection.Problems, Problem{
			Rule: "manifest.missing-path", Path: "SERIES.yaml", Line: reference.Line,
			Matched: reference.Relative,
			Message: fmt.Sprintf("manifest key %s references missing path %s", reference.Key, reference.Relative),
		})
	}
	directories, err := UndeclaredManuscriptDirs(manifest)
	if err != nil {
		inspection.Problems = append(inspection.Problems, Problem{
			Rule: "manifest.malformed", Path: "SERIES.yaml", Line: 1,
			Matched: "SERIES.yaml", Message: err.Error(),
		})
		inspection.Ready = false
		return inspection
	}
	for _, directory := range directories {
		inspection.Problems = append(inspection.Problems, Problem{
			Rule: "manifest.undeclared-manuscript", Path: filepath.ToSlash(directory), Line: 1,
			Matched: directory, Message: fmt.Sprintf("manuscript directory %s is not declared in SERIES.yaml", directory),
		})
	}
	sort.Slice(inspection.Problems, func(i, j int) bool {
		if inspection.Problems[i].Rule == inspection.Problems[j].Rule {
			return inspection.Problems[i].Matched < inspection.Problems[j].Matched
		}
		return inspection.Problems[i].Rule < inspection.Problems[j].Rule
	})
	return inspection
}
