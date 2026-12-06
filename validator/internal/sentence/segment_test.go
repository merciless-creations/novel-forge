package sentence_test

import (
	"encoding/json"
	"os"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/sentence"
)

type fixture struct {
	Name      string   `json:"name"`
	Text      string   `json:"text"`
	Sentences []string `json:"sentences"`
}

func Test_SegmentText_matches_fiction_hard_case_boundaries(t *testing.T) {
	data, err := os.ReadFile("testdata/hard_cases.json")
	if err != nil {
		t.Fatalf("read fixtures: %v", err)
	}
	var fixtures []fixture
	if err := json.Unmarshal(data, &fixtures); err != nil {
		t.Fatalf("decode fixtures: %v", err)
	}
	correct := 0
	total := 0
	for _, test := range fixtures {
		t.Run(test.Name, func(t *testing.T) {
			segments := sentence.SegmentText(test.Text)
			if len(segments) != len(test.Sentences) {
				t.Fatalf("segments = %#v, want %#v", segments, test.Sentences)
			}
			for index, want := range test.Sentences {
				total++
				if segments[index].Text == want {
					correct++
					continue
				}
				t.Fatalf("segment[%d] = %q, want %q", index, segments[index].Text, want)
			}
		})
	}
	measured := float64(correct) / float64(total)
	if measured != sentence.FixtureAccuracy {
		t.Fatalf("fixture accuracy = %.4f, recorded %.4f", measured, sentence.FixtureAccuracy)
	}
}

func Test_Partition_marks_dialogue_narration_and_unclosed_scope(t *testing.T) {
	passages := sentence.Partition("Ash fell. \"Run!\" Smoke rose. \"Unclosed")
	want := []sentence.Scope{
		sentence.ScopeNarration, sentence.ScopeNarration, sentence.ScopeDialogue,
		sentence.ScopeDialogue, sentence.ScopeNarration, sentence.ScopeNarration,
		sentence.ScopeUncertain,
	}
	if len(passages) != len(want) {
		t.Fatalf("passages = %#v", passages)
	}
	for index, scope := range want {
		if passages[index].Scope != scope {
			t.Fatalf("passage[%d].Scope = %q, want %q", index, passages[index].Scope, scope)
		}
	}
}
