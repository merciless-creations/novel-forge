package series_test

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/series"
)

func Test_LocateRoot_resolves_from_series_book_and_file(t *testing.T) {
	root, err := filepath.Abs("testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	tests := []struct {
		name  string
		input string
	}{
		{"series", root},
		{"book", filepath.Join(root, "part-one", "1-embers")},
		{"file", filepath.Join(root, "part-one", "1-embers", "manuscript", "chapter-01-arrival.md")},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			found, findErr := series.LocateRoot(test.input)
			if findErr != nil {
				t.Fatalf("LocateRoot(): %v", findErr)
			}
			if found != root {
				t.Fatalf("root = %q, want %q", found, root)
			}
		})
	}
}

func Test_LoadManifest_resolves_declared_paths_and_books(t *testing.T) {
	root, err := filepath.Abs("testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}

	manifest, err := series.LoadManifest(root)
	if err != nil {
		t.Fatalf("LoadManifest(): %v", err)
	}

	if manifest.SeriesName != "Ashfall" || len(manifest.Books) != 1 || len(manifest.References) != 6 {
		t.Fatalf("manifest = %#v", manifest)
	}
	if missing := series.MissingReferences(manifest); len(missing) != 0 {
		t.Fatalf("missing references = %#v", missing)
	}
}

func Test_LoadManifest_confines_declared_paths_to_series_root(t *testing.T) {
	tests := []struct {
		name      string
		reference func(root, outside string) string
		prepare   func(t *testing.T, root, outside string)
		wantError bool
	}{
		{
			name:      "parent traversal",
			reference: func(_, _ string) string { return "../outside.md" },
			wantError: true,
		},
		{
			name:      "absolute path",
			reference: func(_, outside string) string { return filepath.Join(outside, "secret.md") },
			wantError: true,
		},
		{
			name:      "symbolic link escaping root",
			reference: func(_, _ string) string { return "escape/secret.md" },
			prepare: func(t *testing.T, root, outside string) {
				t.Helper()
				if err := os.Symlink(outside, filepath.Join(root, "escape")); err != nil {
					t.Skipf("create symbolic link: %v", err)
				}
			},
			wantError: true,
		},
		{
			name:      "nested path",
			reference: func(_, _ string) string { return "canon/people/characters.md" },
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			root := t.TempDir()
			outside := t.TempDir()
			if test.prepare != nil {
				test.prepare(t, root, outside)
			}
			reference := test.reference(root, outside)
			manifest := fmt.Sprintf("series:\n  name: Paths\ncanon:\n  characters: %s\nbooks:\n  - number: 1\n    title: Book\n    path: book\n    manuscript: manuscript\n", strconv.Quote(reference))
			if err := os.WriteFile(filepath.Join(root, "SERIES.yaml"), []byte(manifest), 0o600); err != nil {
				t.Fatalf("write manifest: %v", err)
			}

			loaded, err := series.LoadManifest(root)

			if test.wantError {
				if err == nil {
					t.Fatalf("LoadManifest() succeeded for %q", reference)
				}
				if !strings.Contains(err.Error(), "canon.characters") || !strings.Contains(err.Error(), reference) {
					t.Fatalf("error %q does not name canon.characters entry %q", err, reference)
				}
				return
			}
			if err != nil {
				t.Fatalf("LoadManifest(): %v", err)
			}
			if loaded.References[1].Absolute != filepath.Join(root, filepath.FromSlash(reference)) {
				t.Fatalf("nested reference = %q", loaded.References[1].Absolute)
			}
		})
	}
}

