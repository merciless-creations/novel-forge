package metrics

import (
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/manuscript"
	"github.com/merciless-creations/novel-forge/validator/internal/sentence"
)

type Distribution struct {
	TargetMin int     `json:"target_min,omitempty"`
	TargetMax int     `json:"target_max"`
	Count     int     `json:"count"`
	Minimum   int     `json:"minimum"`
	Maximum   int     `json:"maximum"`
	Average   float64 `json:"average"`
	Below     int     `json:"below_target"`
	Within    int     `json:"within_target"`
	Above     int     `json:"above_target"`
}

type Outlier struct {
	Kind      string `json:"kind"`
	Line      int    `json:"line"`
	WordCount int    `json:"word_count"`
	Text      string `json:"text"`
}

type Chapter struct {
	Path       string       `json:"path"`
	Sentences  Distribution `json:"sentence_length"`
	Paragraphs Distribution `json:"paragraph_length"`
	Outliers   []Outlier    `json:"outliers"`
}

func Measure(path, body string) Chapter {
	sentenceLengths := make([]int, 0)
	paragraphLengths := make([]int, 0)
	outliers := make([]Outlier, 0)
	for _, segment := range sentence.SegmentText(body) {
		count := manuscript.CountWords(segment.Text)
		sentenceLengths = append(sentenceLengths, count)
		if count < 2 || count > 30 {
			outliers = append(outliers, Outlier{Kind: "sentence", Line: lineAt(body, segment.Start), WordCount: count, Text: segment.Text})
		}
	}
	for _, paragraph := range paragraphs(body) {
		count := manuscript.CountWords(paragraph.text)
		paragraphLengths = append(paragraphLengths, count)
		if count > 50 {
			outliers = append(outliers, Outlier{Kind: "paragraph", Line: lineAt(body, paragraph.start), WordCount: count, Text: paragraph.text})
		}
	}
	return Chapter{
		Path: path, Sentences: summarize(sentenceLengths, 5, 15),
		Paragraphs: summarize(paragraphLengths, 0, 30), Outliers: outliers,
	}
}

type paragraph struct {
	text  string
	start int
}

func paragraphs(body string) []paragraph {
	result := make([]paragraph, 0)
	start := 0
	for start < len(body) {
		for start < len(body) && (body[start] == '\n' || body[start] == '\r') {
			start++
		}
		if start >= len(body) {
			break
		}
		end := strings.Index(body[start:], "\n\n")
		if end < 0 {
			end = len(body)
		} else {
			end += start
		}
		text := strings.TrimSpace(body[start:end])
		if text != "" {
			result = append(result, paragraph{text: text, start: start})
		}
		start = end + 2
	}
	return result
}

func summarize(values []int, targetMin, targetMax int) Distribution {
	result := Distribution{TargetMin: targetMin, TargetMax: targetMax, Count: len(values)}
	if len(values) == 0 {
		return result
	}
	result.Minimum = values[0]
	total := 0
	for _, value := range values {
		total += value
		if value < result.Minimum {
			result.Minimum = value
		}
		if value > result.Maximum {
			result.Maximum = value
		}
		switch {
		case targetMin > 0 && value < targetMin:
			result.Below++
		case value > targetMax:
			result.Above++
		default:
			result.Within++
		}
	}
	result.Average = float64(total) / float64(len(values))
	return result
}

func lineAt(body string, offset int) int {
	return strings.Count(body[:offset], "\n") + 1
}
