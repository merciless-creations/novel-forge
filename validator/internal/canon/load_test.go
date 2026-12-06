package canon_test

import (
	"path/filepath"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/canon"
	"github.com/merciless-creations/novel-forge/validator/internal/series"
)

func Test_LoadTerms_reads_character_names_locked_terms_and_variants(t *testing.T) {
	root, err := filepath.Abs("testdata")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	manifest := series.Manifest{Root: root, References: []series.Reference{
		{Key: "canon.characters", Relative: "canon/characters.md", Absolute: filepath.Join(root, "canon", "characters.md")},
		{Key: "canon.locks", Relative: "canon/locks.yaml", Absolute: filepath.Join(root, "canon", "locks.yaml")},
	}}

	terms, err := canon.LoadTerms(manifest)

	if err != nil {
		t.Fatalf("LoadTerms(): %v", err)
	}
	if len(terms) != 3 {
		t.Fatalf("terms = %#v", terms)
	}
	if terms[2].Canonical != "Skyfire" || len(terms[2].Variants) != 1 || terms[2].Variants[0] != "the Flame" {
		t.Fatalf("Skyfire term = %#v", terms[2])
	}
}

func Test_LoadCharacterNames_reads_names_aliases_and_titles_from_canon(t *testing.T) {
	root, err := filepath.Abs("testdata")
	if err != nil {
		t.Fatalf("fixture root: %v", err)
	}
	manifest := series.Manifest{Root: root, References: []series.Reference{{
		Key: "canon.characters", Relative: "canon/characters.md", Absolute: filepath.Join(root, "canon", "characters.md"),
	}}}

	names, available, err := canon.LoadCharacterNames(manifest)
	if err != nil {
		t.Fatalf("LoadCharacterNames(): %v", err)
	}

	if !available {
		t.Fatal("canon names reported unavailable")
	}
	want := map[string]bool{"Mara Vale": true, "Mara": true, "Vale": true, "Ash": true, "M. Vale": true, "Captain": true}
	for _, name := range names {
		delete(want, name)
	}
	if len(want) != 0 {
		t.Fatalf("missing names = %#v; loaded = %#v", want, names)
	}
}
