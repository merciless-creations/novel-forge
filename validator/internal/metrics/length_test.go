package metrics_test

import (
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/metrics"
)

func Test_Measure_reports_length_distributions_against_preferred_ranges(t *testing.T) {
	body := "Ash fell. The black smoke crossed the empty yard before dawn.\n\nBoots struck stone."

	result := metrics.Measure("chapter.md", body)

	if result.Sentences.Count != 3 || result.Sentences.TargetMin != 5 || result.Sentences.TargetMax != 15 {
		t.Fatalf("sentence distribution = %#v", result.Sentences)
	}
	if result.Sentences.Below != 2 || result.Sentences.Within != 1 || result.Sentences.Above != 0 {
		t.Fatalf("sentence buckets = %#v", result.Sentences)
	}
	if result.Paragraphs.Count != 2 || result.Paragraphs.TargetMax != 30 {
		t.Fatalf("paragraph distribution = %#v", result.Paragraphs)
	}
}

func Test_Measure_surfaces_far_outliers_with_locations_as_metrics(t *testing.T) {
	long := strings.Repeat("word ", 51) + "."
	body := "Run!\n\n" + long

	result := metrics.Measure("chapter.md", body)

	if len(result.Outliers) != 3 {
		t.Fatalf("outliers = %#v", result.Outliers)
	}
	if result.Outliers[0].Kind != "sentence" || result.Outliers[0].Line != 1 {
		t.Fatalf("first outlier = %#v", result.Outliers[0])
	}
	if result.Outliers[2].Kind != "paragraph" || result.Outliers[2].Line != 3 {
		t.Fatalf("paragraph outlier = %#v", result.Outliers[2])
	}
}
