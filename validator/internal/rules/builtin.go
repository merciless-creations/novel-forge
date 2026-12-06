package rules

import "sort"

func Builtin() (*Registry, error) {
	registry := NewRegistry()
	definitions := []Rule{
		invariant("manifest.malformed", SeverityBlocker, ScopeSeries, "The series manifest must be well-formed YAML.", "templates/SERIES.yaml.tmpl"),
		invariant("manifest.missing-path", SeverityBlocker, ScopeSeries, "Every path declared by the series manifest must exist.", "templates/AGENTS.md — How to Find Series Context"),
		invariant("manifest.undeclared-manuscript", SeverityWarning, ScopeSeries, "Every manuscript directory must be declared by a manifest book.", "templates/AGENTS.md — Directory Layout"),
		invariant("frontmatter.malformed", SeverityBlocker, ScopeChapter, "Chapter front matter must be well-formed YAML.", "templates/AGENTS.md — File Conventions"),
		invariant("frontmatter.required", SeverityBlocker, ScopeChapter, "Chapter front matter must contain every required field.", "templates/AGENTS.md — File Conventions"),
		invariant("frontmatter.enum", SeverityBlocker, ScopeChapter, "Constrained front matter fields must use declared values.", "templates/locks.yaml.tmpl — front_matter_rules"),
		invariant("chapter.filename", SeverityBlocker, ScopeChapter, "Chapter filenames must match chapter-NN-slug.md.", "templates/AGENTS.md — File Conventions"),
		invariant("chapter.number", SeverityBlocker, ScopeChapter, "The filename and front matter chapter numbers must agree.", "templates/AGENTS.md — File Conventions"),
		invariant("chapter.word-count", SeverityWarning, ScopeChapter, "The declared word count must match the stable body count within tolerance.", "templates/skills/manuscript-processor/SKILL.md — Front Matter Generation"),
		invariant("sequence.duplicate", SeverityBlocker, ScopeBook, "Ordinary chapter numbers must be unique within a book.", "manuscript-validation spec — Chapter Sequencing Is Validated Across A Book"),
		invariant("sequence.gap", SeverityWarning, ScopeBook, "Ordinary drafted chapters must form an unbroken sequence.", "manuscript-validation spec — Chapter Sequencing Is Validated Across A Book"),
		invariant("sequence.unknown-book", SeverityBlocker, ScopeChapter, "A chapter story must name a book declared by the manifest.", "templates/AGENTS.md — How to Find Series Context"),
		invariant("canon.spelling", SeverityBlocker, ScopeChapter, "Canon terms must preserve their declared spelling or a permitted variant.", "templates/AGENTS.md — File Conventions"),
	}
	for _, definition := range definitions {
		if err := registry.RegisterInvariant(definition); err != nil {
			return nil, err
		}
	}
	for _, definition := range candidateDefinitions() {
		if err := registry.RegisterCandidate(definition); err != nil {
			return nil, err
		}
	}
	if err := registry.Validate(); err != nil {
		return nil, err
	}
	return registry, nil
}

