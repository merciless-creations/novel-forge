package rules

func Builtin() (*Registry, error) {
	registry := NewRegistry()
	definitions := []Rule{
		invariant("manifest.malformed", SeverityBlocker, ScopeSeries, "The series manifest must be well-formed YAML.", "templates/SERIES.yaml.tmpl"),
		invariant("manifest.missing-path", SeverityBlocker, ScopeSeries, "Every path declared by the series manifest must exist.", "templates/AGENTS.md:13-27"),
		invariant("manifest.undeclared-manuscript", SeverityWarning, ScopeSeries, "Every manuscript directory must be declared by a manifest book.", "templates/AGENTS.md:29-60"),
		invariant("frontmatter.malformed", SeverityBlocker, ScopeChapter, "Chapter front matter must be well-formed YAML.", "templates/AGENTS.md:62-80"),
		invariant("frontmatter.required", SeverityBlocker, ScopeChapter, "Chapter front matter must contain every required field.", "templates/AGENTS.md:62-80"),
		invariant("frontmatter.enum", SeverityBlocker, ScopeChapter, "Constrained front matter fields must use declared values.", "templates/locks.yaml.tmpl:18-24"),
		invariant("chapter.filename", SeverityBlocker, ScopeChapter, "Chapter filenames must match chapter-NN-slug.md.", "templates/AGENTS.md:62-80"),
		invariant("chapter.number", SeverityBlocker, ScopeChapter, "The filename and front matter chapter numbers must agree.", "templates/AGENTS.md:62-80"),
		invariant("chapter.word-count", SeverityWarning, ScopeChapter, "The declared word count must match the stable body count within tolerance.", "templates/skills/manuscript-processor/SKILL.md:90-92"),
		invariant("sequence.duplicate", SeverityBlocker, ScopeBook, "Ordinary chapter numbers must be unique within a book.", "templates/skills/continuity-checker/SKILL.md:70-77"),
		invariant("sequence.gap", SeverityWarning, ScopeBook, "Ordinary drafted chapters must form an unbroken sequence.", "templates/skills/continuity-checker/SKILL.md:70-77"),
		invariant("sequence.unknown-book", SeverityBlocker, ScopeChapter, "A chapter story must name a book declared by the manifest.", "templates/AGENTS.md:13-27"),
		invariant("canon.spelling", SeverityBlocker, ScopeChapter, "Canon terms must preserve their declared spelling or a permitted variant.", "templates/skills/continuity-checker/SKILL.md:48-62"),
	}
	for _, definition := range definitions {
		if err := registry.RegisterInvariant(definition); err != nil {
			return nil, err
		}
	}
	if err := registry.Validate(); err != nil {
		return nil, err
	}
	return registry, nil
}

func invariant(identifier string, severity Severity, scope Scope, description, source string) Rule {
	return Rule{
		Identifier:  identifier,
		Kind:        KindInvariant,
		Severity:    severity,
		Scope:       scope,
		Description: description,
		Source:      source,
	}
}
