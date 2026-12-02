#!/bin/sh
# Top-level test orchestrator. Runs every suite under tests/ and exits non-zero
# if any regression suite reports a failure.
#
# Usage:
#   sh tests/run-all.sh             # run everything
#   sh tests/run-all.sh --update    # passed through to suites that support it

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)

mode=${1:-}

echo "##########################################"
echo "# jmarkdown test suite"
echo "##########################################"
echo

# 1. file-inclusion — existing eyeball-only harness; informative, never gates CI.
echo "------ file-inclusion (informational; not gating) ------"
sh "$REPO/tests/file-inclusion/run.sh" >/dev/null 2>&1 && echo "(ran, output suppressed; use sh tests/file-inclusion/run.sh to inspect)" || echo "(ran with non-zero exit; not gating)"
echo

# 2. docs-snapshots — golden-file regression. Gates CI.
echo "------ docs-snapshots ------"
sh "$REPO/tests/docs-snapshots/run.sh" $mode
snapshot_status=$?
echo

# 3. features — hand-crafted feature fixtures (HTML + LaTeX). Gates CI.
echo "------ features ------"
sh "$REPO/tests/features/run.sh" $mode
features_status=$?
echo

# 4. latex-document — full-document LaTeX assembly (toolchain-free). Gates CI.
echo "------ latex-document ------"
sh "$REPO/tests/latex-document/run.sh"
latex_document_status=$?
echo

# 5. citefile — \citefile's resolved-path cases, which can't be goldens because
#    the absolute path depends on where the repo is checked out. Gates CI.
echo "------ citefile ------"
sh "$REPO/tests/citefile/run.sh"
citefile_status=$?
echo

# 6. note-code — `Run note code`: every path by which a document runs code is
#    refused by name with the switch off, and runs with it on. A suite because
#    it watches the build's stdout for code that ran. Gates CI.
echo "------ note-code ------"
sh "$REPO/tests/note-code/run.sh"
note_code_status=$?
echo

# 7. callouts — custom callout types from a project config (`Callouts`) and the
#    applyCustomCallouts() host hook, hostile definitions included. A suite
#    because the definitions need a .jmarkdown/config.json. Also: the
#    stylesheet still holds the proof ∎ rules Clew shares (qed-rules.mjs).
#    Gates CI.
echo "------ callouts ------"
sh "$REPO/tests/callouts/run.sh"
callouts_status=$?
echo

# 8. tabbing — src/tabbing.js's parser, its replay of LaTeX's layout over
#    widths, the LaTeX and HTML it writes, and that it stays import-free.
#    Unit tests, since layout needs widths only a browser measures. Gates CI.
echo "------ tabbing ------"
sh "$REPO/tests/tabbing/run.sh"
tabbing_status=$?
echo

# 9. bibliographies — a note's Bibliography ADDS to the configured one (a
#    project config, which the feature harness cannot give a fixture), the
#    merged .bib written beside LaTeX/runtime output, and a real bibtex run
#    when TeX is installed. Gates CI.
echo "------ bibliographies ------"
sh "$REPO/tests/bibliographies/run.sh"
bibliographies_status=$?
echo

# 10. latex-lint — the LaTeX-export lint's warnings, each firing and each near
#     miss quiet, silencing, and a clean document. A suite because its fixtures
#     are LaTeX that must not compile, and the package check reads the config
#     (HOME isolated). Gates CI.
echo "------ latex-lint ------"
sh "$REPO/tests/latex-lint/run.sh"
latex_lint_status=$?
echo

# 11. book — book mode (src/book.js): a master and its chapters, in several
#     folders, built as one document; a suite because a book is many files and
#     a host passes chapters through a library call. Gates CI.
echo "------ book ------"
sh "$REPO/tests/book/run.sh"
book_status=$?
echo

# 12. obsidian — Obsidian [[links]] and ![[embeds]] (src/obsidian-links.js), off
#     by default: the host's resolvers through a library call, which switch
#     wins, a book's chapter links, and a full document through to a PDF.
#     Gates CI.
echo "------ obsidian ------"
sh "$REPO/tests/obsidian/run.sh"
obsidian_status=$?
echo