func Test_UndeclaredManuscriptDirs_reports_only_unlisted_directories(t *testing.T) {
	root, err := filepath.Abs("testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	manifest, err := series.LoadManifest(root)
	if err != nil {
		t.Fatalf("LoadManifest(): %v", err)
	}

	directories, err := series.UndeclaredManuscriptDirs(manifest)
	if err != nil {
		t.Fatalf("UndeclaredManuscriptDirs(): %v", err)
	}

	if len(directories) != 1 || directories[0] != "part-one/undeclared/manuscript" {
		t.Fatalf("directories = %#v", directories)
	}
}

func Test_ManuscriptFiles_supports_file_book_and_series_invocation(t *testing.T) {
	root, err := filepath.Abs("testdata/valid-series")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	manifest, err := series.LoadManifest(root)
	if err != nil {
		t.Fatalf("LoadManifest(): %v", err)
	}
	chapter := filepath.Join(root, "part-one", "1-embers", "manuscript", "chapter-01-arrival.md")
	tests := []struct {
		name  string
		input string
	}{
		{"file", chapter},
		{"book", filepath.Join(root, "part-one", "1-embers")},
		{"series", root},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			files, listErr := series.ManuscriptFiles(test.input, manifest)
			if listErr != nil {
				t.Fatalf("ManuscriptFiles(): %v", listErr)
			}
			if len(files) != 1 || files[0] != chapter {
				t.Fatalf("files = %#v", files)
			}
		})
	}
}

func Test_LoadManifest_rejects_malformed_yaml_before_series_checks(t *testing.T) {
	fixture, err := os.ReadFile("testdata/malformed-series/SERIES.yaml.txt")
	if err != nil {
		t.Fatalf("read malformed fixture: %v", err)
	}
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "SERIES.yaml"), fixture, 0o600); err != nil {
		t.Fatalf("write malformed manifest: %v", err)
	}

	_, err = series.LoadManifest(root)

	if err == nil {
		t.Fatal("LoadManifest() succeeded for malformed YAML")
	}
}

func Test_Inspect_reports_missing_paths_and_undeclared_manuscripts(t *testing.T) {
	tests := []struct {
		name      string
		fixture   string
		wantReady bool
		wantRules []string
	}{
		{"missing paths", "testdata/missing-series", true, []string{"manifest.missing-path", "manifest.missing-path"}},
		{"undeclared manuscript", "testdata/valid-series", true, []string{"manifest.undeclared-manuscript"}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			root, err := filepath.Abs(test.fixture)
			if err != nil {
				t.Fatalf("fixture root: %v", err)
			}

			inspection := series.Inspect(root)

			if inspection.Ready != test.wantReady {
				t.Fatalf("Ready = %v, want %v", inspection.Ready, test.wantReady)
			}
			if len(inspection.Problems) != len(test.wantRules) {
				t.Fatalf("problems = %#v", inspection.Problems)
			}
			for index, wantRule := range test.wantRules {
				if inspection.Problems[index].Rule != wantRule {
					t.Fatalf("problem[%d].Rule = %q, want %q", index, inspection.Problems[index].Rule, wantRule)
				}
			}
		})
	}
}

func Test_Inspect_stops_series_checks_when_manifest_is_malformed(t *testing.T) {
	fixture, err := os.ReadFile("testdata/malformed-series/SERIES.yaml.txt")
	if err != nil {
		t.Fatalf("read malformed fixture: %v", err)
	}
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "SERIES.yaml"), fixture, 0o600); err != nil {
		t.Fatalf("write malformed manifest: %v", err)
	}

	inspection := series.Inspect(root)

	if inspection.Ready || len(inspection.Problems) != 1 || inspection.Problems[0].Rule != "manifest.malformed" {
		t.Fatalf("inspection = %#v", inspection)
	}
}

func TestUndeclaredManuscriptDirsIgnoresForgeScratch(t *testing.T) {
	root := t.TempDir()
	for _, dir := range []string{
		"book/manuscript",
		".forge/staging/artefacts/job-7/book/manuscript",
		".forge/transactions/abc/validate/book/manuscript",
		".git/book/manuscript",
		"strays/manuscript",
	} {
		if err := os.MkdirAll(filepath.Join(root, dir), 0o755); err != nil {
			t.Fatalf("create %s: %v", dir, err)
		}
	}

	found, err := series.UndeclaredManuscriptDirs(series.Manifest{
		Root:  root,
		Books: []series.Book{{Path: "book", Manuscript: "manuscript/"}},
	})
	if err != nil {
		t.Fatalf("scan: %v", err)
	}
	if len(found) != 1 || found[0] != "strays/manuscript" {
		t.Fatalf("want only strays/manuscript, got %v", found)
	}
}
