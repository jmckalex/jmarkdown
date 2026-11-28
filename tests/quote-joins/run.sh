#!/bin/sh
# Joined quotes (src/quote-joins.js) where the feature fixtures cannot look:
# full HTML, whose blocks carry data-source-line, and every route that sets the
# key — a project config, a document's header (which wins over it either way),
# a host through configManager — and none, the default, under which a quote is
# CommonMark's, as it always was. The rendering of each case is the fixtures'
# (tests/features/quotes).
#
# quotes.md: a quote joined both ways (lines 1-3), a callout joined after
# (lines 5-7).
#
# Usage:  sh tests/quote-joins/run.sh

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
JMD="$REPO/src/index.js"

SCRATCH=$(mktemp -d -t jmd-quote-joins.XXXXXX)
trap 'rm -rf "$SCRATCH"' EXIT INT TERM

echo "=========================================="
echo "quote-joins  (scratch=$SCRATCH)"
echo "=========================================="

passed=0
failed=0
pass() { printf 'PASS  quote-joins/%s\n' "$1"; passed=$((passed + 1)); }
fail() { printf 'FAIL  quote-joins/%s\n' "$1"; shift; for line in "$@"; do printf '    | %s\n' "$line"; done; failed=$((failed + 1)); }
has()   { if grep -qF -- "$3" "$2"; then pass "$1"; else fail "$1" "expected: $3" "near: $(grep -o ".\{0,60\}$4.\{0,20\}" "$2" | head -1)"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then fail "$1" "unexpected: $3"; else pass "$1"; fi; }

# The quote's lazy line is inside its paragraph, inside the quote (the two
# lines of one <p>, as js-beautify writes it).
lazy() {
	if tr '\n' ' ' <"$2" | grep -q '<p[^>]*>a quote joined both ways, *and its continuation\.</p> *</blockquote>'; then pass "$1"; else fail "$1" "the lazy line is not inside the quote"; fi
}

# One build in its own folder: <name> <document> [project config JSON].
build() {
	mkdir -p "$SCRATCH/$1/home"
	cp "$2" "$SCRATCH/$1/doc.md"
	if [ -n "${3:-}" ]; then
		mkdir -p "$SCRATCH/$1/.jmarkdown"
		printf '%s\n' "$3" >"$SCRATCH/$1/.jmarkdown/config.json"
	fi
	(cd "$SCRATCH/$1" && HOME="$SCRATCH/$1/home" node "$JMD" process doc.md -o doc.html >/dev/null 2>err.txt) \
		|| fail "$1/exit" "$(cat "$SCRATCH/$1/err.txt")"
}

# The default: no key anywhere. The line after the quote is its lazy
# continuation, inside it, and nothing carries a class.
build default "$HERE/quotes.md"
H="$SCRATCH/default/doc.html"
lazy  "default/lazy-line-in-quote" "$H"
hasnt "default/no-joined"          "$H" 'jmd-joined'
hasnt "default/no-continued"       "$H" 'jmd-continued'

# A project config turns it on. Flagged blocks keep their source lines.
build config "$HERE/quotes.md" '{ "Joined quotes": true }'
H="$SCRATCH/config/doc.html"
has "config/paragraph-before"   "$H" '<p data-source-line="1">A paragraph straight before a quote,</p>' 'A paragraph'
has "config/quote"              "$H" '<blockquote class="jmd-joined-before jmd-joined-after" data-source-line="2">' 'blockquote'
has "config/quote-text"         "$H" '<p data-source-line="2">a quote joined both ways,</p>' 'a quote'
has "config/continuation"       "$H" '<p class="jmd-continued" data-source-line="3">and its continuation.</p>' 'and its'
has "config/callout"            "$H" '<div class="callout markdown-alert markdown-alert-note jmd-joined-after" data-callout="note">' 'callout markdown'
has "config/callout-text"       "$H" '<p data-source-line="6">A callout joined after.</p>' 'A callout'
has "config/callout-continued"  "$H" '<p class="jmd-continued" data-source-line="7">Its continuation.</p>' 'Its continuation'

# A header turns it on; its lines count from the file's first line.
{ printf -- '---\nJoined quotes: true\n---\n\n'; cat "$HERE/quotes.md"; } >"$SCRATCH/header-on.md"
build header-on "$SCRATCH/header-on.md"
H="$SCRATCH/header-on/doc.html"
has "header-on/quote"           "$H" '<blockquote class="jmd-joined-before jmd-joined-after" data-source-line="6">' 'blockquote'
has "header-on/continuation"    "$H" '<p class="jmd-continued" data-source-line="7">and its continuation.</p>' 'and its'

# A header's false wins over a project config's true.
{ printf -- '---\nJoined quotes: false\n---\n\n'; cat "$HERE/quotes.md"; } >"$SCRATCH/header-off.md"
build header-off "$SCRATCH/header-off.md" '{ "Joined quotes": true }'
H="$SCRATCH/header-off/doc.html"
lazy  "header-off/lazy-line-in-quote" "$H"
hasnt "header-off/no-joined"          "$H" 'jmd-joined'
hasnt "header-off/no-continued"       "$H" 'jmd-continued'

# A host sets it through configManager, as Clew's export worker sets its keys.
mkdir -p "$SCRATCH/host/home"
cp "$HERE/quotes.md" "$SCRATCH/host/doc.md"
(cd "$SCRATCH/host" && HOME="$SCRATCH/host/home" node --input-type=module -e "
	const { processFile } = await import('$JMD');
	const { configManager } = await import('$REPO/src/config-manager.js');
	configManager.set('Joined quotes', true);
	await processFile('doc.md', { to: 'html', output: 'doc.html' });
" >/dev/null 2>err.txt) || fail "host/exit" "$(cat "$SCRATCH/host/err.txt")"
H="$SCRATCH/host/doc.html"
has "host/quote"                "$H" '<blockquote class="jmd-joined-before jmd-joined-after" data-source-line="2">' 'blockquote'
has "host/continuation"         "$H" '<p class="jmd-continued" data-source-line="3">and its continuation.</p>' 'and its'

echo "quote-joins: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