# 13. diagrams — cached mermaid/MetaPost PDFs in LaTeX: included relative to
#     the .tex (never by absolute path), compiled where the .tex stands, and a
#     mermaid diagram mmdc can't render warned by name. A suite because each
#     case writes a cache folder beside its document; parts whose tools are
#     missing are skipped. Gates CI.
echo "------ diagrams ------"
sh "$REPO/tests/diagrams/run.sh"
diagrams_status=$?
echo

# 14. figure-engine — TikZ and MetaPost drawn by mp-tikz-wasm (only when asked),
#     with no TeX tools on PATH. Needs MP_TIKZ_DIST (a release's dist/);
#     without it the library cases skip (strict wasm's run). Gates CI.
echo "------ figure-engine ------"
sh "$REPO/tests/figure-engine/run.sh"
figure_engine_status=$?
echo

# 15. colon-to-at — the converter from the retired colon directives to the @
#     forms (src/colon-to-at.js): its cases, idempotence, `keep`, import
#     freedom (Clew bundles it) and agreement with begin-end-core's element
#     list. Unit tests; no engine run. Gates CI.
echo "------ colon-to-at ------"
sh "$REPO/tests/colon-to-at/run.sh"
colon_to_at_status=$?
echo

# 16. sources-targets — sources and targets in LaTeX (src/sources-and-targets.js):
#     each parse links its targets to its OWN sources, so nothing carries from
#     one build to the next; first source wins; table cells get their column
#     count. Unit tests on token trees; no engine run. Gates CI.
echo "------ sources-targets ------"
sh "$REPO/tests/sources-targets/run.sh"
sources_targets_status=$?
echo

# 17. source-lines — data-source-line after a multi-paragraph inline note, which
#     its preprocess lifts out of the text (inline-footnotes.js, line-shifts.js):
#     every block after it, and the note's own paragraphs, carry their source
#     lines. Full HTML builds. Gates CI.
echo "------ source-lines ------"
sh "$REPO/tests/source-lines/run.sh"
source_lines_status=$?
echo

# 18. html-title — a header Title's HTML entities in the page's <title>: decoded
#     for a template that places the Title escaped (Mustache then escapes what
#     they give), as written for one that places it raw (html-template.js).
#     Full HTML builds, with custom templates. Gates CI.
echo "------ html-title ------"
sh "$REPO/tests/html-title/run.sh"
html_title_status=$?
echo

# 19. quote-joins — `Joined quotes` (src/quote-joins.js) in full HTML, whose
#     flagged blocks keep their data-source-line, and from each route that sets
#     it (project config, header, host); unset, on (the default since
#     2026-12-01); false, by any route, quotes as CommonMark reads them.
#     The rendering itself is tests/features/quotes. Gates CI.
echo "------ quote-joins ------"
sh "$REPO/tests/quote-joins/run.sh"
quote_joins_status=$?
echo

if [ "$snapshot_status" -ne 0 ] || [ "$features_status" -ne 0 ] || [ "$latex_document_status" -ne 0 ] || [ "$citefile_status" -ne 0 ] || [ "$note_code_status" -ne 0 ] || [ "$callouts_status" -ne 0 ] || [ "$tabbing_status" -ne 0 ] || [ "$bibliographies_status" -ne 0 ] || [ "$latex_lint_status" -ne 0 ] || [ "$book_status" -ne 0 ] || [ "$obsidian_status" -ne 0 ] || [ "$diagrams_status" -ne 0 ] || [ "$figure_engine_status" -ne 0 ] || [ "$colon_to_at_status" -ne 0 ] || [ "$sources_targets_status" -ne 0 ] || [ "$source_lines_status" -ne 0 ] || [ "$html_title_status" -ne 0 ] || [ "$quote_joins_status" -ne 0 ]; then
	echo "FAILED: at least one regression suite reported failure."
	exit 1
fi

echo "OK: all gating suites passed."
exit 0
