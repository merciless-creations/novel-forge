# Precision Corpus Provenance

The corpus contains continuous passages written as prose, not sentences constructed to trigger a detector. The vendored passages come from public-domain works distributed by Project Gutenberg:

- Lewis Carroll, *Alice's Adventures in Wonderland* (1865), chapters I and III, Project Gutenberg ebook 11, <https://www.gutenberg.org/ebooks/11>.
- Fiona Macleod, *Green Fire* (1896), book II chapter X, Project Gutenberg ebook 44091, <https://www.gutenberg.org/ebooks/44091>.
- Samuel Butler, *The Way of All Flesh* (1903), chapter XVII, Project Gutenberg ebook 2084, <https://www.gutenberg.org/ebooks/2084>.

Each passage is stored in its own text file. `labels.json` records the source and character names for each passage and identifies each adjudicated match by rule, passage identifier, exact matched text, and the occurrence number of that text within that rule's matches for the passage.

A label answers only whether the match is a genuine instance of the grammatical or lexical category named by the rule. It does not judge whether the writing is desirable. An unlabelled detection remains in the denominator and is not counted genuine. When a category verdict is arguable, the label takes the conservative verdict that counts against the detector and records the reason in `note`.

The files are vendored; tests perform no network access.
