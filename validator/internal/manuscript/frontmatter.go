package manuscript

import (
	"fmt"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/yamlmini"
)

var chapterFilename = regexp.MustCompile(`^chapter-([0-9]{2})-([a-z0-9]+(?:-[a-z0-9]+)*)\.md$`)

var requiredFields = []string{"title", "chapter", "story", "series", "pov", "word_count", "status"}

type FrontMatterPolicy struct {
	Constraints map[string][]string
	RequirePart bool
}

func Parse(path string, data []byte, policy FrontMatterPolicy) (Chapter, []Problem) {
	chapter := Chapter{Path: path}
	frontMatter, body, bodyLine, err := splitFrontMatter(data)
	if err != nil {
		return chapter, []Problem{{Rule: "frontmatter.malformed", Line: 1, Column: 1, Matched: filepath.Base(path), Message: err.Error()}}
	}
	chapter.Body = body
	chapter.BodyLine = bodyLine
	document, err := yamlmini.Parse(frontMatter)
	if err != nil {
		line := yamlErrorLine(err) + 1
		return chapter, []Problem{{Rule: "frontmatter.malformed", Line: line, Column: 1, Matched: filepath.Base(path), Message: err.Error()}}
	}
	problems := validateFields(document, policy)
	assignChapterFields(&chapter, document)
	problems = append(problems, validateFilename(path, chapter, document)...)
	sort.SliceStable(problems, func(i, j int) bool {
		if problems[i].Line == problems[j].Line {
			return problems[i].Rule < problems[j].Rule
		}
		return problems[i].Line < problems[j].Line
	})
	return chapter, problems
}

func splitFrontMatter(data []byte) ([]byte, string, int, error) {
	normalized := strings.ReplaceAll(string(data), "\r\n", "\n")
	lines := strings.Split(normalized, "\n")
	if len(lines) == 0 || lines[0] != "---" {
		return nil, "", 0, fmt.Errorf("front matter must begin with ---")
	}
	for index := 1; index < len(lines); index++ {
		if lines[index] == "---" {
			return []byte(strings.Join(lines[1:index], "\n")), strings.Join(lines[index+1:], "\n"), index + 2, nil
		}
	}
	return nil, "", 0, fmt.Errorf("front matter has no closing --- delimiter")
}

func validateFields(document *yamlmini.Node, policy FrontMatterPolicy) []Problem {
	problems := make([]Problem, 0)
	for _, field := range requiredFields {
		if _, found := document.Field(field); !found {
			problems = append(problems, Problem{
				Rule: "frontmatter.required", Line: 1, Column: 1, Matched: field,
				Message: fmt.Sprintf("required front matter field %q is absent", field),
			})
		}
	}
	if _, found := document.Field("part"); policy.RequirePart && !found {
		problems = append(problems, Problem{
			Rule: "frontmatter.required", Line: 1, Column: 1, Matched: "part",
			Message: "required front matter field \"part\" is absent",
		})
	}
	fields := make([]string, 0, len(policy.Constraints))
	for field := range policy.Constraints {
		fields = append(fields, field)
	}
	sort.Strings(fields)
	for _, field := range fields {
		valueNode, found := document.Field(field)
		if !found || valueNode.Kind != yamlmini.Scalar {
			continue
		}
		if !contains(policy.Constraints[field], valueNode.Value) {
			problems = append(problems, Problem{
				Rule: "frontmatter.enum", Line: valueNode.Line + 1, Column: 1, Matched: valueNode.Value,
				Message: fmt.Sprintf("front matter field %q must be one of: %s", field, strings.Join(policy.Constraints[field], ", ")),
			})
		}
	}
	return problems
}

func assignChapterFields(chapter *Chapter, document *yamlmini.Node) {
	chapter.Title = scalarField(document, "title")
	chapter.Story = scalarField(document, "story")
	chapter.Series = scalarField(document, "series")
	chapter.Part = scalarField(document, "part")
	chapter.POV = scalarField(document, "pov")
	chapter.Status = scalarField(document, "status")
	if node, found := document.Field("chapter"); found {
		if number, err := node.Int(); err == nil {
			chapter.Number = number
		}
	}
	if node, found := document.Field("word_count"); found {
		if count, err := node.Int(); err == nil {
			chapter.DeclaredWordCount = count
			chapter.HasWordCount = true
		}
	}
}

func validateFilename(path string, chapter Chapter, document *yamlmini.Node) []Problem {
	name := filepath.Base(path)
	matches := chapterFilename.FindStringSubmatch(name)
	if matches == nil {
		return []Problem{{
			Rule: "chapter.filename", Line: 1, Column: 1, Matched: name,
			Message: "expected filename pattern chapter-NN-slug.md",
		}}
	}
	filenameNumber, err := strconv.Atoi(matches[1])
	if err != nil {
		return nil
	}
	node, found := document.Field("chapter")
	if !found || node.Kind != yamlmini.Scalar {
		return nil
	}
	frontMatterNumber, err := node.Int()
	if err != nil || filenameNumber == frontMatterNumber {
		return nil
	}
	return []Problem{{
		Rule: "chapter.number", Line: node.Line + 1, Column: 1, Matched: node.Value,
		Message: fmt.Sprintf("filename chapter number %d differs from front matter chapter number %d", filenameNumber, frontMatterNumber),
	}}
}

func scalarField(document *yamlmini.Node, field string) string {
	node, found := document.Field(field)
	if !found || node.Kind != yamlmini.Scalar {
		return ""
	}
	return node.Value
}

func yamlErrorLine(err error) int {
	var line int
	if _, scanErr := fmt.Sscanf(err.Error(), "line %d:", &line); scanErr == nil {
		return line
	}
	return 1
}

func contains(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}
	return false
}