func candidateDefinitions() []Rule {
	return []Rule{
		candidate(
			"prose.sentence-opener", "sentence-opener", 1, 14, 0.9,
			"Finds narration sentences whose first word is a listed pronoun or a canon-declared character name, alias, or title; it cannot establish that the opening is undesirable, and name coverage is reduced when canon is unavailable.",
			"Narration sentence begins with a pronoun or canon character name.",
			[]string{"He crossed the yard.", "Mara crossed the yard."}, nil, "",
			"f48cbd7c0d548d0e3a3018137aaef0f1496087a24b01e919771a647a3a69aba0",
		),
		candidate(
			"prose.conjunction-opener", "conjunction-opener", 5.0/6.0, 6, 0.8,
			"Finds narration sentences beginning with And, But, So, Or, Yet, For, or Nor; it cannot establish that rhetorical use is ineffective.",
			"Narration sentence begins with a coordinating conjunction.",
			[]string{"But the gate held."}, nil, "",
			"19cccaae753667a9961fbd4a1fce78f39265d3726806eb005b3899d538644db6",
		),
		candidate(
			"prose.adverb", "adverb", 39.0/43.0, 43, 0.8,
			"Finds narration words ending in -ly after excluding documented non-adverbs; the suffix does not establish grammatical function or whether the word should be changed.",
			"Narration contains a likely -ly adverb.",
			[]string{"Smoke drifted slowly."}, categoryTermsList("adverb-exclusion"), "adverb-exclusion",
			"9dba6cdd01f8e26e5f43e628aeb5100949aa7479440a42e9aa142f818b9af8b6",
		),
		candidate(
			"prose.filter-verb", "filter-verb", 8.0/18.0, 18, 0.8,
			"Finds listed sensory-perception verbs in narration; it cannot establish that the verb creates undesirable narrative distance, and ordinary transitive uses remain possible.",
			"Narration contains a listed sensory filter verb.",
			[]string{"She heard the latch break."}, []string{"feel", "felt", "hear", "heard", "notice", "noticed", "observe", "observed", "saw", "see", "taste", "tasted", "watch", "watched"}, "sensory-filter",
			"05ceedf2a5f0f81c95a6e0b90170158031f72eb9af58f1763be751edc82ae73c",
		),
		candidate(
			"prose.passive", "passive", 1, 1, 0.85,
			"Finds a form of be, including had been, followed by a listed past participle; it cannot establish whether the construction is stylistically undesirable, and the finite lexicon does not cover every participle.",
			"Sentence contains a listed passive-construction form.",
			[]string{"was taken", "was seen", "were found", "had been told", "was given", "were destroyed", "was written", "was delivered"}, []string{"delivered", "destroyed", "found", "given", "seen", "taken", "told", "written"}, "past-participle",
			"3a9295fda7343c472e1446cfe7e46d61768cb61287701925986f2a5a1678f592",
		),
		candidate(
			"prose.dialogue-tag", "dialogue-tag", 1, 3, 0.8,
			"Finds a listed speech verb adjacent to quoted dialogue, plus said or asked followed by an -ly word; it cannot establish that the construction is an attribution rather than an action beat in every context.",
			"Dialogue attribution uses a non-house tag or tag-plus-adverb.",
			[]string{"\"Leave,\" she whispered.", "\"Leave,\" she said softly."}, []string{"announced", "chuckled", "cried", "declared", "exclaimed", "growled", "hissed", "laughed", "murmured", "muttered", "replied", "responded", "shouted", "sighed", "snapped", "whimpered", "whispered"}, "dialogue-tag",
			"df968c6d2b48574bc29ae354cef0a4346b236a55d2efad6684c5ef6f1dc966ff",
		),
		candidate(
			"prose.filler", "filler", 10.0/52.0, 52, 0.75,
			"Finds listed potential filler forms; then is ordinary in temporal or if-then constructions, even in comparisons, that as a demonstrative or required complement, just as an adjective, seem in literal uncertainty, and very or really in dialogue or deliberate emphasis.",
			"Narration contains a listed potential filler word requiring contextual adjudication.",
			[]string{"She just wanted silence."}, []string{"even", "just", "really", "seem", "seemed", "that", "then", "very"}, "filler",
			"37af2ced52cab023c5f77357669ea35bb8a0e885c5519cb04dba49cbdbaa0ab8",
		),
		candidate(
			"prose.worn-phrase", "worn-phrase", 0, 1, 0.8,
			"Finds only phrases admitted as complete, recognisably worn literary formulations; it cannot establish that a matched phrase is ineffective in its context.",
			"Narration contains an admitted worn phrase.",
			[]string{"The weight of silence pressed close."}, []string{"closed her eyes", "closed his eyes", "clung to the", "the edge of", "the memory of", "the promise of", "the weight of"}, "worn-phrase",
			"4f733f49cea749912ae4e4c97166a3f9fe47ecff22c29d175f648dff9424ea3c",
		),
	}
}

func candidate(identifier, detector string, precision float64, sampleSize int, threshold float64, claim, description string, examples, terms []string, category, ruleHash string) Rule {
	definition := Rule{
		Identifier: identifier, Kind: KindCandidate, Severity: SeverityAdvisory, Scope: ScopeChapter,
		Description: description, Source: "templates/AI Prompt.md — SudoWrite Extra Instructions Prose Prompt", BoundedClaim: claim,
		Threshold: &threshold, Detector: detector, Terms: terms, TermCategory: category,
		PublishedExamples: examples, SegmenterBounded: true,
	}
	if detector == "worn-phrase" {
		definition.AdmissionCriterion = "A phrase is admitted only when the complete formulation is recognisably worn; neutral grammatical fragments are rejected."
	}
	if detector == "adverb" {
		definition.Exclusions = append([]string(nil), terms...)
		definition.Terms = nil
		definition.TermCategory = ""
	}
	definition.Measurement = &Measurement{Precision: precision, SampleSize: sampleSize, RuleHash: ruleHash, Current: true}
	return definition
}

func categoryTermsList(category string) []string {
	terms := make([]string, 0, len(categoryTerms[category]))
	for term := range categoryTerms[category] {
		terms = append(terms, term)
	}
	sort.Strings(terms)
	return terms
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
