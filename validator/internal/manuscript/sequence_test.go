package manuscript_test

import (
	"strings"
	"testing"

	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
)

func Test_SequenceProblems_reports_duplicates_gaps_and_unknown_books(t *testing.T) {
	chapters := []manuscript.Chapter{
		{Path: "chapter-00-prologue.md", Number: 0, Story: "Embers"},
		{Path: "chapter-01-a.md", Number: 1, Story: "Embers"},
		{Path: "chapter-03-b.md", Number: 3, Story: "Embers"},
		{Path: "chapter-03-c.md", Number: 3, Story: "Embers"},
		{Path: "chapter-01-other.md", Number: 1, Story: "Unknown"},
	}

	problems := manuscript.SequenceProblems(chapters, []string{"Embers"})

	wantRules := []string{"sequence.duplicate", "sequence.gap", "sequence.unknown-book"}
	if len(problems) != len(wantRules) {
		t.Fatalf("problems = %#v", problems)
	}
	for index, wantRule := range wantRules {
		if problems[index].Rule != wantRule {
			t.Fatalf("problem[%d].Rule = %q, want %q", index, problems[index].Rule, wantRule)
		}
	}
	if !strings.Contains(problems[0].Message, "chapter-03-b.md, chapter-03-c.md") {
		t.Fatalf("duplicate message = %q", problems[0].Message)
	}
}

func Test_SequenceProblems_excludes_prologue_zero_from_sequence_findings(t *testing.T) {
	chapters := []manuscript.Chapter{
		{Path: "chapter-00-prologue-a.md", Number: 0, Story: "Embers"},
		{Path: "chapter-00-prologue-b.md", Number: 0, Story: "Embers"},
		{Path: "chapter-02-start.md", Number: 2, Story: "Embers"},
		{Path: "chapter-03-end.md", Number: 3, Story: "Embers"},
	}

	problems := manuscript.SequenceProblems(chapters, []string{"Embers"})

	if len(problems) != 0 {
		t.Fatalf("problems = %#v", problems)
	}
}

func Test_SequenceProblems_is_deterministic_for_unsorted_input(t *testing.T) {
	forward := []manuscript.Chapter{
		{Path: "b.md", Number: 2, Story: "Embers"},
		{Path: "a.md", Number: 2, Story: "Embers"},
		{Path: "d.md", Number: 4, Story: "Embers"},
	}
	reverse := []manuscript.Chapter{forward[2], forward[1], forward[0]}

	first := manuscript.SequenceProblems(forward, []string{"Embers"})
	second := manuscript.SequenceProblems(reverse, []string{"Embers"})

	if len(first) != len(second) {
		t.Fatalf("problem lengths differ: %d != %d", len(first), len(second))
	}
	for index := range first {
		if first[index] != second[index] {
			t.Fatalf("problem[%d] differs: %#v != %#v", index, first[index], second[index])
		}
	}
}

func TestSequenceProblemsLeavesAbsentStoryToFrontMatter(t *testing.T) {
	problems := manuscript.SequenceProblems(
		[]manuscript.Chapter{{Story: "", Number: 1}},
		[]string{"Book One"},
	)
	for _, problem := range problems {
		if problem.Rule == "sequence.unknown-book" {
			t.Fatalf("absent story must not be reported as an unknown book: %+v", problem)
		}
	}
}

func TestSequenceProblemsAlwaysMatchSomeText(t *testing.T) {
	problems := manuscript.SequenceProblems(
		[]manuscript.Chapter{{Story: "Ghost Book", Number: 1}, {Story: "", Number: 2}},
		[]string{"Book One"},
	)
	if len(problems) == 0 {
		t.Fatal("want at least one problem")
	}
	for _, problem := range problems {
		if problem.Matched == "" {
			t.Fatalf("every finding needs matched text or the report is rejected: %+v", problem)
		}
	}
}
