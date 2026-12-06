package manuscript

import (
	"fmt"
	"sort"
	"strings"
)

func SequenceProblems(chapters []Chapter, declaredBooks []string) []Problem {
	knownBooks := make(map[string]bool, len(declaredBooks))
	for _, title := range declaredBooks {
		knownBooks[title] = true
	}
	byStory := make(map[string][]Chapter)
	problems := make([]Problem, 0)
	for _, chapter := range chapters {
		if chapter.Story == "" {
			continue
		}
		if !knownBooks[chapter.Story] {
			problems = append(problems, Problem{
				Rule: "sequence.unknown-book", Line: 1, Column: 1, Matched: chapter.Story,
				Message: fmt.Sprintf("front matter story %q is not declared in SERIES.yaml", chapter.Story),
			})
			continue
		}
		if chapter.Number > 0 {
			byStory[chapter.Story] = append(byStory[chapter.Story], chapter)
		}
	}
	stories := make([]string, 0, len(byStory))
	for story := range byStory {
		stories = append(stories, story)
	}
	sort.Strings(stories)
	for _, story := range stories {
		problems = append(problems, sequenceProblemsForBook(story, byStory[story])...)
	}
	sort.SliceStable(problems, func(i, j int) bool {
		if problems[i].Rule == problems[j].Rule {
			return problems[i].Message < problems[j].Message
		}
		return problems[i].Rule < problems[j].Rule
	})
	return problems
}

func sequenceProblemsForBook(story string, chapters []Chapter) []Problem {
	pathsByNumber := make(map[int][]string)
	for _, chapter := range chapters {
		pathsByNumber[chapter.Number] = append(pathsByNumber[chapter.Number], chapter.Path)
	}
	numbers := make([]int, 0, len(pathsByNumber))
	for number := range pathsByNumber {
		numbers = append(numbers, number)
	}
	sort.Ints(numbers)
	problems := make([]Problem, 0)
	for _, number := range numbers {
		paths := pathsByNumber[number]
		sort.Strings(paths)
		if len(paths) > 1 {
			problems = append(problems, Problem{
				Rule: "sequence.duplicate", Line: 1, Column: 1, Matched: fmt.Sprintf("%d", number),
				Message: fmt.Sprintf("book %q has duplicate chapter %d in paths: %s", story, number, strings.Join(paths, ", ")),
			})
		}
	}
	if len(numbers) < 2 {
		return problems
	}
	present := make(map[int]bool, len(numbers))
	for _, number := range numbers {
		present[number] = true
	}
	for number := numbers[0]; number < numbers[len(numbers)-1]; number++ {
		if !present[number] {
			problems = append(problems, Problem{
				Rule: "sequence.gap", Line: 1, Column: 1, Matched: fmt.Sprintf("%d", number),
				Message: fmt.Sprintf("book %q is missing chapter %d within drafted range %d-%d", story, number, numbers[0], numbers[len(numbers)-1]),
			})
		}
	}
	return problems
}
