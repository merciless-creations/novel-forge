package finding

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/merciless-creations/novel-forge/validator/internal/rules"
)

type Position struct {
	Line   int `json:"line"`
	Column int `json:"column"`
}

type Range struct {
	Start Position `json:"start"`
	End   Position `json:"end"`
}

type Finding struct {
	Identifier          string         `json:"identifier"`
	Rule                string         `json:"rule"`
	Kind                rules.Kind     `json:"kind"`
	Severity            rules.Severity `json:"severity"`
	Path                string         `json:"path"`
	Location            Range          `json:"location"`
	MatchedText         string         `json:"matched_text"`
	ProposedReplacement string         `json:"proposed_replacement,omitempty"`
	Source              string         `json:"source"`
	Message             string         `json:"message,omitempty"`
	BoundedClaim        string         `json:"bounded_claim,omitempty"`
	Precision           float64        `json:"precision,omitempty"`
	PrecisionSampleSize int            `json:"precision_sample_size,omitempty"`
	ScopeCertainty      string         `json:"scope_certainty,omitempty"`
	BelowThreshold      bool           `json:"below_threshold,omitempty"`
}

type Identity struct {
	Rule         string
	RelativePath string
	MatchedText  string
	Context      string
	Ordinal      int
}

func DeriveIdentifier(identity Identity) string {
	normalizedPath := filepath.ToSlash(filepath.Clean(identity.RelativePath))
	material := strings.Join([]string{
		identity.Rule,
		normalizedPath,
		normalizeText(identity.MatchedText),
		normalizeText(identity.Context),
		fmt.Sprintf("%d", identity.Ordinal),
	}, "\x00")
	sum := sha256.Sum256([]byte(material))
	return "nf-" + hex.EncodeToString(sum[:])
}

func New(rule rules.Rule, relativePath string, location Range, matchedText, context string, ordinal int) Finding {
	severity := rule.Severity
	if rule.Kind == rules.KindCandidate {
		severity = rules.SeverityAdvisory
	}
	result := Finding{
		Identifier: DeriveIdentifier(Identity{
			Rule: rule.Identifier, RelativePath: relativePath, MatchedText: matchedText,
			Context: context, Ordinal: ordinal,
		}),
		Rule: rule.Identifier, Kind: rule.Kind, Severity: severity,
		Path: filepath.ToSlash(relativePath), Location: location, MatchedText: matchedText, Source: rule.Source,
	}
	if rule.Kind == rules.KindCandidate {
		result.BoundedClaim = rule.BoundedClaim
		result.Precision = rule.Measurement.Precision
		result.PrecisionSampleSize = rule.Measurement.SampleSize
		result.BelowThreshold = rule.Measurement.Precision < *rule.Threshold
	}
	return result
}

func normalizeText(text string) string {
	return strings.Join(strings.Fields(text), " ")
}
