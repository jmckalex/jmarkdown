# CLAUDE.md

Guidance for Claude Code working in the **JMarkdown** repository.

## Project at a glance

JMarkdown is a Node.js Markdown authoring system built on **marked.js v16**. A single `.md` source produces either polished **HTML** for the web or **LaTeX** for print. The flagship use case is the book *The Rise of Computational Philosophy* (Knuth-style literate authoring from one source of truth).

- **Language:** JavaScript (ES modules — `"type": "module"` in `package.json`).
- **Entry point:** `src/index.js`, exposed as the `jmarkdown` binary via the `bin` field.
- **CLI:** `jmarkdown process <file.md> [--to html|latex] [--fragment] [-n] [--bibliography <file>]… [--obsidian-links]`, plus `jmarkdown init`, `jmarkdown options`, and `jmarkdown watch <file.md>` (live rebuild + browser reload — see "Watch mode").
- **No build step.** Source runs directly under Node. No test suite at present (`npm test` is a placeholder).

## Repository layout

All source lives in `src/`. Key files:

| File | Role |
|---|---|
| `index.js` | Exports `processFile(filename, options)` (the whole per-file build); the CLI (commander: `process`/`init`/`options`/`watch`) is **guarded behind a main-module check** so importing index.js warms the module graph without building. Extension registration + pipeline orchestration live inside `processFile`. **One build per process, by design** (the owner, 2026-10-06): watch mode forks a fresh worker per build, and Clew's export worker and iOS's engine worker are one build per process too. A second call in the same process is unsupported — marked's registrations, the header's config, post-process scripts and the shared script context all carry over — so a test that calls it as a library runs each build in its own `node` process. |
| `book.js` | Book mode: a master and its chapters built as one document (`chapters` option / `--chapter` / the master's `@chapter+(path)` lines). See "Book mode" |
| `book-pages.js` | A book's `htmlLayout: 'split'`: the finished single document cut into pages — `index.html` (the master's text, the contents), one page per chapter with previous / contents / next, `references.html`, `index-terms.html` — with cross-page links and relative URLs rewritten. See "Book mode" |
| `obsidian-links.js` | Obsidian `[[links]]` and `![[image]]` embeds, **off by default**; on through processFile's `obsidianLinks` (`true`, or the host's resolvers), `--obsidian-links`, or `Obsidian links: true`. See "Obsidian links and embeds" |
| `watch.js` | `jmarkdown watch`: the watcher — standby manager, generation-guarded dispatch, chokidar, static server + SSE live-reload. See "Watch mode". |
| `watch-worker.js` | One-shot warm build worker (forked): imports index.js (warm), reports `ready`, does exactly ONE `processFile` on a `build` message, then exits. |
| `watch-fs-preload.cjs` | CJS `-r` preload for the worker — patches `fs` reads before any ESM links `fs` (so even `import { readFileSync }` named imports are tracked) to record a build's file dependencies. |
| `dep-tracker.js` | `getDeps()`/`resetDeps()` over the global Set the preload fills. |
| `utils.js` | Shared `marked` / `marked_copy` instances, `registerExtension(s)`, `registerDirectives`, `runInThisContext` |
| `config-manager.js` | Configuration loading/merging; central state bus (`configManager.get/set`) |
| `metadata-header.js` | YAML-like metadata header parsing; dynamic loading of extensions/directives/JS |
| `file-inclusion.js` | Expands `[[name.md]]` inclusion directives before parsing (recursive; active-chain cycle detection; paths relative to the including file). Pipeline step 5. |
| `extended-directives.js` | The `createDirectives` factory (the canonical pattern for new directives) |
| `colon-to-at.js` | The converter from the colon directives (`:name[…]`, `::name[…]`, `:::name … :::`), which the owner is retiring (2026-10-10; branch `retire-colon-directives`), to the `@` forms: `convert(text, { headerStyle, customDirectives, keep }) → { text, changes }`, each change `{ line, kind: same \| changes-output \| needs-you \| kept \| prose, name, from, to, why, generic }`. **No imports** (Clew bundles it in its browser code, main process and the iPad page; tests/colon-to-at enforces it). It reads the colon syntax as the engine does, never runs the engine, leaves the header, code, maths, comments, tags, URLs and verbatim bodies alone, and is idempotent. The owner's choices: a name with no handler of its own keeps its element (`:::note` → `@begin(<note>)` … `@end(note)`; a hyphenated or HTML-container name needs no sigil), and a name @begin knows (theorem, figure, equation, …) becomes the real, numbered environment (`changes-output`). `scripts/convert-colons.mjs` runs it over files (a dry run unless `--write`, which keeps a `.colon-backup`). Suite `tests/colon-to-at/run.sh` |
| `additional-directives.js` | Project directives, including `:TeX`, `:HTML`, `:::TeX`, `:::HTML`. `:::TeX` and the block `@TeX+[…]` (begin-end.js) end their LaTeX with a line end: the text after one ran on from its last line (`content.Both ends`; `\noindentA…`, an undefined command, stopped the build) (the owner, 2026-11-15: "fix the TeX run-on"). A line end, not a paragraph break: what follows reads as it does after `@begin(TeX)`, whose body keeps its own line end and is unchanged (2026-10-11), so a sentence after `\noindent` or a display stays that paragraph; the inline forms are unchanged. Fixture `features/conditionals/tex-block-forms` |
| `syntax-modifications.js` | Inline syntax: `/italics/`, `*strong*`, `==highlight==`, `__underline__`, sub/sup. `/italics/` has flanking rules, so slashes in words, paths and URLs stay literal (see "`/italics/` flanking") |
| `syntax-enhancements.js` | Further inline/block syntax |
| `smart-typography.js` | **Opt-in** (`Smart typography: true`, default off) typographic educator: straight quotes → curly, `---`/`--` → em/en dash, `...` → ellipsis. A `walkTokens` hook on both marked instances mutating only **leaf inline `text` tokens** (code/math/`:::TeX`/escapes never produce those, so protection is free); emits raw **Unicode** so one implementation serves both outputs. Reads the config key lazily at walk time — registration happens before the metadata header is parsed |
| `note-code.js` | `Run note code`: the one switch over every path by which a document makes the build run code, and the by-name refusal each path emits when it is off; also `noteCodeError`, the in-place marker for code that ran and threw (see below) |
| `script-blocks.js` | `<script type="jmarkdown">` and `jmarkdown-postprocess` blocks, and plain `<script>` blocks passed through to the page (left out of LaTeX). Both block `start()`s report only a LINE START where their tokenizer matches (`scriptBlockStart`): they used to search anywhere, so `<script>…</script>` in inline code cut its paragraph and the script ran (fixed 2026-10-04) |
| `function-extensions.js` | Acorn-based inline JS expression parsing; `export_to_jmarkdown`. An exported name claims only a call or member expression rooted at it — anything else (`Save the Date. Bring wine.`) is declined and stays prose |
| `inline-function-extension.js` | `function(…) { … }` blocks (at a line start) and inline `func(…) { … }`: run an anonymous function in place. Claims only a complete function WITH A BODY (`functionSource`), so prose that mentions `func(x)` stays prose; a throw becomes a `noteCodeError` marker |
| `source-positions.js` | Stamps `data-source-line` attributes for Cmd+click inverse search to Sublime Text. It counts lines in the text marked parses, which a multi-paragraph inline note's preprocess shortens (the note lifted out, a one-line marker left); the lines are put back (`line-shifts.js`), and the note's own blocks carry theirs (`_jmdSourceLine`, set by inline-footnotes.js) |
| `line-shifts.js` | The lines the source loses before marked reads it: Pass B (inline-footnotes.js) records each lifted note — its marker's line in the parsed text, the line breaks it took — and source-positions.js and a book chapter's line counter (book.js `BookLexer`) add them back, so `data-source-line` (inverse search, Clew's scroll sync) and a book's chapter:line in warnings no longer land early after such a note (fixed 2026-10-21). Lines, not characters: marked empties whitespace-only lines, which moves characters but not lines. Reset with the footnotes (`resetFootnotes`). File inclusions also change the line count and are not covered. Suite `tests/source-lines/run.sh` (gating); the book suite's `note-lines/*` |
| `post-processor.js` | Cheerio DOM manipulation, cross-reference resolution, beautification |
| `latex-renderer.js` | LaTeX renderer for marked's built-in tokens (paragraphs, headings → class-aware sectioning, lists, code → minted (or `latex-highlight.js`), links, images → plain `\includegraphics`, …). Also `blockText`, a `text` extension renderer (LaTeX only, module scope): block-level text — a list item's, or a callout's or `@begin` body's nested in one — becomes a paragraph before marked renders it and wraps the result, which escaped every `&`/`#` twice. Don't trust marked's `escaped` flag for that: it also marks text after an unclosed inline `<code>` (fixed 2026-10-06). Every `\href`'s URL has its `%` written `\%`, as `&`/`#` always were: inside another command's argument (a footnote, emphasis, a heading) a raw `%` was a comment and the line was lost; hyperref writes `\%` into the link as `%`, and reads `_`/`~` as themselves. A bare address (`https://…`, `www.…`, `<…>`) prints itself, so its text also gets `\%`, `\_` (a subscript — "Missing $") and `\textasciitilde{}` (it printed as a space) (fixed 2026-10-20). A code block holding `\end{minted}` — anywhere on a line, which ends minted's environment there (fancyvrb) and stopped the build — is set in an environment of its own, minted's `\newminted[jmdminted<language>]`, defined before it behind an `\ifcsname` guard so a fragment carries it (fixed 2026-10-20: docs/code-highlighting, docs/floats; fixture `features/code/end-minted`, latex-compile both engines) |
| `latex-highlight.js` | `LaTeX highlighter` (config key, default `minted`; the owner, 2026-10-20 — Clew's iPad PDFs, whose TeX has no Python and no shell): `highlight.js` sets code with no minted and no shell escape. A block is fvextra's `Verbatim[commandchars=\\\{\}]` (minted's own output), inline code `\texttt` (no verbatim, so headings, notes and title lines take it; `\/` breaks T1 typewriter's `--` `,,` `<<` `>>` ligatures), coloured by highlight.js — the HTML's highlighter — in Pygments' `default` colours as minted prints them (`\textcolor[HTML]`: fancyvrb makes the comma active in Verbatim), nudged towards Pygments' reading per language (`LANGUAGE_SCOPES`, `OPERATORS`: greyed operators, JavaScript's uncoloured names, Python docstrings, C's preprocessor lines). `@begin(listing)` and `{{LOL}}` get minted's own listing float through the float package: latex-template.js withdraws the `minted` requirement (`dropPackage`, preamble.js) — which also keeps index.js's `{{LOL}}` line from loading it. A `--fragment` needs fvextra and xcolor. An unknown value is minted, warned. Off: byte-identical. Fixtures: `features/code-highlightjs/` (latex-compile: `-no-shell-escape`, both engines), `latex-document/code-highlightjs` (latex-compile compiles it with no shell escape under pdfLaTeX, LuaLaTeX and fontspec), the book suite's `highlightjs/*` |
| `latex-template.js` | Full-document assembly: `\documentclass` + preamble + frontmatter + body. Page setup (geometry/setspace/fancyhdr) + hyperref/PDF metadata from metadata keys. Peer of `html-template.js`. `LaTeX T1 fonts: lmodern` (config or host only, default off; the owner, 2026-10-20 — Clew's iPad, whose TeX has no cm-super) loads lmodern right after a pdfLaTeX document's `\usepackage[T1]{fontenc}` (preamble.js), so its text is Latin Modern's Type 1 fonts, not the EC fonts, which without cm-super are bitmaps (Type 3). Not under lualatex/xelatex (fontspec), nor when the document loads lmodern itself (`Packages`, or a `\usepackage` in `LaTeX preamble`: its own line, once); a header's is ignored, warned — it neither sets nor clears the key; another value is warned. Off: byte-identical. Fixture `latex-document/t1-fonts` (latex-compile reads its PDF's fonts with pdffonts: Latin Modern only) |
| `html-template.js` | HTML full-document assembly (Mustache + config merge); peer of `latex-template.js`. A page holding a failure marker (`jmd-error` with `data-jmd-error`, note-code.js `noteCodeError`) gets `ERROR_CSS`, a small error box in a failed block's colours, appended to that page's stylesheet alone as `REFUSAL_CSS` is; a refusal (`data-jmd-refused`) keeps its own style, and every page with neither is unchanged (the owner, 2026-10-22: "show an error box"). A header Title's HTML entities (`A &mdash; B`) are decoded for a template that places the Title escaped (`{{Title}}`: the default's, Clew's) — Mustache escaped the `&`, so `<title>` showed `&mdash;` — and Mustache escapes what they give, so markup written as entities stays text; a template that places it raw (`{{{Title}}}`, `{{&Title}}`, `{{{.}}}` in a `{{#Title}}` section) gets it as written, as before, since decoded it could be markup. A Title with no entity is the same value (fixed 2026-10-22; suite `tests/html-title/run.sh`) |
| `default-template.tex.mustache` | The `.tex` document skeleton (triple-brace; peer of `default-template.html.mustache`) |
| `preamble.js` | Usage-driven package manager: `requirePackage` / `addPreamble` / `addLatePreamble` / `crefName`; `assemblePreamble()` |
| `latex-escape.js` | Shared `&`/`#`/`%` prose escaping (`escapeLatexText`). A `%` no backslash escapes is written `\%` (the owner, 2026-10-22: "escape percent"): jmarkdown's `%` comment, where it is installed (a document with a header, in text it lexes), has already taken its `%`, so one that reaches the renderer as text is one the HTML shows — a document with no header, a caption, a theorem's note — and TeX read it as its own comment: the rest of the source line was lost, and inside an argument (a heading, a note, emphasis, a link, a table row, a caption) the build stopped. Fixtures `features/percent/` (latex-compile reads their PDFs, both engines); `escapeTexText` escapes everything; `escapeArgumentPercent` writes `\%` for a `%` no backslash escapes in what goes into `\title`, `\author`, `\date`, pdftitle and pdfauthor — a header's values (not markdown: jmarkdown's `%` comment never reads them) and `LaTeX maketitle`'s parts (in the body the comment exists only in a document with a header) — where it was a TeX comment that swallowed the closing brace and stopped the build (fixed 2026-10-20). `escapeLatexText` also writes an HTML entity on `PROSE_ENTITIES` (116: `&mdash;`, `&hellip;`, `&eacute;`, `&nbsp;`, …) as the character the browser shows — it printed as typed, `\&mdash;` — on every prose path (body, headings, notes, captions, title lines, a header's Title/Author/Date, pdftitle); every other `&…;` (`Q&A;`, `&hearts;`, `&#39;`) prints as it did (the owner, 2026-10-20). Punctuation and signs are LaTeX's text commands (`\textendash{}`): under LuaLaTeX given a T1 document, a Unicode character from the 8-bit font printed nothing, or the wrong letter; Latin-1's letters are themselves. Each prints under pdfLaTeX (T1 and OT1) and LuaLaTeX (fontspec, and T1 with or without lmodern). `\href`'s target is a URL, not prose: `escapeLatexUrl` (`&`/`#` alone). HTML unchanged. Fixtures `features/entities/prose`, `latex-document/entities-all` (every entity; latex-compile reads its PDF in four setups) |
| `latex-lint.js` | The LaTeX-export lint: build warnings (every build, HTML too) for what renders in HTML but breaks a LaTeX export — codes `dollars`, `display-math`, `mathjax-only`, `package`, `backslash`, `braces`, silenced by `Silence warnings`. See "LaTeX-export lint" |
| `math-packages.js` | GENERATED (`scripts/latex-math-packages.mjs`, by TeX itself): the maths commands amsmath / amsfonts / amssymb / latexsym / mathtools define that LaTeX does not; an environment as `end<name>` |
| `escapes.js` | A backslash-escaped character (`\$`, `\_`, `\{`, `\\`) prints as itself: a renderer for marked's `escape` tokens — `escapeTexText` in LaTeX (they used to reach the .tex bare: `\$5` started maths, `\_` was a subscript error), and in HTML an escaped `$` wrapped in `<span class="escaped">` so MathJax cannot pair it with the next `$`. Registered in index.js. Also `imageAltText`: marked v16 writes an image's alt UNESCAPED (`![a "b" c](x)` broke the attribute; a quote let an `on…` attribute in), so the alt is escaped once here and marked's own image renderer does the rest (HTML only; registered at module scope) |
| `sectioning.js` | Sectioning ladder + `Heading base`/`Document class` resolution (shared by the LaTeX heading renderer and the HTML cref word) |
| `crossref.js` | HTML cross-reference registry: per-run label table + `typedRefText` (the `:cref` wording) |
| `warnings.js` | Build-warning collector (reset per run from `processFile`): unresolved `:ref`/`:cref` and duplicate labels still render/overwrite as before, but are collected and summarised on stderr at end of build; watch mode shows them as an amber dismissible banner (`buildwarnings` SSE event, replayed to fresh connections) |
| `indexing.js` | Back-of-book index: inline `@index[entry]{name=…}` marks (raw-claimed; full makeindex grammar passes to LaTeX verbatim) + `@index{title name intoc}` placement (the `@bibliography` pattern; legacy aliases `:index[…]` / `::Index`). LaTeX → imakeidx (`\index`/`\makeindex`/`\printindex`); HTML → post-pass `buildIndexes` builds letter-grouped linked indexes with §-number locators (`Headings: numeric`) or ordinals. `resetIndexing`/`checkIndexPlacements` called from `processFile` |
| `begin-end-core.js` | Generic, publishable `@begin(name)…@end(name)` extension: tokenizer, block-environment registry (`registerBlockEnvironment`), and the `createBeginEnd(options)` factory. **No LaTeX, no JMarkdown coupling.** |
| `begin-end.js` | Thin JMarkdown layer over `begin-end-core.js`: injects the generic LaTeX fallback, the `Block elements` policy, and the parity environments (`abstract`/`feedback`/`TeX`/`HTML`) |
| `floats.js` | `@begin(figure|table|subfigure|listing)` — captioned, numbered, referenceable floats |
| `theorems.js` | `@begin(theorem|lemma|…|proof)` — thmtools, one shared sequential counter. A proof's ∎ (HTML; the post-processor's `number_theorems`) ends the proof's last paragraph (an HTML comment after it does not count), floated right on its last line where amsthm puts its □: appended after that paragraph it floated out of the proof onto the next paragraph's first line (fixed 2026-10-23, found by Clew-app). A proof ending in anything else (a list, a code block) or with no paragraph keeps it after its last element, and one ending in display maths has it after the display, where the float fell onto what follows. jmarkdown.css places such a ∎ (the owner, 2026-12-02, through Clew-boss): at the bottom right of what it follows — a list's last line, a code block's, a display's, a quote's, a table's last row — with room kept at the right of a list's last item and of a code block, and after a numbered equation, whose number holds the right edge, on a line of its own. After a callout it sits in the box's bottom-right corner, its padding, about half a line below the last line. A ∎ inside a paragraph is untouched. The selectors are Clew-app's preview.css rule's (39d49bd); Clew's pages add preview.css after jmarkdown.css, so its values (a padded `<pre>`) win there and its view is unchanged. A full page only: fragments and LaTeX carry no stylesheet. LaTeX unchanged. Fixtures `features/theorems/proof-ends`, `proof-comment` (HTML only: the comment reaches the .tex as text, raw HTML's known leak) |
| `numbered-environments.js` | `defineEnvironment` honouring `numbered: true`: auto-numbered, cross-referenceable user environments (HTML via the `number_environments` post-processor pass over `.jmd-env` markers; LaTeX via an auto thmtools theorem-like). All env-registration routes funnel through here; `getNumberedSpecs()` feeds the post-processor |
| `equations.js` | `@begin(equation)` — numbered, referenceable display math |
| `alerts.js` | LaTeX rendering of GFM alerts (`> [!NOTE]`) as `tcolorbox` — now unreached: callouts.js claims every `> [!…]` block |
| `callouts.js` | Obsidian callouts `> [!type]` — every built-in type and alias, custom titles, `-`/`+` folds (`<details>`), unknown types as notes, custom types. Ported from Clew-app; HTML byte-identical to Clew's. See "Obsidian callouts" |
| `callout-table.js` | The callout TABLE — built-in types, icons, palette, installed custom types (`applyCustomCallouts`), lookups, `defaultTitle` — importing only `callout-definitions.js`, so code with no engine (Clew's browser bundle, its main process) can share it; `callouts.js` re-exports it. One instance: a table installed here is the one the extension renders with. tests/callouts loads its import graph in a bare VM context to keep it Node-free |
| `callout-definitions.js` | Custom callout type validation + merging (`checkEntry`, `resolveCallouts`) — Clew-app's `custom-callouts.js`, code verbatim |
| `callout-latex.js` | Callouts in LaTeX: a tcolorbox per callout, the Font Awesome icon drawn with TikZ `svg.path` from normalised path data, CSS colours → RGB with the light-page lightness cap |
| `quote-joins.js` | `Joined quotes` (config, header or host; the owner, 2026-11-28, "the middle way", through Clew-boss). **On by default** since 2026-12-01 (the owner: the command line and a book read quotes as Clew does, which sets it on); `Joined quotes: false`, by any route, restores CommonMark's quotes. A plain blockquote ends at its first line with no `>` (up to three spaces before it): CommonMark's lazy continuation, which drew such a line inside the quote, is off — a `blockquote` tokenizer override hands marked's own tokenizer only the leading run of `>` lines; nested quotes alike, so in `> > a` / `> b` the `b` leaves the inner quote and stays in the outer. And a quote or callout with no blank line between it and a paragraph JOINS it: HTML `jmd-joined-before` / `jmd-joined-after` on the `<blockquote>` or the callout's element (last in its class list), `jmd-continued` on the continuation's `<p>`, data-source-line kept; LaTeX no blank line before `\begin{quote}` or after `\end{quote}`, so the paragraph goes on unindented, and after a joined callout's tcolorbox, which ends its paragraph either way, `\noindent` (Clew-boss, 2026-11-28). Only a `paragraph` counts as a neighbour (a tight list item's `text` does not); a blank line is a `space` token between, or a raw that ends in one (a callout's takes its last newline). Flags (`jmd…` token properties) are set by a processAllTokens hook; renderer-only `blockquote` / `paragraph` extensions, which marked tries before any `renderer` override, return false for an unflagged token, so the renderers (index.js's data-source-line one, latex-renderer.js) render it byte for byte and index.js needed no change. Imported by callouts.js, which reads the flags. Off, by any route: byte-identical to the engine before the key, over the corpus and the Signals book. Turned on by default, the same corpus changed only where a quote touches a paragraph — mostly a comment written straight after a quoted passage, which CommonMark drew inside the quote and is now its own paragraph — and the docs, the Clew vault and every other fixture were unchanged. Fixtures `features/quotes/` (latex-compile, both engines); suite `tests/quote-joins/run.sh` (full HTML, each route that sets the key) |
| `tabbing.js` | LaTeX's `tabbing` as a ```` ```tabbing ```` fence or `@begin(tabbing)`: parser, `layoutTabbing` (latex.ltx's tab logic over measured widths), HTML and LaTeX renderers. Ported from Clew-app; HTML byte-identical to Clew's. **No imports** (Clew's browser bundle imports it), so `index.js` registers it. See "Tabbing" |
| `tabbing-page.js` | The page script that lays tabbing out in the browser — `tabbingPageScript()`, shipped as source text, placed by the default template's `{{#Tabbing_script}}`; `docsTabbingLayout()` for `docs/tabbing-layout.js` |
| `inline-footnotes.js` | `[^label: body]` / `[fn: body]` inline footnotes with multi-paragraph support, plus **grouped endnotes**: per-note `(group)` (`[fn(g): …]`), the ambient `@endnoteGroup(name)` directive, and `@endnotes` / `@endnotes(name)` placement. See "Grouped endnotes". A multi-paragraph note is lifted out before parsing and a marker (`\uFDD0FN:label\uFDD1`) left in its place; one in fenced code is the code's text and stays (Pass B skips fences, as Pass A does — still numbering it, so other notes keep their ids), and markdown-demo's code pane puts each note back as written (`restoreFootnoteSource`): both showed the marker (fixed 2026-10-20; docs/footnotes, fixture `features/footnotes/in-code`) |
| `tikz.js`, `mermaid.js`, `mathematica.js` | Diagram / computation directives (TikZ → native `tikzpicture` in LaTeX; Mermaid → cached PDF via mmdc, left out with a build warning naming the diagram when mmdc is missing or fails; suite `tests/diagrams/run.sh`). Each also registers a `@begin(name)` parity handler (byte-identical to its `:::` twin — see "graphics parity" under begin-end); the inline `⟦…⟧` Mathematica form is unchanged. A wolframscript run that fails (a licence refused under load: exit 255 or 40) leaves no output in Mathematica's cache — it wrote straight into `<hash>.txt`, which every later build read as the result, empty, and never asked again (fixed 2026-10-20; the diagrams suite tests it with a stand-in wolframscript). Its cache files are named from `<hash>.m` by changing the extension at the end: the first `.m` anywhere in the path was replaced, so a folder on the way that held one (`my.math notes`) became a folder that does not exist — the block form showed its error box on every build and the inline form stopped the build (fixed 2026-10-22; the diagrams suite's `dot-m-folder` cases). An inline `⟦…⟧` run that fails no longer stops the build: it is marked where it stands (`noteCodeError`, a `jmd-error` span, so the paragraph stays whole, drawn as an error box by html-template.js's page-only `ERROR_CSS`; nothing in LaTeX), warned, and caches nothing (the owner, 2026-10-22: "show an error box"; the diagrams suite's `inline-failed` and `inline-first-failed` cases). The inline renderer finds its result in the cache folder (`cacheDir`), as the block's are: a text result is printed as the block prints its own (`span.mathematica.txt`), where it was an `<img>` of the `.txt` file; a graphic's src is `htmlCachePath`'s, so it resolves from a page written elsewhere (beside the note it is `Mathematica/<hash>.svg`, as before); and `InlineMath`/`DisplayMath`, which read the file's bare name in the working folder and stopped the build, print (fixed 2026-10-22, found by Clew-app; the diagrams suite's `inline-text`, `inline-graphic` and `inline-maths` cases). A result's text is text (the owner, 2026-10-23; `resultHTML`, `resultLaTeX`): in HTML, block and inline, `InlineMath`/`DisplayMath` too, its `&`, `<` and `>` are escaped, where `x<y` showed as `x` and a broken tag; maths in it is unchanged, since MathJax reads the text the browser shows (the owner's notes build `$$…$$` strings). An inline text result, which LaTeX left out, prints there as the page shows it: its maths (`$…$`, `$$…$$`, `\(…\)`, `\[…\]`, MathJax's delimiters) as written, the rest `escapeTexText`'d, so a `_` or `#` in it cannot stop the build; a `\$` outside maths is a dollar, as MathJax reads it. A block's text result prints in LaTeX too, a paragraph of its own (`blockLaTeX`; `DisplayMath`/`InlineMath` as written; `@begin(Mathematica)` alike). A graphic, block or inline, and a failed block are still left out of LaTeX (the diagrams suite's `inline-results-latex`, `block-text`, `block-latex` and `inline-maths` cases). A failed block's error box, TikZ's box copied with its words, said "Error processing TikZ diagram" and opened a "TikZ Error Log": it names Mathematica, and its log opens through a handler of its own, so a page with a failed TikZ diagram too opens each under its own name (fixed 2026-10-23, found by Clew-iOS; the diagrams suite's `block-failed` cases). A failed block is warned, in the inline form's words (`Mathematica failed: …`, `failureMessage`), in both outputs: LaTeX left it out with nothing said (2026-10-23, found by Clew-app; the page is as it was). Its error box's log (the button's `data-log`) says the same, then the run's own log file if one was written, its cache folder written `<cache>` (`withoutCacheFolder`): it held execFileSync's message, the command line, which put the user's folders, base64, into the page (2026-10-23; the diagrams suite's `block-failed-log` and `block-log-file` cases). The inline renderer printed its result's file name on stdout on every build; it prints nothing (2026-10-23). From stdin to stdout the page alone reaches stdout, since index.js sends console.log to stderr then, the inline tokenizer's progress lines with it (the diagrams suite's `stdout` cases) |
| `metapost.js` | `@begin(metapost)…@end(metapost)` block environment (registry-only, no `:::` form). Verbatim MetaPost source, compiled once and cached by content hash under a `MetaPost/` dir next to the source. HTML → `mpost` (`outputformat:="svg"`) → `<img src='MetaPost/<hash>-N.svg'>` (same `{scale/width/embed/empty-cache}` attrs as TiKZ); LaTeX → `mptopdf` → cached PDF via `\includegraphics[max width=\linewidth]` (mermaid's engine-agnostic model — works with the default pdflatex, no luamplib). Compile happens at RENDER time (not tokenize); failures → inline error box (HTML) / dropped + warning (LaTeX), and it compiles in a run folder of its own (figure-cache.js), so a failed run caches nothing. No fixture (needs `mpost`/`mptopdf` + would write a cache dir into the tree) |
| `latex-graphics.js` | An author's image into LaTeX, for every route (markdown `![]()`, `@image`, `@video`'s poster): `\includegraphics`, or — for a remote image, or an image LaTeX cannot read — an SVG, GIF, WebP, BMP, AVIF, TIFF, … (`UNREADABLE`) — with no `.pdf`/`.png` beside it — a `\href` link plus a warning (`latexGraphic`, `resolveGraphic`). `texPath`: a book's author paths, onto the `.tex`'s folder (from real paths, via figure-cache.js `texRelative`) |
| `figure-engine.js` | TikZ and MetaPost drawn IN-PROCESS by mp-tikz-wasm (a release's `dist/`, no npm package), only when asked: `Figure engine: external` (the default — the installed tools, unchanged) `| auto | wasm` with `MP-TikZ dist`; processFile `figureEngine`/`mpTikzDist`, CLI `--figure-engine`/`--mp-tikz-dist`; config or host only (a header's is ignored with a warning). On, index.js parses ASYNC (one conditional line) and this module's walkTokens hook fills each figure before rendering: the TiKZ tokenizer and MetaPost's job factory (`figureJobFor`) leave a `figureJob` on the token instead of compiling; an unfilled job (a synchronous marked_copy parse) falls back to the tools. Renders are keyed by source + the library's fingerprint (index.js + the dist files' sizes), so they never mix with the tools' and a release re-renders cleanly; given `figureFonts`, also by the files the host gives for the families a figure names (each file's name and size), so a render made with the regular face alone is not reused once the host's fonts arrive — a family the folder search answered for (a host that failed) adds nothing, so its key is the key without the option. Fonts a preamble names via fontspec are found in the system font folders and given with `addFiles` (0.4.0 resolves a .ttc's family name, all faces); a host can hand over its own font index instead, processFile's `figureFonts` — a function or an object, family → files (Clew's `familyFiles`), whole families, faces kept in files of their own included (Times New Roman, Georgia, Arial: the folder search by file name finds their regular face alone); set by processFile ALONE (no config key, header or CLI flag), read only by the library (never under `external`); its answer is final, so `[]` hands nothing over and a host's size cap stands, and only a host that fails to answer (throws, or gives no list of files) falls back to the folder search, warned; under `auto` a face still unresolved (`Could not resolve font` in the TeX log) sends that figure to the tools, warned (under `wasm` it is drawn without that face, warned with the faces named — bold and italic used to come out regular unsaid), and so does a file the library's TeX does not have (`! LaTeX Error: File `siunitx.sty' not found` — a package its bundles leave out). Each such warning says what came of the fallback: drawn by the tools, or an error box when they fail too or are not installed. **`wasm` never runs the installed tools** (lualatex, dvisvgm, mpost, mptopdf), on any path — no dist, a library that will not load, a call that throws, an unfilled job: enforced where the tools are called (`figureToolsRefused()` in tikz.js's compile and metapost.js's renderers, ahead of the tools' cache too), and such a figure is `refuseFigure(name)` — `<div class="jmd-error jmd-refused" data-jmd-refused="TiKZ|metapost">[TiKZ figure not drawn]</div>` in HTML (a reader's words; the reason is the warning's), nothing in LaTeX, a warning. A full page holding any refusal marker (this, or note code refused) gets a quiet style for it (`REFUSAL_CSS`, html-template.js), appended to that page's stylesheet only — jmarkdown.css is inlined in every page, so a rule there would have changed them all. Clew's restricted vaults rely on it. The suite's strict cases (stand-in tools that log any run, fake dists that will not load or throw) need no release. MetaPost's LaTeX PDF is two library calls (eps, then `latex(… output:'pdf')`). The instance is disposed after the parse (`withFigureEngine`), recreated every 100 compiles; `process.exitCode` is preserved around every call. A host with no file system to load a dist from (the iPad's browser worker; Clew-boss, 2026-10-20) hands over its own copy before the build: `setFigureLibrary({ load, fingerprint, bundles? })` — `load()` gives the module, renders are keyed by `fingerprint` (`distFingerprint(dist)` is a dist's own, so the same library under it gives the same cache keys as the path), and the bundles are `bundles`, else DEFAULT_BUNDLES and opentype; it stands in for, and wins over, `MP-TikZ dist`; a malformed one is ignored, warned during the build; each call forgets what came from the library before (its module, instance, fingerprint, the fonts and files handed to it), so the last one set — or with null the dist — is the one a build uses. The host calls it itself — the iPad's worker does, before processFile — so index.js has no option for it (Clew-boss, 2026-10-20: the conservative choice). Absent, nothing changes. Suite `tests/figure-engine/run.sh` (needs `MP_TIKZ_DIST`, else skips) |
| `figure-cache.js` | Where an output refers to a file the engine cached (mermaid, MetaPost, TiKZ, Mathematica): `texCachePath` relative to the `.tex`'s folder, counted from REAL paths at both ends (TeX climbs `..` physically, so a lexical count missed when a symlink stood on either side: an output under os.tmpdir() — `/var` is `/private/var` — or a linked vault; on stdout absolute, with a warning); `htmlCachePath` relative to the HTML output's folder, also between real paths (the ends can arrive by different routes — the output via the working directory, which Node reports real, a configured cache as written — and a lexical count climbed to the root); a split book's master-relative, for book-pages.js to rebase; on stdout the note's. `cacheDir(kind)`: `<Cache directory>/<kind>/` — the `Cache directory` config key (config or host only; a header's is ignored with a warning; relative → the working directory), else beside the note (a book's: the master) as always. Every kind uses it: mermaid, MetaPost, TiKZ, Video posters (now an absolute cache path, printed via texCachePath), Mathematica. `Copy figures` (config or host only, default off): with an output file, every cached file the output refers to is copied — when missing or different, never deleting — into `<output without extension>-figures/<kind>/` (a split book's: beside the pages' folder), marked with `FIGURES_MARKER` (`.jmarkdown-figures`), and the output refers to the copy; a same-named folder without the marker is left alone (warned; the output refers to the cache). A host sets both per build with processFile's `cacheDir` / `copyFigures`, the CLI with `--cache-dir` / `--copy-figures` (process and watch), over the config files' values. Beside the note both give `<kind>/<file>`, as before. Known gap: a split book built with `--fragment` (written as one page) keeps master-relative srcs. `compileInRunDir`: every figure (MetaPost, TiKZ, mermaid, video posters) compiles in a fresh `.run-*` folder inside its kind's folder and only its own outputs are renamed into place, so a document's side writes (MetaPost `write`, `\openout`) and a failed run never reach the cache, and concurrent builds never read a partial file. `{empty-cache}` still empties its whole kind's folder (the owner is deciding its semantics; branch `empty-cache-per-diagram` holds a per-diagram version) |
| `media.js` | `@image(path)[alt]{attrs}` / `@video(path)[alt]{attrs}` — images and video in both formats. One semantic attribute vocabulary (`width`/`height`/`scale`/`align`) translated per format, `tex-`/`web-` scoped overrides, everything else passed through as HTML attributes. Video degrades in LaTeX under `Video mode` (link · embed · attach · poster) |
| `strategic-form-games.js` | Game-theoretic payoff matrix directive |
| `marked-extended-tables-headerless.js` | Custom table tokenizer (auto-flips `tabular`→`longtable` past 20 rows; also the seed for the future `:::grid` directive) |
| `citations.js` | Compile-time citations (`Resolve citations`): parse-time `\cite`-family inline tokenizer + `@bibliography` block extension (legacy alias `::Bibliography`) |
| `pandoc-citations.js` | **Opt-in** (`Pandoc citations: true`) pandoc citation syntax — `[@key]` / `@key` / `[-@key]` — as a second front end: the tokenizer *translates* to the equivalent `\cite` command and reuses `renderCiteCommand`, so all three back-ends serve both syntaxes unchanged |
| `bib-attachments.js` | Reads the raw `.bib` for a reference's **attachments** (BibDesk `Bdsk-File-N` — base64 → binary plist → `relativePath` + macOS bookmark — and the JabRef/Zotero `file` field), resolving each to an absolute path. Consumed only by `\citefile`; includes a minimal `bplist00` reader (no new dependency) |
| `bibliographies.js` | Which `.bib` files a document draws on — the configured `Biblify.bibliography`, then the header's `Bibliography:`, each a list — in order (a later file wins a key), merged; the shadowed-entry warning; the merged `<output>-bibliography.bib` for bibtex (on a repeated key) and the runtime client. See "Several bibliographies" |
| `biblify-compile.js` | Compile-time citation resolver: cheerio post-pass (HTML only) porting the runtime Biblify client — indexes `.bib`, resolves placeholders via `citation-js` + CSL, assembles bibliographies |

## Processing pipeline (in order)

1. CLI parsing (Commander.js).
2. Configuration loaded by `configManager` (global `~/.jmarkdown/config.json` → project `./.jmarkdown/config.json` → file metadata header, highest priority).
3. Extension and directive registration on both `marked` and `marked_copy`.
4. YAML metadata header parsed and stripped; may trigger dynamic loading.
5. `processFileInclusions()` expands `<<include>>` directives.
6. `preprocessFootnotes()` resolves ambient endnote groups (`@endnoteGroup`) and extracts multi-paragraph inline footnotes.
7. (HTML, non-fragment only) source-position stamping for inverse search.
8. (LaTeX only) `marked.use({ renderer: latexRenderer })`.
9. `marked.parse()` — the main parse/render pass.
10. Output divergence:
   - **LaTeX:** write `.tex` directly, no post-processing.
   - **HTML:** cheerio post-processing → template wrapping → inverse-search script injection → js-beautify → write `.html`.

## Book mode (`book.js`)

Phase 1 of `docs/dev/book-mode-engine.md` (the plan; `§7` the owner's
decisions). A build is a BOOK when its chapters are named — by a host through
processFile's `chapters` option (Clew reads its master note's `chapters:` and
passes paths), the CLI's repeatable `--chapter`, or the master's own
`@chapter+(path)` lines (text between them stays in the flow, in no chapter).
Otherwise `prepareBook` returns null and NOTHING changes (every single-file
golden is untouched).

- **Assembly** (`prepareBook`, called from index.js after the master's header):
  each chapter's front matter is stripped (`splitChapterHeader`, the master's own
  detection rules) — whitelisted keys (Bibliography, Packages, LaTeX preamble,
  Lang, Math macros) kept on the chapter, any other ENGINE key warned ("this
  chapter sets `X` — a book takes that from its master") unless its value is
  the one the book uses — the master's, else the default (the owner,
  2026-10-04). `sameAsBook` reads it as the engine does: mergeMetadata merges
  the key, in its engine spelling, into a COPY of the book's config, so `True`
  matches `true` but `yes` (false to the engine) does not; a key the copy gains
  must equal what `getMeta` reads in its place. Its own data (title, status,
  aliases, tags, unknown keys) is never warned. Title rule: first `#`
  heading, else front-matter `title`, else the file name, inserted as `# …`;
  text before the first `#` and a second `#` are warned. A chapter's `[[file]]`
  inclusions resolve against ITS folder. Chapters are joined between marker
  lines (`<!-- jmd:chapter N -->` … `<!-- jmd:end-chapter -->`); a master
  naming no `Document class` becomes `book`. The master's `@bibliography` and
  `@index` placement lines (and `::Bibliography`/`::Index`; not in code
  fences) are moved after the LAST chapter, in the order written
  (`takeBackMatter`; the owner's D11) — however the chapters were given: with
  host-given chapters the master's whole text is the prelude, and its closing
  `@bibliography` used to land before `\chapter{…}` (References on page 1,
  every citation "?").
- **Per-chapter lexing** (`provideLexer` → `BookLexer`): each chapter is lexed
  on its own, so marked-footnote keys `[^1]` per chapter (one combined lex gave
  the second chapter the first's note) and each chapter's notes list at its end.
  marked-footnote's per-instance state (a flag, a running counter, one REUSED
  footnotes token) is reset between chapters (`resetFootnoteState`,
  `settleFootnotes` copies the token).
- **Warnings name `chapter:line`** (warnings.js `setWarningLocation`): set while
  lexing (block phase: the chapter; inline phase: the block's line), walking
  (the `bookWalk` walkTokens hook, registered AFTER the lint so it runs first),
  and rendering (`provideParser` renders one top-level block at a time), and in
  the HTML post-pass (`placeWarningsAt($, el)`: the element's chapter and the
  nearest stamped block's line — duplicate labels, unresolved `@ref`s, missing
  citation keys). Lines are the chapter FILE's (stripped front matter added
  back, an inserted title taken away). marked-footnote's reused footnotes
  token absorbs a chapter's leading blank line into its `raw`;
  `settleFootnotes` trims it, or every later chapter's lines run one high. In a book a repeated message is given once, at its first place.
  HTML blocks carry `data-source-line` (chapter lines; whole-stream source
  positions and the inverse-search script are off in a book).
- **Paths (G10)**: `bookWalk` rebases a chapter's relative link/image/`@image`/
  `@video` paths onto the master's folder; a link to another chapter's FILE
  becomes a chapter link (`#jmd-chapter-N`; LaTeX `\hyperref` to the chapter's
  `\phantomsection\label`). Known limit: a file a chapter INCLUDES from a
  subfolder has its paths resolved against the chapter's folder, as any
  inclusion's are against its includer. Each output then reads them from
  where it is read: a split book's pages from their folder (book-pages.js),
  and a book's LaTeX from the `.tex`'s folder, since LaTeX runs there and
  kpathsea never searches TEXINPUTS for a `./`/`../` name (`texPath`,
  latex-graphics.js — markdown images, `@image`, `@video`'s file and poster,
  embeds; a host builds into `build/`). A book on stdout keeps the master's
  paths, with a warning; single files print their paths as given. Mermaid's
  and MetaPost's cached PDFs, single file or book, are printed relative to the
  `.tex` too (`texCachePath`; they used to be absolute, naming the user's
  folders in the `.tex` and in a pdfLaTeX PDF's `/PTEX.FileName`).
- **Numbering** (`Numbering:` in the master's header — its key matched loosely,
  so YAML's `numbering:` counts, in a book only — or processFile's `numbering`
  option): `per chapter` (the default — Figure 2.3, as the book
  class numbers) or `continuous`. HTML: the post-processor's `numberer($)` gives
  figures, tables, listings, theorems, equations and numbered user environments
  `chapter.n`, the chapter being the count of numbered `h1`s before the element
  (outside a book it is the old plain counter, so single files are unchanged).
  LaTeX: theorem-likes get `numberwithin=chapter` (`numberWithinChapter()`, read
  by theorems.js and numbered-environments.js); `continuous` adds
  `\counterwithout` for figure/table/equation; minted's `listing` counter is
  per-document by default, so latex-template.js puts it `\counterwithin` chapter
  (guarded by `\ifcsname c@listing`) for a per-chapter book and out of it for a
  continuous one. The suite compiles both PDFs and checks they agree with the HTML.
- **Footnotes** (HTML; plan §5 item 4): classic `[^a]` notes already close
  their chapter (per-chapter lexing). Inline `[fn: …]` notes do too, numbered
  from 1: the renderer files a note under `currentRenderChapter()` (set by
  `parseBook`), the chapter's end renders a placeholder
  (`chapterNotesPlaceholder`), and `fillEndnotes` puts that chapter's list
  there, with an `h2` heading, since `#` is the chapter's. A book that uses
  any grouping or `@endnotes` placement keeps the author's layout, as in one
  document; an ambient `@endnoteGroup` ends with its chapter, and a
  multi-paragraph note never runs across a boundary. `scopeChapterFootnotes`
  (the post-processor's last pass) prefixes `ch<N>-` to the ids of every note
  listed in its chapter and referred to only from there, with their refs,
  backrefs and `aria-describedby`. A note listed elsewhere keeps its ids.
  LaTeX: `\footnote`, numbered per chapter by the class; a classic note
  referred to twice keys its `\label` by chapter. HTML still gives classic and
  inline notes two lists, each from 1, where the PDF numbers them as one
  sequence — as a single file does.
- **Bibliographies** (plan §6): a chapter's `Bibliography:` adds its files
  after the master's, in book order, resolved against the chapter's folder
  (`bibliographies.js` `namedFiles`, origin `chapter`) — one set, so every
  consumer (compile-time HTML, natbib, the runtime client, `\citefile`) sees
  the book's. Two files that disagree on a key are warned naming their
  chapters; a `\cite` of a key that only ANOTHER chapter's files hold is
  warned at the citation (`warnCrossChapterCitations`, from
  `renderCiteCommand`). One References list, the master's `@bibliography`; a
  chapter's own is warned and ignored. In LaTeX a book whose chapters add files
  always gets the merged `<output>-bibliography.bib`, since the chapters'
  files sit off bibtex's search path.
- **One preamble** (`bookPreamble`, once a build): the chapters' `Packages`
  and `LaTeX preamble` follow the master's, in book order, each name or line
  once (YAML dressing — `[…]`, `- `, quotes, `|` — taken off). A chapter line
  that defines a command or environment the master or an earlier chapter
  defines differently is left out and warned at that chapter
  (`warnPreambleClashes`, from latex-template.js): a second `\newcommand`
  stops LaTeX. Only one-line definitions (braces balanced) are checked. The
  LaTeX-export lint counts the chapters' packages and definitions as loaded.
- **Math macros** (`chapterMacros`, as each chapter is read): a chapter's own
  lines, less those the master's hold, are defined at its START — HTML a hidden
  `div.math-macros` inside its section (the master's block's twin); LaTeX each
  as `\providecommand{\X}{}\renewcommand{\X}…` (`\DeclareMathOperator` via
  `\operatorname`), so a name already defined can't stop the build. One macro
  set for the whole book: a chapter that defines a name differently from the
  master or an earlier chapter is warned, since its definition carries on.
  The lint counts the chapters' macros.
- **Languages** (a chapter's `Lang`, else the master's; book builds ONLY —
  the owner, 2026-10-04): HTML puts `lang` on a chapter's section where it
  differs from the master's. LaTeX loads babel once a book's languages need it
  (`bookBabel`: the chapters' then the master's, main last; a book wholly in
  English loads none) and wraps a differing chapter in `otherlanguage*`, whose
  star keeps headings in the book's language. A tag babel doesn't know, or
  Cyrillic/Greek under pdfLaTeX, is warned at its chapter. Smart typography
  takes the language's quotation marks (`currentLanguage()` →
  smart-typography.js `QUOTES`: „…“ de, «\u00A0…\u00A0» fr, …); English, and
  every single file whatever its `Lang`, keep `educate()`'s.
- **`<style>`** (`scopeChapterStyles`, before the post-processor hoists body
  styles into the head): a chapter's CSS is nested under its section's id
  (`scopeCss`: `h1 {…}` → `#jmd-chapter-2 { h1 {…} }`, `body`/`html`/`:root`
  → `&`), global at-rules (`@font-face`, `@keyframes`, `@import`, …) kept
  outside. LaTeX: every `<style>` element is left out (latex-renderer.js
  `html`, single files too).
- **Split layout** (`book-pages.js`; `HTML layout: split` in the master,
  processFile's `htmlLayout`, the CLI's `--html-layout`; `pages` accepted;
  default `single`): AFTER the whole post-process — so every number, label
  and citation is the book's — the one document is cut into
  `<output without extension>/`: `index.html` (the master's own text, with a
  contents list where the chapters stood), `<chapter file>.html` per chapter
  (previous / contents / next above and below, `<title>` "Chapter — Book"),
  `references.html` (the master's `@bibliography`, which a book wraps in
  `section.jmd-book-references`) and `index-terms.html` (its `nav.index`).
  Every page keeps the head, the master's macros and the closing scripts; a
  chapter's scoped `<style>` (`data-jmd-chapter`) only its own page. Links to
  an id on another page become `page.html#id`; a relative URL (base: the
  master's folder) is rewritten from the page's folder. processFile returns
  `pages`. No output file, or `--fragment`, falls back to one page with a
  warning; runtime citations warn (each page would list only its own).
- **Output**: HTML wraps each chapter in `<section class="jmd-chapter"
  id="jmd-chapter-N" data-chapter data-file>`; LaTeX's `#` headings are its
  `\chapter`s. Suite: **`tests/book/run.sh`** (gating; HOME isolated).
- **LaTeX include layout** (`book-latex.js`; `LaTeX layout: include` in the
  master, processFile's `latexLayout`, the CLI's `--latex-layout`; default
  `single`, byte-identical): the master `<output>.tex` (preamble, the master's
  own text, back matter) `\include{<name>-ch-N}`s one `<name>-ch-N.tex` per
  chapter (a name `\include` can take: spaces and the like become hyphens).
  The chapter renderer (book.js) brackets each chapter's LaTeX with
  `%% jmd:include-start/end N` lines ONLY in this layout, and the writer cuts
  at them; a fragment or stdout build writes one .tex, brackets removed, with
  a warning. A full run gives the single .tex's words, but `\include` starts
  each chapter file on a fresh page, so the master's text between chapters
  (and text before a chapter's first `#`) sits on a page of its own.
  `includeOnly` / `--include-only <chapter>` (repeatable: a chapter's path as
  handed in, its file name or its number; unknown names warned) writes
  `\includeonly{…}` for a proof — LaTeX keeps the other chapters' numbers from
  the last full run's .aux. processFile returns `latexFiles`.
- **Book map** (`book-map.js`; processFile's `bookMap: true`, the CLI's
  `--book-map`; off by default, nothing computed otherwise): after the
  post-processor's one numbering pass, every label with the number its
  references print, in CLEW's own book-map shape so Clew's parity scenario can
  compare them field for field — `{ numbering, labels: { <label>: { number
  (null where @ref prints ??), type (@cref's word), kind (the environment's
  name, 'heading', 'footnote' or 'plain'), file (the chapter path as handed
  in; the master's own name for its text), line (in that file; a note's label
  takes its reference's line), id } } }`. Returned by processFile and written
  as `<output>-bookmap.json`; HTML builds only (LaTeX warns and writes none).
- **A contract with Clew's print PDF** (Clew-app, 2026-10-10): its whole-book
  print relies on these selectors — `section.jmd-chapter`,
  `section.jmd-book-references`, `nav.index`, and `h1.unnumbered` (a further
  numbered `#` inside a chapter breaks the page: `section.jmd-chapter > h1 ~
  h1:not(.unnumbered)`). Never rename or restructure them without telling
  Clew-app first.

## Watch mode (`jmarkdown watch <file>`)

Live rebuild + browser reload for authoring, built on the one-shot CLI rather than
an in-process loop. Full architecture, design rationale and gotchas: the
**`jmarkdown-watch-mode`** skill (`.claude/skills/jmarkdown-watch-mode/`).

## Critical conventions and gotchas

### Output format is dispatched via `global.isLatex`
Set once in `index.js` from `--to latex`. Renderers branch on `global.isLatex` to emit either HTML or LaTeX. New extensions with visible output should handle **both** branches; if a directive should suppress output in LaTeX, return `''` (don't leak HTML markup — see how `classAndId` does it).

### Two marked instances
`marked` is the main parser. `marked_copy` is for parsing markdown produced inside `<script>` blocks or function extensions, to avoid state contamination. `registerExtension(s)` in `utils.js` installs on **both**. Some extensions (footnotes, script blocks, TiKZ, Mathematica, markdown-demo, source positions) are deliberately installed only on `marked`.

### Directive framework
New directives go through `createDirectives()` in `extended-directives.js`. Three levels: container `:::`, block `::`, inline `:`. Multi-level forms (3–8 colons) are registered for nesting.

- **Naming:** Proper-noun capitalisation — `:TeX`, `:HTML`, not `:tex` / `:html`. Stay consistent.
- **Custom tokenizers** suppress marked's lexer on the directive's content. Use this only when needed — e.g. `:::TeX` uses an empty custom tokenizer so raw LaTeX (with `$`, `_`, `\`) is preserved verbatim. `:::HTML` deliberately omits one so markdown prose gets processed.
- The asymmetry between `:::TeX` (no markdown processing) and `:::HTML` (markdown processing) is **intentional**. Don't try to unify it.

#### Successor syntax: `@name[…]` / `@name+[…]` (single-shot directives)
A migration is **in progress** to retire the colon framework in favour of the `@`
sigil, unifying directives and named environments onto **one registry** (the
begin-end `registerBlockEnvironment`). New single-shot forms parallel the colon
levels, decided by a trailing `+`:

- `@name[text]{attrs}` — **inline** (parity with `:name`; a marked inline
  extension → placed inside the enclosing `<p>`, default `<span>`).
- `@name+[text]{attrs}` — **block** (parity with `::name`; a *line-anchored* marked
  block extension → a top-level element, never in `<p>`, default `<div>`). The
  `+` is the only difference; a `+`-form mid-sentence is left literal (block
  placement only works at a line start — marked fixes paragraph boundaries before
  inline runs). `@begin(name)…@end` remains the container form.

A third call-shape adds a **mandatory argument slot**, opt-in per handler
(`arg: true` in its registry entry): `@name(arg)[text]{attrs}` and
`@name+(arg)[text]{attrs}`, reaching the handler as `ctx.arg` (raw, unparsed). It
is for the one operand a directive can't do without — `@image(path)`,
`@video(path)` — so the call reads as a call rather than as a `{src=…}` attribute
among optional ones, and it matches the `@endnotes(name)` / `@endnoteGroup(name)`
parenthesis already in the language. Opt-in because a parenthesis is ordinary
prose: an unregistered name, or a registered one that didn't ask, still leaves
`(an aside)` alone (`@begin(name)` has no arg slot — its parentheses name the
environment). The block `start()` checks the registry before reporting a `(`
opener, keeping the anti-shredding rule.

`createAtInline`/`createAtBlock` live in `begin-end-core.js` (generic, sharing the
registry); the JMarkdown layer (`begin-end.js`) registers the handlers. The
**block-level `::` distinction is dropped** — the `+` recovers block placement
per-call instead (the old block level was inline content + block placement, used
~4× in real content). `ctx.text` is the raw bracket (handlers like cross-refs use
it; others use parsed `ctx.inner`); `ctx.inline`/`ctx.block` flag the form.

**Disambiguation rules (inline form):**
- A **bracket form** (`@name[…]`/`@name{…}`) is a directive anywhere; a **bare**
  `@name` (no bracket) is a directive **only if the name is registered** — so
  prose `@`-words aren't eaten. (Block bare `@name+` needs no registry gate: the
  `+` and line-anchor already disambiguate.)
- A `@` **glued to a word char** (`user@host`, `me@x.com`) is never a directive.
  Enforced in the tokenizer by reading the previous token's trailing char (the
  `start()` regex is restrictive — `(?<!\w)@` — to avoid splitting a valid email
  and starving marked's autolinker, but that gate alone is insufficient because
  other extensions break the text at the `@`; the prev-token check is the
  backstop).
- A `@name+[…]` block form that reaches the **inline** pass was not at a line
  start, so it is **misplaced** → a build warning + a visible `jmd-error` marker
  (HTML) / nothing (LaTeX). This is detectable precisely because the block pass
  runs first and would have claimed a correctly-placed one (the inline pass can
  do the context-sensitive check the block pass can't).

**Additive migration — status.** The `@` forms are now a **complete superset** of
the colon framework; `:`/`::`/`:::` stay fully live alongside. Shipped, all verified
byte-identical to their colon twins where one exists:
- Cross-refs `@span`, `@ref`/`@label`/`@cref`/`@Cref` (reuse the EXACT post-processor
  markers / native LaTeX commands).
- All container parity envs (`@begin(TeX|HTML|abstract|feedback|print|web)`), graphics
  (`@begin(TiKZ|mermaid|Mathematica|metapost)`), floats/theorems/equations/numbered
  envs, comment/optionals; the inline `@TeX/@HTML/@print/@web` forms.
- **Slice A (this pass):** the `.name`/`<name>` **override sigils** now work on the
  single-shot forms too — `@.name[…]`/`@<name>[…]` (inline) and `@.name+[…]`/
  `@<name>+[…]` (block), parity with `@begin(.name)`/`@begin(<name>)` (only the
  `createAtInline`/`createAtBlock` tokenizers changed; `renderGeneric*HTML` already
  honoured `override`). Ported the last colon-only directives:
  `@begin(markdown-demo)` (reuses the demo tokenizer/renderer verbatim, `'\n'`+body
  shim so the renderer's leading-blank `shift()` lands right), `@begin(source)` +
  inline `@target[…]`, `@begin(title-box)` (reuses
  its tokenizer/renderer verbatim), and the six title-page directives —
  `@title+/@subtitle+/@author+/@institution+/@date+` (block `<div>`s) and inline
  `@today` (`institution` does `\n`→`<br>` on the raw bracket; the others match the
  colon output). All registered at module scope in their existing files, so **no
  `index.js` edit** and — being `@`-dispatched — order-independent.

  **Their LaTeX (2026-10-11):** feedback, sources/targets, markdown-demo,
  title-box and the title page used to write their HTML into the `.tex`, in both
  syntaxes. Each now has a LaTeX rendering of what its HTML shows: feedback a bold
  label over the body; a source's content moved to its targets by a
  processAllTokens hook that links each target token to its parse's first source
  (`linkSourcesAndTargets`, sources-and-targets.js — the DOM pass that moves it in
  HTML never runs for LaTeX; the links live on the token tree, so nothing carries
  between builds; suite `tests/sources-targets`), block content in a table cell set
  in a minipage; markdown-demo the code as a minted listing, then the output, stacked;
  title-box a breakable titled tcolorbox; the title page a line each, sized as the
  stylesheet sizes it, `@today` its text. HTML unchanged. Fixtures:
  `at-directives/at-feedback`, `at-sources-targets-moves`,
  `at-markdown-demo-types`, `at-title-box-forms`, `at-title-page-lines`, and .tex
  goldens on the older at-* fixtures. **One title (the owner, 2026-10-11, "match
  the HTML"):** a full LaTeX document whose body prints its own title (any form of
  the title directive) gets no `\maketitle` — the HTML shows a `Title` header only
  as the page's `<title>`, so it showed one title where the PDF showed two.
  `\title`/`\author`/`\date` and the PDF metadata stay; a book's master too; a
  header-only document is unchanged. `bodyPrintsTitle(body)`
  (additional-directives.js) answers from the finished body — the title lines
  rendered this build that are IN it — so a title dropped from LaTeX (inside
  `@begin(HTML)`) doesn't count and nothing carries between builds. Fixtures:
  `tests/latex-document/title-page-body`, `title-page-dropped` (latex-compile
  reads the PDF: one title).

  **`LaTeX maketitle`** (config key, default off; the owner, 2026-10-20 — Clew
  turns it on): the body's FIRST title block — title-page lines one after
  another, blank lines allowed, at the document's top level, holding a title —
  becomes `\title{…}` `\author{…}` `\date{…}` and `\maketitle` where it stands.
  A subtitle is a `{\large …}` line in `\title`, an institution goes under its
  author, authors are joined with `\and`, and a part the block lacks is written
  empty (`\author{}`, `\date{}`: the HTML shows none); a header `Title` with no
  `Date` gets `\date{}` too. `markTitleRun` (a processAllTokens hook) finds the
  block before anything renders; its last line writes it, the others nothing.
  Every other title line stays a line: a second block (`\maketitle` works
  once), a block with no title, one nested in a container, a book chapter's
  (book.js's `jmdChapter` edges). Inline code in the block is marked
  `jmdArgument`, so latex-renderer.js sets it as in a heading (`headingCode`).
  A header with no `Title` takes the PDF's Title
  (`pdftitle`) from the block (the owner, 2026-10-20): the title's text,
  without formatting, notes or the subtitle (`pdfTitleText`, from the tokens:
  hyperref reads `\mintinline` as letters); `pdfauthor` stays the header's.
  A `%` in the block's parts is written `\%` (`escapeArgumentPercent`).
  Off: byte-identical. Fixtures:
  `at-directives/at-title-page-maketitle`, `tests/latex-document/title-maketitle`,
  `title-maketitle-header` and `title-maketitle-pdftitle` (latex-compile reads
  the PDFs, and pdfinfo's Title), and the book suite's `maketitle/*`.

  **Still to do:** the `:`→`@` **content codemod** + converting docs/fixtures (Slice B);
  **deleting `extended-directives.js`** and all colon wiring (Slice C — needs the book
  converted first; also drops the dead, uninstalled `plaintext`/`pass_through`).
  `classAndId` is not a colon directive and stays.

Fixtures: `tests/features/at-directives/` (`at-forms`, `at-disambiguation`,
`at-sigils`, `at-markdown-demo`, `at-sources-targets`, `at-title-box`, `at-title-page`).

### Named block environments (`@begin(name) … @end(name)`)
An alternative to the colon-counted container directives. Because the closer *names* what it closes, blocks nest by name — no colon counting, and no renumbering when you wrap or insert a block. Purely **additive**: the `:::name … :::` directives are unchanged. The `@` sigil follows texinfo's `@example … @end example` convention and is otherwise unused in JMarkdown.

**Two-file architecture (rip-out boundary):** `src/begin-end-core.js` is the generic, publishable extension — the tokenizer, the **block-environment registry**, generic `div`/element HTML, and the `createBeginEnd(options)` factory. It contains **no LaTeX and no JMarkdown coupling** (the word `latex` appears only in comments); `createBeginEnd()` with no options is a complete standalone marked extension. `src/begin-end.js` is the thin JMarkdown layer that injects all the project/format specifics — so the core can be published to npm by dropping `begin-end.js`. (The older hand-stripped `marked-named-blocks/` copy predates this split; converge it onto `begin-end-core.js` when publishing.)

- **Syntax:** `@begin(name)[label]{attrs}` — `()` = name, `[]` = optional text/label, `{}` = attributes (parsed with `attributes-parser`, same as directives). Closer is bare `@end(name)` (name required, no args).
- **Generic rendering, any name:** LaTeX is always `\begin{name}[label]…\end{name}`. HTML renders the name as either `<div class="name">` or an element `<name>`. Under the default policy the choice is: a name that is a **known HTML block-container element** (`aside`/`section`/`article`/`nav`/`header`/`footer`/`main`/`figure`/`blockquote`/`details`/`summary`/`dialog`/`address`/`form`/`fieldset`/`hgroup`/`search`/`figcaption`/`div`) → that element (so authors don't annotate the semantic containers); else a **hyphenated** name → custom element (matching the HTML spec, where a valid custom-element name must contain a hyphen); else → `div.class`. The known-element set (`BLOCK_CONTAINER_ELEMENTS` in `begin-end-core.js`, matched case-insensitively) is consulted **only for the block forms** — an inline `@name[…]` keeps the plain hyphen rule since a block element can't sit inside its `<p>`. Override per block — `@begin(.name)` forces a class, `@begin(<name>)` forces an element — or document-wide via the `Block elements` metadata/config key (`hyphenated` default · `all` always-element · `none` always-div; `all`/`none` bypass the known-element list, and per-block sigils win over everything). In div mode the name merges into any author `class`. The author supplies the matching CSS / `\newenvironment`; JMarkdown invents no meaning for the name. **LaTeX is unaffected** by any of this — the div/element distinction is HTML-only. Caveat: a known-element name that is also a TeX command (`section`) can't compile as a LaTeX environment (the `\begin{name}` guard sees it "defined"), so dual-output fixtures should avoid those names (or opt out of the `.tex` golden — `tests/features/begin-end/html-elements.jmd` is HTML-only for this reason).
- **Attributes are serialized by `attributesHTML`** (begin-end-core.js), not
  attributes-parser's own `toString()`, which writes a string value unescaped —
  `{title='say "hi"'}` ended the attribute at the inner quote and spilled the rest
  into the tag (fixed 2026-10-04). Same output for every ordinary value; `&` and `"`
  escaped. Used by the generic `@` block/inline renderers, `@span` and the colon
  directives (extended-directives.js). Fixtures: `features/escapes/attributes`
  (HTML only), `features/code/html-specials` (code spans, HTML + tex).
- **Registry:** `registerBlockEnvironment(name, handler)` (from `begin-end-core.js`) maps a name to a handler the renderer consults before the generic fallback. A handler is `{ mode?, tokenize?, html, latex?, render? }` — `mode` is `'markdown'` (default) · `'verbatim'` · `'custom'` (gets a `tokenize(body, token)` hook with lexer access); `html` is the one required renderer, `latex` (or any other format key) is optional and additive, `render` is a format-independent alternative. Output dispatch is one latex-free line: `handler[format] || handler.html || handler.render`, with `format` from the injected `getFormat()` (default `'html'`). A handler with only `html` therefore renders its HTML in LaTeX mode too — which is how `abstract`/`feedback` work: their shared bodies branch internally (see Parity). The handler-level `mode` answers the old "content modes" question; `ctx.attrs` is an `attributes-parser` result in both routes, so `attrs?.include` works identically. The registry is module-level, so any module registers independently of where the extension is built.
- **Parity:** four names mirror existing directives exactly, so `@begin(x)` ≡ `:::x`: `abstract`, `feedback`, `TeX` (verbatim, LaTeX-only), `HTML` (markdown, HTML-only). They are **registered from `begin-end.js`** (the JMarkdown layer); `abstract`/`feedback` reuse the render bodies exported from `additional-directives.js` (no drift). `renderAbstract` branches to LaTeX's standard `abstract` environment (HTML keeps the labelled div); `renderFeedback` gives LaTeX a bold "Feedback" label over the body (no standard LaTeX env; kernel commands only). `TeX`/`HTML` are expressed as split `html`/`latex` renderers.
- **comment / optionals parity:** `createMultilevelOptionals` (`metadata-header.js`) registers each optional name (including `comment`) into the registry alongside its `:::` directive, so `@begin(comment)` honours the same include/exclude rule and **hides by default** — closing the footgun where it would otherwise fall through to the generic renderer and *show* a private note. HTML is a bare passthrough of the parsed body; LaTeX restores a trailing block separator (the core trims `ctx.inner`, fine for wrapped envs but not for this passthrough).
- **game parity:** `strategic-form-games.js` registers `@begin(game)` as a `mode:'custom'` handler that **reuses the `:::game` directive's own tokenizer and renderer verbatim** (same functions, the strongest no-drift form). The `tokenize` hook normalises the body to container shape (`'\n' + body.replace(/\n+$/, '')`) so the tokenizer sees byte-identical input to `:::game`, and sets `token.meta.name`; the renderer is called with the active parser as `this` and already branches on `global.isLatex`, so one format-independent `render` covers both outputs. `@begin(game)` output is byte-identical to `:::game` (verified for labels and `{math=all}`).
- **graphics parity:** `tikz.js` / `mermaid.js` / `mathematica.js` each register `@begin(TiKZ)` / `@begin(mermaid)` / `@begin(Mathematica)` the same way — a `mode:'custom'` handler reusing the directive's own tokenizer + renderer verbatim (each builds a marker-less instance, e.g. `createTiKZ()`, at module scope; imported already by `index.js`, so registration fires with no `index.js` edit and, being `@begin`-dispatched, order-independent). `token.attrs` (from `{…}`) is the same `attributes-parser` object the `:::` path uses, so `scale`/`width`/`embed`/`output`/`empty-cache` flow through unchanged. Body-normalisation shims: TiKZ + Mathematica use the game shim (`'\n' + body.replace(/\n+$/, '')`); **mermaid uses `'\n\n' + …`** because `:::mermaid` never actually invokes its tokenizer (`createToken` files a container body as a `text` token → only `header text`), so its `token.text` keeps a leading `\n`, and the `@begin` path (which *does* call the tokenizer, stripping one `\n`) must pre-pad two to land on the same text — a beautify-visible difference inside `<div class="mermaid">`. Verified byte-identical: TiKZ LaTeX + HTML (same SVG cache hash), mermaid HTML, Mathematica HTML incl. attrs + `DisplayMath` `$$`-wrap. `beginEnd` is registered on `marked` only, matching the `:::` originals' `marked`-only registration (so `marked_copy`/script-generated markdown is unaffected, as before). Fixtures: `features/tikz-diagrams/at-diagram` (`.tex`), `features/mermaid/at-diagram` (`.html`); Mathematica has no fixture (every path needs `wolframscript`). The inline `⟦…⟧` Mathematica form is deliberately out of scope (not a colon directive).
- **metapost (`metapost.js`):** a NEW `@begin(metapost)` env with no `:::` twin — so it's written natively (not a port): a `mode:'verbatim'` handler whose `html`/`latex` renderers compile at RENDER time (there is no tokenize-time compile like TiKZ; the verbatim body reaches the renderer as `ctx.rawText`). HTML `mpost`→SVG, LaTeX `mptopdf`→PDF (user-chosen over native luamplib so it works with the default pdflatex), both cached by content hash under `MetaPost/`. Registered via a side-effect `import './metapost.js'` in `index.js` (the module has no other export index.js needs). Same graceful-degradation contract as TiKZ/mermaid; the error path additionally sweeps partial `<hash>-N.{svg,pdf}` outputs (mpost nonstopmode can emit a broken figure AND exit non-zero) so a failure never caches. No fixture (external tools + would write a cache dir into the test tree — same rationale as Mathematica).
- **User-defined environments (script blocks):** `global.defineEnvironment` (= `defineEnvironment` from `numbered-environments.js`, which honours `numbered` and otherwise delegates to the core's `registerBlockEnvironment`; exposed in `index.js` like `export_to_jmarkdown`) lets an author define an environment from a `<script data-type="jmarkdown">` block: `defineEnvironment('callout', { html: (ctx) => …, latex: (ctx) => … })`. The callback receives the full `ctx`, so `ctx.text` (the `[label]`) and `ctx.attrs` (the `{attributes}`, an ergonomic `attributes-parser` object — `ctx.attrs?.kind`, numbers coerced) are available alongside `ctx.inner`. **Define before use** (script above the `@begin`), since the tokenizer reads `mode` while lexing. Handlers can declare LaTeX preamble needs the same way built-ins do: `global.requirePackage` / `global.addPreamble` / `global.addLatePreamble` are exposed alongside `defineEnvironment`, usage-driven (call inside the `latex` renderer). Fixture: `script-env.jmd`.
- **Numbered user environments (`numbered-environments.js`):** a handler with `numbered: true` is auto-numbered and cross-referenceable, like the built-in theorems — `defineEnvironment('exercise', { numbered: true, counter?, refname?, title?, html, latex? })`. `defineEnvironment` wraps the author's `html` in a `<div class="jmd-env …" data-jmd-counter/-kind/-name id>` marker that the post-processor's `number_environments` pass (after the `number_theorems`/`number_equations` passes) numbers in document order **per counter group** (so envs sharing a `counter` interleave), prepends a `Title N.` label, stamps `data-xref-number`/`-type` (so a body `:label` adopts the number, and `:cref`'s word comes from `typedRefText`'s raw-type fallback), and `recordLabel`s the `{id=…}`. With no author `latex`, the env renders as a **thmtools theorem-like** (`\declaretheorem[name, refname, Refname{, sibling=counter}]{name}`; the engine numbers, cleveref names) — a synthetic base counter is declared once for a shared group whose name isn't itself an env. The `specs` Map is the only added registry; numbering coupling lives entirely here + the one post-processor pass (core stays generic). All registration routes (script block, `Load environments`, `Environments` config) funnel through this `defineEnvironment`. **Author owns the `id`** on a numbered env (in `{id=…}`, not their `html`). Sharing with a *built-in* theorem counter is not yet supported (separate HTML passes) — a follow-up would unify the five hand-written numbering passes onto this registry. Fixtures: `features/numbered-environments/`, `latex-document/numbered-env.jmd`.
- **User-defined environments (from a file):** the metadata key `Load environments:` mirrors `Load directives` / `Load extensions` — `Load environments: warning, theorem from envs.js` (named exports are handlers, registered under their export name) or `Load environments: envs.js` (the default export is a `{ name: handler }` map). Resolves against the markdown file's directory. Config-level parity: an `Environments` config key (default `[]`) consumed by `configManager.loadEnvironments()` from `index.js`, taking absolute paths. Both routes call `registerBlockEnvironment` via `loadEnvironments` / `loadEnvironmentsFromSpec` in `metadata-header.js`. Fixtures: `file-env.jmd` + `file-env-defs.js`.
- **Nesting:** arbitrarily deep. Same-name nesting is depth-counted in the tokenizer; differently-named nesting is free (inner block is re-lexed as markdown). **Nested blocks may be indented** for readability in any style, or not at all — `@begin`/`@end` are matched at any leading whitespace (no consistent-indent requirement), and each block dedents its own body before processing (relative indentation, e.g. inside a code fence, is preserved). An orphan opener (no `@end`) is emitted literally with a stderr warning — it never swallows the document or throws. **Lines inside fenced code are passed over** when pairing (the owner, 2026-11-27): an `@end(name)` shown in a code block in the body used to close the block there, breaking the fence, and a same-name `@begin(name)` shown in one added a level. A fence is read as marked reads one (its `fences` rule; Clew-boss, 2026-11-27), so what is passed over is what the page shows as code: it opens at a line starting, after any indentation, with ```` ``` ```` or `~~~` (three or more), a backtick run only when no backtick follows it on the line (a paragraph starting ```` ```x``` ```` is inline code), and closes at a line holding nothing but a run that starts with the opener's (same character, at least as long; marked lets further backticks or tildes follow) and spaces, so ```` ```js ```` inside a fence is code; unclosed, it runs to the end, so the opener is left literal. The first rule (fd9df17, Clew's simpler live-edit one) read both of those lines as fences. It applies whatever the body's mode (no verbatim body in the docs, fixtures, the owner's documents or Clew's demo vault holds a fence line). Indented code is not skipped. Fixtures `features/begin-end/fence-*`.
- **Registration:** `index.js` imports the configured `beginEnd` from `begin-end.js` and does `marked.use({ extensions: [beginEnd] })`. Because `@` is an unused sigil, nothing competes for `@begin(...)`, so — unlike the `:::` directives — its registration order doesn't matter.
- **Generic LaTeX & orphans:** the JMarkdown layer supplies the generic `\begin{name}[label]…\end{name}` fallback and the LaTeX form of an orphan opener via `createBeginEnd`'s `fallback`/`orphan` options (merged over the core's HTML defaults). The `Block elements` policy is injected via the `blockElements` option reading `configManager`. The fallback also **auto-provides a guarded no-op definition** per generic name via `addPreamble` — `\AtBeginDocument{\ifcsname name\endcsname\else\newenvironment{name}{}{}\fi}` — so full documents compile before the author defines the environment (graceful degradation = the print twin of an unstyled div; `\AtBeginDocument` defers past the whole preamble so an author definition always wins). Caveat: names that are already TeX commands (`box`, `outer`, `middle`, `frame`, …) can't work as LaTeX environments at all — the guard sees them "defined" and `\begin{name}` runs the primitive; avoid such names in dual-output fixtures/docs.
- Fixtures: `tests/features/begin-end/`.

### Images and video (`media.js`)

`@image(path)[alt]{attrs}` and `@video(path)[alt]{attrs}`, in both the inline and
block (`+`) forms, on the shared registry. The path takes the argument slot above;
the bracket is alt text (`mode: 'verbatim'` — alt is plain text by definition); the
braces are HTML attributes, with two additions that let one source serve both
outputs. A bare `![alt](src)` is unchanged; `@begin(figure)` still owns captions
and numbering, and the two compose.

- **Four translated keys** — `width`, `height`, `scale`, `align` — are interpreted
  by both renderers: a fraction `0.6` or a percentage `"60%"` → `0.6\linewidth` /
  `60%`; a physical unit (`8cm`, `3in`, `24pt`) → **verbatim in both** (CSS and
  LaTeX share those units); `400px` → `300bp` (96→72 dpi) / `400px`; a bare number
  > 1 is pixels. Height fractions are relative to `\textheight`, widths to
  `\linewidth` (so they behave inside a minipage/subfigure). `align` is a
  block-form notion — an inline image sits in the text flow — and becomes
  margins (HTML) / `center`/`flushleft`/`flushright` (LaTeX).
- **`tex-` / `web-` prefixes** scope a key to one output and beat the unprefixed
  key there (`{width=0.5 tex-width=0.8 web-loading=lazy}`). `tex-options` is the
  raw-`\includegraphics`-keys hatch (`tex-options="trim=0 0 0 1cm, clip"`).
- **Everything else** passes through verbatim as an HTML attribute and is ignored
  by LaTeX. `alt=""` is preserved (it means *decorative*); `<video>` gets
  `controls` unless the author passes `autoplay` or `controls=false`, and its
  fallback content is a link carrying the alt text (`<video>` has no `alt`).
- **`{…}` cannot contain a backslash.** attributes-parser rejects the whole string
  and the entire attribute set is lost — which is why widths are semantic keys and
  not raw LaTeX. That failure is now a **build warning** rather than silence: the
  core takes an `onAttrsError` hook (`begin-end-core.js`), wired to `warnings.js`
  in `begin-end.js` for all three call-shapes. For arbitrary LaTeX, use
  `@begin(TeX)`.
- **Units are re-joined from the token stream.** attributes-parser reads
  `width=8cm` as `width=8` plus a bare attribute `cm` (and `50%` as `50` + `%`), so
  `normaliseUnits` walks `getTokens()` and re-attaches a unit that starts exactly
  where the numeric value ended. It must come from the tokens, not the parsed
  object: `width=8cm height=5cm` collide on the one `cm` key and the second is
  lost. Quoted (`width="8cm"`) works too.
- **Video in LaTeX degrades rather than translates**, under `Video mode`
  (per-video `{tex-mode=…}`): `link` (default — the poster hyperlinked, `run:` for
  a local file; works in every viewer) · `embed` (media9 RichMedia; **only Acrobat
  plays it**, ~480KB of player per document, not per video) · `attach`
  (attachfile2) · `poster` (the still alone). `embed`/`attach` need a local file
  that exists — a remote or missing one falls back to `link` with a warning.
  Verified empirically against TeX Live 2025: media9 v1.30 compiles under **both**
  pdflatex and xelatex and emits `/Subtype/RichMedia` with `/Subtype/Video` assets;
  beamer's `multimedia` `\movie` **fails under xelatex** (`\ifpdf` guard) and emits
  the obsolete PDF 1.2 `/Movie` annotation, so it is not used. media9 picks the
  asset subtype from the **basename of its last argument** — `VPlayer.swf` is what
  makes it `Video` rather than `Flash`, so passing a bare `.mp4` there compiles but
  declares the video as Flash content.
- **Posters** are auto-extracted from frame 1 with ffmpeg where one is needed and
  none was given, cached by a source stamp (path+size+mtime — video files are too
  big to hash per build) under `Video/` next to the source; `Video poster: none`
  turns it off, and a missing ffmpeg degrades with a warning. `ffprobe` supplies
  the aspect ratio when `embed` needs a height it wasn't given (16:9 fallback).
- **Remote and SVG images in LaTeX** (`latex-graphics.js`, shared by `@image`,
  plain markdown `![alt](src)` and `@video`'s poster): a remote image can't be
  fetched at build time, so it becomes `\href{url}{alt}` with a warning; an
  `.svg` uses a sibling `.pdf`/`.png` if one exists, and otherwise becomes a
  `\href{run:…}` link to the SVG with a warning — `\includegraphics` can't read
  SVG, and handing it one gave a document that would not compile (fixed
  2026-10, for `@image` first and then for markdown images and posters, which
  had the same fault). Every other image a browser shows and pdfLaTeX and
  LuaLaTeX cannot read — GIF, WebP, BMP, AVIF, APNG, TIFF, ICO, HEIC/HEIF,
  JPEG XL (`UNREADABLE`) — is treated the same way, with a warning naming the
  file and its type: `![[anim.gif]]` stopped the build with "Unknown graphics
  extension: .gif" (fixed 2026-10-20; Obsidian embeds come through
  `latexGraphic` too). PDF, PNG, JPEG and EPS are unchanged. Fixture
  `features/images/unreadable` (latex-compile, both engines).
- Fixtures: `tests/features/media/` (`image`, `video` — with a 1.5KB `tiny.mp4` and
  a 98-byte `frame.png` so the `embed`/`attach` paths are really exercised; the
  video fixture pins `Video poster: none` and explicit dimensions so no external
  tool runs during the suite) and `tests/features/at-directives/at-arg-slot`.

### Obsidian callouts (`callouts.js`)

`> [!type]`, `> [!type] Title`, `> [!type]-` / `> [!type]+` (foldable,
collapsed / open). Ported from Clew-app's `src/engine/callouts.js` @0423008 —
**one implementation**: the jmarkdown CLI, Clew's exports and Clew's reading
view render callouts with this module, and for every built-in and custom type
its HTML is **byte-identical** to Clew's (verified by running Clew's module and
this one in the same engine). Keep it that way: a change to the HTML is a
change for Clew too. The INTENDED differences from Clew @0423008's output
(all 2026-10-02; Clew re-vendors this module to pick them up): unknown types
and jmarkdown's own `suggestion` type (Clew declined both); `bug`, `list-ol`
and `list-check` drawn with exact Font Awesome Free 6.7.2 paths; and untitled
headings from the type as written (`[!CAUTION]` "Caution", not "Warning").

- **Claims the whole syntax**, the five GFM alert types included (`[!NOTE]`,
  `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` are Obsidian types or
  aliases), matched case-insensitively. Registered in index.js AFTER marked-alert
  (marked offers the last-registered block extension first); marked-alert stays
  installed but no longer sees a `> [!…]` block, so its markup, jmarkdown's
  `question`/`suggestion` variants and alerts.js's LaTeX are unreached
  (`question` is Obsidian's type; `suggestion` is kept as a built-in, below).
  **On under `-n`**: callouts are Obsidian syntax, not the dialect.
- **Built-in types** (Obsidian's, aliases in brackets): note, abstract
  (summary, tldr), info, todo, tip (hint, important), success (check, done),
  question (help, faq), warning (caution, attention), failure (fail, missing),
  danger (error), bug, example, quote (cite), and Clew's compatibility — plus
  jmarkdown's own **suggestion** (lightbulb, accent `#db61a2`, a hue nothing
  else uses), kept as a built-in by the owner's decision (2026-10-02).
- **Icons** are Font Awesome designs embedded as path data (CC BY 4.0;
  `THIRD-PARTY-NOTICES.md` records each one's source — all exact Font
  Awesome Free 6.7.2 since 2026-10-02, when `bug`, `list-ol` and `list-check`,
  which were not, were replaced; Clew's comment said Free 7). Do not add an icon from
  anywhere but a published Font Awesome FREE package (the Pro 6 copies under
  ../../prez are commercially licensed).
- **Unknown types** render as Obsidian draws them — a note: pencil, note's
  colour (the stylesheet's default), title = the name capitalised, and
  `data-callout="<name, lower-cased>"` kept. (Clew @0423008 declined them.)
- **Untitled headings come from the type AS WRITTEN** (`untitledCalloutTitle`,
  callout-table.js; since 2026-10-02, as GitHub and Obsidian do): the type's
  own name, in any case, gives its title (a built-in's label, or a custom
  type's `title`); an alias or an unknown name gives that name through
  `defaultTitle` — first letter upper, rest lower: `[!CAUTION]` "Caution",
  `[!tldr]` "Tldr", `[!my-type]` "My-type", `[!NOTE]`/`[!note]` "Note". Icon,
  colour and `data-callout` stay the canonical type's.
- **HTML**: `<div class="callout markdown-alert markdown-alert-<type>"
  data-callout="<type>">` + `<p class="callout-title markdown-alert-title">`
  (inline Font Awesome SVG + `.callout-title-inner`) + `.callout-content`;
  folds are `<details>`/`<summary>` (`open` for `+`). A custom colour rides as
  `style="--clew-callout-color: …"` + `.callout-custom`. Styling in
  jmarkdown.css (Clew's reading-view rules for a light page; palette shared
  with the LaTeX side, checked by tests/callouts).
- **LaTeX** (`callout-latex.js`): a self-contained tcolorbox per callout —
  accent defined locally (`code={\definecolor{jmdcallout}…}`, so nesting
  works), frame hidden, a rounded tint (`!12!white`) and a clipped 3pt accent
  strip drawn in `interior code` (a real frame under the interior showed a
  hairline), title row = icon + bold title in the accent; folds print
  expanded. The interior is a per-box macro (`\jmdcalloutinterior`, defined in
  `code=`) handed to the box AND to its `skin first/middle/last is subskin of`:
  every tcolorbox skin sets its own interior code, so a callout broken across
  pages lost its strip and tint and printed tcolorbox's grey (fixed 2026-10;
  latex-compile's `callouts/page-break` checks the RENDERED pages). The icon is the SAME Font Awesome glyph, drawn by TikZ `svg.path`
  from path data **normalised in JS to absolute M/L/C/Z** — svg.path mis-draws
  Font Awesome's semicircular arcs (the discs of info/question/circle-check
  vanished). Needs tcolorbox (+ skins, breakable), tikz (+ svg.path), graphicx
  — all usage-driven; nothing else, so `--fragment` output compiles wherever
  those are loaded. Compiles under pdfLaTeX and LuaLaTeX (latex-compile runs
  both for the `callouts` category).
- **Joined quotes** (`quote-joins.js`, on by default since 2026-12-01): a
  callout with no blank line between it and a paragraph carries
  `jmd-joined-before` / `jmd-joined-after`, last in its class list, and in LaTeX
  a box joined after is followed by `\noindent`. With `Joined quotes: false`,
  the HTML is as above.
- **Custom types**, two ways, validated identically (`callout-definitions.js`,
  Clew's code verbatim — a bad entry is skipped with a reason, never
  half-applied; only an escaped title, a grammar-checked colour and icon-table
  path data reach output):
  - `applyCustomCallouts(resolvedTable)` — a host (Clew) hands over a resolved
    `name → { label, color, icon: [w,h,d]|null, aliases }`.
  - The **`Callouts` config key** — `[{ "name", "title"?, "icon"?, "color"?,
    "aliases"? }]` in `.jmarkdown/config.json` (config only: a header's
    `Callouts:` is ignored with a warning). Icon NAMES (`lightbulb`,
    `regular:circle`, `brands:github`) are read on demand from
    **`@fortawesome/fontawesome-free`** (a dependency since 2026-10, pinned to
    Clew's ^7.3.1 so a name gives the same path data); without the package an
    icon name is refused with a warning. When set, the config table is used;
    a host's table stands when it is not. Re-resolved lazily, at tokenize time,
    only when the value changes.
  - A custom colour (hex, rgb(), hsl(), CSS name) is capped at OKLCH L 0.68 on
    the light page — CSS `oklch(from … min(l, 0.68) c h)`, and the same
    computation in JS for LaTeX.
- Tests: `tests/features/callouts/` (`types` — every type and alias plus the
  GFM spellings; `forms` — title, folds, nested list/code/maths/callout,
  title-only, empty; `unknown`; `normal-syntax`), and the gating
  **`tests/callouts/run.sh`** — the `Callouts` config with good and hostile
  definitions (goldens + leak assertions), the host hook, and the CSS/LaTeX
  palette agreement.

### Tabbing (`tabbing.js`, `tabbing-page.js`)

LaTeX's `tabbing` environment, in two forms with one body: a ```` ```tabbing ````
fence, where a bar plus one character is a tab command (`|=` `|>` `|<` `|+` `|-`
`|'` `` |` `` `|[` `|]`, and a row ending `|kill`), and `@begin(tabbing)`; both
also take LaTeX's own commands (`\=` `\>` … `\\` `\kill` `\pushtabs`), so tabbing
pasted from a `.tex` file needs no rewriting. One source line is one row.

- **Ported from Clew-app `src/engine/tabbing.js` @03bb33a**, the code below the
  header unchanged but for two LaTeX changes (`tabbingLatex`): an accent written
  `\a'e` (the parser makes it a combining mark, which the HTML keeps) goes back to
  `\a'{e}`, since pdfLaTeX cannot typeset a combining mark; and the environment
  ends with a blank line, as every block the engine writes does (the fence
  consumes the source's). The HTML is **byte-identical** to Clew's — the
  `clew-tabbing` class included — checked by rendering the demo vault's
  Guide/Tabbing.md through both (fragment, 6 blocks).
- **No imports, and it must keep none**: Clew's preview client (a browser
  bundle) imports `layoutTabbing` from it, and `tabbing-page.js` ships
  `layoutTabbing` as source text. So it does not register itself: `index.js`
  does, after callouts — `registerExtension(tabbingFence)` (both instances, as
  Clew's configured `Extensions` entry was) and `defineEnvironment('tabbing',
  tabbing)` (Clew's `Environments` route). No other extension claims a
  ```` ```tabbing ```` fence, so the order is free.
- **LaTeX** is the real environment, every mark its command; `tabbing` is in the
  LaTeX kernel, so no package. A push/pop row is no line of its own.
- **HTML layout needs the browser**: a stop depends on the rendered width of the
  text before it. The markup is rows of pieces (`span.tb-t`) and command markers
  (`span.tb-op[data-op]`); `tabbing-page.js` measures and places them with
  `layoutTabbing` (`layout` is Clew's preview-client code). It finds blocks with a
  MutationObserver — watch mode's morphdom strips the laid-out class and
  `data-laid-key` from a block in place, and the docs router swaps pages in by
  innerHTML — and lays a block out again when a piece resizes (fonts, MathJax). The
  default template includes it on a page with a block (`{{#Tabbing_script}}`,
  set by `html-template.js`); a custom template opts in with the same section,
  and Clew's template has none (it lays out with its own client). The CSS is
  Clew's rules, in `jmarkdown.css`. Before the script runs the pieces sit inline,
  readable but unaligned.
- **Docs**: `docs/tabbing.jmd`. The docs site's pages are `--fragment` builds, so
  `docs/index.html` loads `docs/tabbing-layout.js`, generated by
  `scripts/docs-tabbing-layout.mjs`, and `docs/jmarkdown.css` carries the CSS.
- Tests: `tests/features/tabbing/` (the demo guide's cases: `ruler`, `indent`,
  `flush-right`, `push-pop`, `latex-commands`; latex-compile runs them under
  pdfLaTeX and LuaLaTeX) and the gating **`tests/tabbing/run.sh`** — Clew's unit
  tests (parser, layout worked by hand from latex.ltx, LaTeX, HTML) plus the
  accents, import-freedom, and `docs/tabbing-layout.js` being current.

### Obsidian links and embeds (`obsidian-links.js`)

**Off by default** (the owner, 2026-10-05: "teach it, Clew switches it on"):
until switched on the extension claims nothing and its `start()` cuts no
text, so every document reads exactly as before (the `obsidian/off` fixture's
goldens were made by the engine before it existed). On through processFile's
`obsidianLinks` — `true`, or `{ resolveLink, resolveEmbed }` — which wins over
`--obsidian-links` and an `Obsidian links: true` header or config key (read
lazily, as `Smart typography` is); `obsidianLinks: false` turns it off whatever
the header says.

- `[[Note]]`, `[[Note|alias]]`, `[[Note#Heading]]`, `[[Note#^block]]`,
  `[[#Heading]]` print as their text: the alias, else the name (no `.md`) and
  its headings joined as Obsidian shows them (`Note > Heading`); a block id is
  not shown. HTML: `<a class="internal-link" data-href="Note" href>` when the
  host's `resolveLink(name, { heading, block, target })` returns an href, else
  text. LaTeX: text (`escapeTexText`). In a book, a link naming a chapter (its
  path or file name, case aside) becomes a chapter link in both outputs
  (book.js `chapterNamed`), from the master's text too.
- `![[x.png]]`, `![[x.png|300]]`, `![[x.png|300x200]]`, `![[x.png|alt|300]]`:
  an image as a Markdown image renders — `<img src alt>` (with `width`/
  `height`), `latexGraphic` → `\includegraphics[width=\textwidth]`, or a pixel
  width as `@image` reads it (300 → 225bp). The name goes through the host's
  `resolveEmbed(name, { file })`, else stays as written (relative to the
  file). `file` is the absolute path of the file the embed is written in —
  the note, or in a book the chapter (book.js `currentLexChapter`); null on
  stdin. A RELATIVE answer is relative to that file and is then handled as a
  Markdown image written there: a book rebases it (G10, the split pages, the
  `.tex`'s folder). So a host can keep its users' absolute paths out of the
  files they export.
- Any other embed (`![[Note]]`, a PDF, …) is not transcluded: its text, and a
  warning naming it.
- Untouched: code spans and blocks, maths (their tokenizers claim them first),
  `\[[`. A `[[x.md]]` alone on its line is still a FILE INCLUSION while
  `File inclusion` is on — that splice runs before parsing; Clew turns it off.
- Tests: `tests/features/obsidian/` (`links` HTML/tex/stderr, `off` — both
  compiled by latex-compile with real images) and the gating
  **`tests/obsidian/run.sh`** (resolvers and the `file` they are given,
  switches, a book's links, a book's image paths from `build/` and from split
  pages, a full document through to a PDF with the embed and the links).

### Grouped endnotes (`inline-footnotes.js`)
Footnotes can be collected into named **groups** and each group **placed** at a
chosen spot, on top of the existing `[fn: …]` / `[^label: …]` inline footnotes.
Additive — a document that uses none of this behaves exactly as before (the
docs `footnotes` snapshot and the three `footnotes` fixtures are byte-identical).

- **Assign a group** (most-specific wins): a per-note `(group)` —
  `[fn(g): …]` / `[^label(g): …]`; or the ambient `@endnoteGroup(name)` directive
  on its own line, which groups every following note until the next
  `@endnoteGroup` (`@endnoteGroup()` resets to the default/unnamed group); else the
  default group.
- **Place a list:** `@endnotes(name)` renders that group here; bare `@endnotes`
  renders every group **not** claimed by a specific `@endnotes(name)`;
  `{title="…"}` adds a heading (none otherwise). A group with a placement but no
  notes, or notes in a group never placed, both warn (`warnings.js`) — unplaced
  notes are appended at the end rather than dropped.
- **Numbering is per-group, restarting at 1.** So a bare `@endnotes` renders one
  sub-list **per** group (the default group first, unlabelled; named groups under
  an `<h2 class="endnote-group-heading">`), because a single merged list would
  repeat "1". A single-group `@endnotes(name)` gets no such label.
- **Architecture — why the split.** marked tokenises **all** block tokens before
  **any** inline tokenising, so an ambient `@endnoteGroup` handled as a block
  extension would always read as the *last* group by the time footnotes lex.
  Ambient resolution therefore lives in the **preprocess** pass
  (`resolveAmbientGroups`, the only place with true document order): it injects the
  ambient `(group)` into each note opener and blanks `@endnoteGroup` lines (keeping
  the newline, so inverse-search line numbers don't shift). `@endnotes` is a block
  extension that emits a **placeholder**; `fillEndnotes(content, format)` (called
  from `index.js` after parse, for HTML and LaTeX alike) replaces the placeholders
  and appends any unplaced notes — so a placement marker may appear *before* the
  notes it gathers (the `@bibliography` pattern). This replaces the old
  end-of-document `getFootnotesHTML()` append (now a deprecated no-op shim).
- **LaTeX.** With no grouping/placement anywhere, each note is a plain inline
  `\footnote{…}` (unchanged). The moment any grouping/placement is used
  (`endnotesMode`), notes become endnotes: a `\textsuperscript{n}` mark inline and
  JMarkdown-built per-group lists at the placements (JMarkdown owns the numbering,
  so this leans on no `endnotes`/`enotez` package semantics).
- **Classic `[^a]` footnotes in LaTeX.** marked-footnote renders HTML only, so
  until 2026-10 its `<sup><a …>` marks and closing `<section class="footnotes">`
  went into the `.tex` verbatim. A `walkTokens` hook (`latexClassicFootnotes`,
  LaTeX only) now retypes each reference to `jmdClassicFootnote`, rendered as
  `\footnote{the note's content}` where it stands, and blanks the list. A note
  referenced twice gets `\label{jmdfn:…}` in its first `\footnote` and
  `\textsuperscript{\ref{jmdfn:…}}` at the others. Being walkTokens, it has no
  place in `index.js`'s registration order.
- **A `@label` inside a note** resolves to that note's number in every kind —
  classic, inline, labelled, grouped — so `@ref` → `1`, `@cref` → `footnote 1`.
  HTML: `process_crossrefs` (`post-processor.js`) finds the enclosing
  `li#footnote-…` (classic) **or** `li#fn-…` (inline-footnotes.js; only the first
  was looked for, so inline notes printed "??") and numbers by position in that
  note's own list, hence per group. LaTeX: `\footnote` numbers itself; an endnote
  list steps a `jmdendnote` counter set to each item's number, declared in the
  body behind an `\ifcsname` guard (fragments stay self-contained) and cleveref-
  named `footnote` via `crefName`. `\theHjmdendnote` is redefined per group, since
  each group restarts at 1. **The two outputs can number differently** in a
  document mixing classic and inline notes: HTML keeps two lists (each from 1),
  LaTeX one footnote sequence. Each reference matches what its own output shows.
- Fixtures: `tests/features/endnotes/` (`grouped`, `ambient`),
  `tests/features/footnotes/classic`, `tests/features/crossref/`
  (`label-in-footnote`, `label-in-endnote`).

### `Run note code` — a document's code, and a host that did not write it (`note-code.js`)

A document can make the BUILD run code: `<script data-type="jmarkdown">` and
`jmarkdown-postprocess` blocks, the exported function calls in prose (`Math.…`,
`Date.…`, `String.…`, `MathJS.…`, `Algebra.…`, `calc(…)`, and anything a script
exports with `export_to_jmarkdown`), `function(…) { … }` blocks, `func(…)`,
`math.…(` expressions, Mathematica (`:::Mathematica`, `@begin(Mathematica)`,
`⟦…⟧` — Wolfram Language is code), and the header keys that load files beside
it (`Load javascript`, `Load extensions`, `Load directives`, `Load
environments`) or define tokenizers from its own text (`Extension …`). For an
author that is the point; for a host rendering documents someone else wrote
(Clew opening a shared vault) it means a note runs with the host's rights the
first time it renders.

- **One config switch, `Run note code`, default `true`** — today's behaviour, so
  the CLI and the book builds are unchanged. A host sets it `false` and every
  path above refuses **by name, in place**: `<span|div class="jmd-error
  jmd-refused" data-jmd-refused="NAME">` in HTML (NAME as written — the header
  key, `Math`, `math.sqrt`, `jmarkdown script`, `Mathematica`, …, so a host can
  say what was held back and offer to trust the document), nothing in LaTeX, and
  a build warning in both. Header keys have no place in the body, so their
  markers stand at its top (`headerRefusalsHTML()`, placed in index.js beside
  `Math macros`). Expressions are claimed by parsing them with acorn and never
  evaluating them; text that is no expression stays text.
- **Config only.** `mergeMetadata` drops a header's `Run note code` key: a
  document that could set it would switch its own code back on.
- **Not covered, by design:** external programs the engine runs over a
  document's content (lualatex for TiKZ, mpost, mmdc, ffmpeg) — TeX is a
  language too, but restricting it is those programs' business (their flags)
  and a separate question; and `<script>` passed through to the page, which runs
  wherever the page is shown.
- **No shell strings.** Every external program the engine runs with a
  document-influenced argument is called through `execFileSync` with an
  argument array (tikz, metapost, mermaid, media, mathematica): cache paths sit
  under the document's own folder, and a folder name holding `$(…)` or a
  backtick ran as a command inside a double-quoted shell string. Two calls stay
  shell strings on purpose: `mptopdf` (a Perl script with no `#!` line that
  starts only through the shell's fallback; its one argument is a hex hash), and
  mmdc on Windows (an npm `.cmd` shim; cmd.exe's quotes make `& | < >` literal
  and a Windows file name cannot hold `"`). Mathematica's
  `> file` redirects became a descriptor handed to the child as its stdout, so
  the file is created and filled exactly as before. Its `-c` argument keeps the
  string the shell used to hand over, `SetOptions[, PageWidth->100]` — the old
  double quotes let the shell expand `$Output` to nothing, and restoring it
  would change cached output (the owner's call, not a security fix's).
- **Code that throws doesn't take the build down.** `noteCodeError(name, error)`
  (beside `refuseNoteCode`) is the failure twin of a refusal: `<span|div
  class="jmd-error" data-jmd-error="NAME">[NAME failed: message]` in HTML,
  nothing in LaTeX, a build warning in both. A note's broken function is the
  note's problem; the rest of the document still renders. Used by
  `function(…)`/`func(…)` (below), simple `export_to_jmarkdown` functions (whose
  argument is spliced into a string literal as written, so a `"` in it is a
  SyntaxError), `<script data-type="jmarkdown">` blocks that throw as they
  run (their *parse* errors already rendered in place), and an inline `⟦…⟧`
  Mathematica run that fails (mathematica.js; its message names no folder —
  execFileSync's was the command line, the cache file's path in it). A post-process script
  that throws is skipped with a warning (no place in the body for a marker).
  The older `{simple: false}` path keeps its own error UI
  (`jmarkdown-inline-error` + popup) — which still leaks HTML into LaTeX.
  **Not yet covered:** the header loaders (`Load javascript`, `Load
  extensions`, …) still abort the build when a file throws or is missing.
- **Prose that merely looks like code stays prose.** The always-on exported
  names (`Math`, `Date`, `String`, `MathJS`, `Algebra`, `calc`) decline
  anything that isn't a call or member expression rooted at the name, rather
  than building a token with no `raw` (which crashed the build: `Save the Date.
  Bring wine.`, `Math.PI + 1, and more.`) or running a bare name (`I saved the
  Date.` printed `Date`'s source). A comma-sequence uses its FIRST expression,
  so `calc("2+2"), four, which is nice.` runs `calc` however many commas follow.
  The sentence-final retry (`handlePossibleIrrelevantEndCharacter`) now
  dispatches through the same handlers, and its throws are caught — it runs
  inside the tokenizer's `catch`, so `The value is Math.foo().` ending a
  paragraph used to end the build. `math.…(` expressions (`mathjs-extension.js`)
  decline on any failure; note that with the switch on that extension runs its
  expression but never returns its token, so it renders nothing either way.
  Fixtures: `tests/features/scripting/` (`prose-safety` — with an empty stderr
  golden, so a warning on prose fails it — and `script-errors`).
- **`function(…)` / `func(…)` claim only a whole function with a body**
  (`inline-function-extension.js`): the SHORTEST prefix ending in `}` that
  acorn accepts as a `FunctionExpression` (`functionSource`). So `the func(x)
  notation` and a line-initial `function(x) is our notation` stay prose — the
  block `start()` runs the same check, so it never cuts a paragraph at such a
  line — and trailing prose never attaches (`… } (see above)` is not a call).
  `func` is parsed as the `function` it stands for: as written, `func(x)` is
  already a complete call, which is why the inline form used to abort the build
  with a SyntaxError on any `func(` in prose, and had never run at all. With the
  switch off, the refusal claims the whole function, body included. Return
  values follow the exported-function convention: a string or number as it
  stands, `{inline}`/`{block}` lexed as markdown, null/undefined → nothing.
  Fixtures: `tests/features/scripting/` (`func`, `function-block`).
- Suite: `tests/note-code/run.sh` (gating; in run-all.sh) — every construct
  prints a sentinel when it runs; off, none may appear and each is refused by
  name (HTML and LaTeX); on, every one must appear.

### LaTeX-export lint (`latex-lint.js`)
Build warnings for constructs that render in HTML but break — or silently mangle
— a real LaTeX export, in the warning summary (watch mode's and Clew's banner).
**Every build runs it, HTML included** — the point is to hear while writing. Each
warning reads `latex-export [code]: …`; `Silence warnings: code, …` (header or
config; the two lists add) turns codes off, `latex-export` all of them.

- `dollars` — an inline formula that starts with a digit and ends in a space or
  runs into one (`$5 and $10`: wrong in HTML too, MathJax typesets "5 and "), and
  a `$` left in a prose text token (unpaired: "Missing $ inserted"). The fix the
  warning gives, `\$`, works in both outputs since escapes.js.
- `display-math` — `\begin{align*|gather|multline|flalign|alignat|equation|eqnarray…}`
  inside `$$`, `\[`, `$`, `\(` or `@begin(equation)` ("Erroneous nesting").
  A bare environment (mathBlock `env`) is fine.
- `mathjax-only` — `\require \bbox \enclose \unicode \class \style \cssId
  \toggle \mmlToken \texttip \mathtip`.
- `package` — a maths command (or `\begin{env}`, looked up as `end<env>`: LaTeX
  has plain TeX's `\cases`/`\pmatrix` but no `\endcases`) that only a package
  defines, when nothing provides it. Lists: `math-packages.js`, generated BY TeX
  (`scripts/latex-math-packages.mjs`: every `\name` in the package's .sty is a
  candidate; it is the package's if undefined with the prerequisites loaded and
  defined with the package too — LaTeX's own `\Box`/`\Diamond` are
  `\not@base` stubs and count as undefined, so `\Box` is amsfonts/latexsym, not
  core), plus a small hand list (cancel, mathrsfs, bm, xcolor's `\color`, mhchem).
  Providers: `Packages`, `\usepackage` in `LaTeX preamble`, maths font packages
  (newtxmath, unicode-math, … count as all the AMS symbols), the class (amsart →
  amsmath+amsfonts, beamer → amsmath+amssymb), `Math macros` (→ amsmath+amssymb),
  what the engine will load (an `@begin(equation)` → amsmath; a callout →
  tcolorbox → xcolor; TiKZ → tikz), and in a LaTeX build `requiredPackageNames()`.
  A name the document defines (`\newcommand`/`\def`/`\DeclareMathOperator` in
  its maths, `Math macros` or `LaTeX preamble`) is skipped. Checked at the END of a
  build — `checkMathPackages()` from post-processor.js (HTML) and latex-template.js
  (full LaTeX; a fragment's preamble is its host's, so not checked).
- `backslash` — a Windows path in prose (`C:\…`, or `a\b\c`); a lone `\word`
  may be LaTeX the author meant, so it is left alone.
- `braces` — an unmatched `{`/`}` among a container's prose text tokens.

Wiring: a `walkTokens` hook on the main parser (index.js), `resetLatexLint()`
beside `resetWarnings()`. Surveyed for false positives over every docs page,
feature fixture, the owner's jmarkdown.md and Clew's demo vault: the only hits
were true (directives-syntax's `\tfrac`, math-support's deliberate `$5 … $10`
demo and its amsmath environments). Suite: **`tests/latex-lint/run.sh`** (gating;
HOME isolated) — each code firing and its near miss quiet, every provider,
silencing (code, all, config), full LaTeX vs fragment, a clean document that
compiles.

### Extension registration order matters
Inline extensions registered **later** are checked first in marked.js. The inline footnote extension is registered after `marked-footnote` for this reason. Document any ordering dependencies you introduce. The `@endnotes` placement extension is a **block** extension on the main parser only (like the footnote extensions), line-anchored so it never competes with the `@name`/`@begin` sigil forms.

### Block extension `start()` must only report positions its tokenizer can match
marked truncates the paragraph being built at the smallest index any block
`start()` returns, then retries tokenizers there — so a `start` that matches
where its own tokenizer can't (mid-line `::` in a code span, say) shreds the
paragraph one character at a time and hands the remainder to whichever
tokenizer mis-claims it (the old `` `::Note` ``-in-prose bug, fixed 2026-06).
Anchor block/container starts to line starts (`(?:^|\n)…`, returning the
post-newline index) and pre-check the tokenizer's real shape (see
`description-lists.js` and the directive `start` in `extended-directives.js`).
Inline starts may match anywhere — inline code spans are claimed before text is
cut — but an inline `start()` that reports a position its tokenizer then
declines still CUTS THE TEXT TOKEN there, and that matters wherever a
built-in tokenizer needs to see a run of text whole. GFM's url autolinker is
the one that bit: marked's text rule stops before `https?://` only if the cut
text still contains it, so a start at the `:` or a `/` of `http://` left the
URL as plain text. Two starts did exactly that (fixed 2026-10): `/italics/`
(every `/`) and the label-less inline `:` directive (every `:`). So for inline
starts too, report only positions where the tokenizer can match.

The worst case of the block rule was a script: both script-block extensions
searched for `<script` anywhere, so `` `<script>…</script>` `` in inline code cut
the paragraph (or blockquote) at the tag and the script was emitted as a live
element — it ran in a trusted Clew vault (fixed 2026-10-04, `scriptBlockStart` in
script-blocks.js; fixture `features/scripting/script-in-code`, with and without
`-n`).

### `/italics/` flanking (`syntax-modifications.js`)
A slash inside a word, a path or a URL never opens or closes italics. The
rule, which Clew's live-edit scanner (`jmarkdown-scan.js`) mirrors:

- the **opening** `/` is not preceded by a letter, a digit, or any of
  `:` `/` `.` `~` (no preceding character — the start of a paragraph, link
  text, table cell or footnote — is a boundary, so it may open there);
- the **content** is one or more characters, none of them `/` `.` `?` `!`,
  except that the last may be `.` `?` or `!` (unchanged from before);
- the **closing** `/` is not followed by a letter, a digit or `/`.

"Letter" and "digit" are Unicode (`\p{L}`, `\p{N}`). As one pattern:
`(?<![\p{L}\p{N}:\/.~])\/([^\/.?!]+[.?!]?)\/(?![\p{L}\p{N}\/])` with the `u`
flag. `start()` searches for exactly that; the tokenizer matches it anchored and
reads the preceding character from the previous token's `raw` (its second
argument), which also backstops another extension's cut just before a `/`. So
`and/or`, `1/2/3`, `/usr/local/bin/`, `~/notes/`, `./src/`, `C:/Users/x/` and
every bare `http(s)://`/`ftp://` URL stay literal (the URLs now autolinked, as
plain GFM does — they never were before), while `/a phrase/`, `(/word/)`,
`/word/.`, `"/quoted/"`, `/a *b* c/` and italics in links, lists, table cells
and footnotes are unchanged. **Inherent limit:** a lone one-segment path with a
trailing slash (`see /tmp/ here`) is indistinguishable from `/italic/` and still
italicises. Fixtures: `tests/features/inline-syntax/` (`italics-flanking`,
`italics-contexts`, both with empty stderr goldens).

### `runInThisContext`
Script blocks, function extensions, and post-processor scripts share a single VM context (`runInThisContext` from Node's `vm` module, re-exported via `utils.js`). Anything assigned to `global.*` is visible everywhere downstream.

### `Headings: numeric` — what gets a number (`post-processor.js`)
`add_labels_to_headers` numbers the HTML headings (`1.`, `1.1.`, …) and links each
back to the contents. Two kinds are left out (fixed 2026-10-03; both used to be
numbered, and a titled `@endnotes` mid-document pushed every later heading up by
one):

- **Generated headings** (`GENERATED_HEADINGS`): an endnotes list's title and
  group headings, a bibliography's title, an index's, and marked-footnote's
  screen-reader "Footnotes". No number, no effect on the count, no link (the
  contents doesn't list them). The bibliography and index headings are inserted
  after the pass, but are listed so they don't depend on that ordering. A new
  generated heading belongs in that selector.
- **`{-}` headings** (class `unnumbered`, set by the heading renderer): no number
  and no effect on the count, as LaTeX's `\section*`, but they keep the contents
  link, since the contents lists them.

LaTeX already wrote all of these unnumbered (`\section*`, a bold line for an
endnotes title, thebibliography's `\section*`, `\printindex`,
`\tableofcontents`). Fixture: `tests/features/generated-headings/numeric` (HTML +
tex; latex-compile, both engines).

### Fragment mode
`--fragment` outputs headerless HTML with no `data-source-line` injection; cheerio runs with `isDocument: false`. Note: `moveBodyStylesToHead` has a special case here to avoid silently dropping `<style>` tags.

### File inclusion
`[[name.md]]` on a line by itself splices the contents of `name.md` into the source before parsing. Relative paths resolve against the directory of the **including** file (not cwd), so includes work regardless of where `jmarkdown` is invoked from. Includes are recursive; cycle detection rejects only active-chain cycles (A→B→A), so the same file may be reused at multiple independent sites. Tokens inside fenced code blocks and `$$…$$` math are left literal. (4-space-indent code blocks are disabled in JMarkdown — see the `code(){}` override at `src/index.js:327` — so an indented include directive still expands.) Included files are not re-parsed for metadata.

### Citations (Biblify): runtime vs compile-time
Two independent paths share the `\cite`-family syntax (`\cite`, `\citet`, `\citep`, `\citeauthor[*]`, `\fullcite`, `\nocite`, optional `[prenote][postnote]` args, comma-separated keys — the natbib grammar):

- **Runtime** (default — i.e. `Resolve citations` off): the HTML template loads the browser Biblify client (`citation.min.js` + `biblify.js`) which resolves `\cite` commands in the page. Source lives in `../biblify/src/biblify.js`.
- **Compile-time** (`Resolve citations: true`): citations are resolved during the build. Two pieces, both in `src/`:
  - `citations.js` — the parse-time extensions. The inline `\cite`-family tokenizer claims each raw command **before** marked's inline rules can mangle the `[...]` args / `*` / keys (and never fires inside code spans, so literal examples are safe). The `@bibliography` block extension marks where a bibliography goes (`@bibliography{title="References" style="apa" scope="#sec" all}`); it's a dedicated block extension, not a labelled directive, because the directive framework requires trailing content so a bare marker wouldn't tokenize. It is deliberately shaped like `@endnotes` (line-anchored `@name` + optional `{title="…"}`) — the two placement markers should stay in step. `::Bibliography` remains accepted as a **silent legacy alias** (one branch in the opener regex, no warning, no `title`); it is no longer documented. `title` → `<h2 class="bibliography-title">` in HTML and `\renewcommand{\refname|\bibname}` in LaTeX (the class split comes from `isChapterClass()` in `sectioning.js` — the one place the class list lives); an empty bibliography drops its heading with it, and on the **runtime** path the marker emits nothing at all, so `title` is compile-time/LaTeX only.
  - `biblify-compile.js` — a cheerio post-pass (HTML only, called from `post-processor.js`) that is a faithful port of the runtime client: it indexes the `.bib`, resolves the placeholders with `citation-js` + CSL, and assembles bibliographies. The inline formatters (`generic_paren_processor`, `bjps_processor`) and Vancouver range-collapsing are ported from Biblify so output matches.

#### `\fullcite` renders inline (`span.fullcite`)
An inline `\fullcite{key}` lands wherever the author wrote it — usually
mid-paragraph — so on the compile-time HTML path its rendered entry is emitted as
**`<span class="csl-bib-body fullcite …">` wrapping `<span class="csl-entry">`**,
not citation-js's native `<div>`s (`retagAsSpans` in `biblify-compile.js` re-tags
the subtree in place; classes are untouched, so `.fullcite` / `.csl-entry` style
it). This is not cosmetic: an HTML parser closes an open `<p>` the moment it meets
a `<div>`, so the div form tore the paragraph in two and orphaned any prose after
the citation — no CSS could recover it, because the damage was done at parse time.
The **bibliography proper** (`renderBibliography`) keeps its `<div>`s, being a
block by nature, and so keeps the bundled `div.csl-bib-body` styling; the inline
form deliberately matches none of those rules. The `fullcite` class is the CSS
handle for the inline form. LaTeX is unaffected (`\bibentry` is already inline).
Fixture: `tests/features/citations/fullcite`. **The runtime Biblify client
(`../biblify/src/biblify.js`) still emits the div form** and has no `fullcite`
class — a matching change in that repo if the runtime path matters.

Output split: **LaTeX emits native natbib** — the `\cite` commands pass through verbatim (`\fullcite`→`\bibentry`) and `@bibliography` emits `\bibliographystyle`+`\bibliography`; real bibtex does the work. A full document loads what those need by itself, usage-driven (fixed 2026-10 — it used to leave them to the author, from when LaTeX output was body-only, so any citation broke a full export): any `\cite`-family command `requirePackage('natbib')`; `\fullcite` also `requirePackage('bibentry')` and adds `\AtBeginDocument{\nobibliography*}`, which reads the `.bbl` the `@bibliography`'s `\bibliography{…}` produces so `\bibentry` prints the entry. A `--fragment` build leaves all of it to the surrounding document. latex-compile compiles the citations fixtures as FULL documents for this reason. **HTML uses the CSL engine.** When `Resolve citations` is on, the runtime client scripts are suppressed (`{{^Biblify.resolve}}` in `default-template.html.mustache`).

#### Pandoc citation syntax (`pandoc-citations.js`)
A second notation for the same machinery, **off by default** (`Pandoc citations:
true`). The tokenizer resolves nothing: it **translates** to the natbib command and
hands it to `renderCiteCommand` (exported from `citations.js`), so LaTeX output,
the compile-time CSL pass and the runtime Biblify client all serve it with no
further work, and the two notations mix freely in one document.

| pandoc | → | command |
|---|---|---|
| `@key` | | `\citet{key}` |
| `@key [p. 33]` | | `\citet[p. 33]{key}` |
| `-@key` | | `\citeyear{key}` |
| `[@key]` | | `\citep{key}` |
| `[@key, p. 33]` | | `\citep[p. 33]{key}` |
| `[see @key, p. 33]` | | `\citep[see][p. 33]{key}` |
| `[-@key]` | | `\citeyearpar{key}` |
| `[@a; @b]` | | `\citep{a,b}` |
| `[see @a; @b, p. 33]` | | `\citep[see][p. 33]{a,b}` |
| `@{key}` | | braced key, either form |

- **Why opt-in:** `@` is the directive sigil. With this on, a bare `@word` that
  isn't a registered directive is read as a citation key — a real change to how an
  existing document reads. Same rationale (and same lazy config read at tokenize
  time) as `Smart typography`.
- **Directives always win.** `pandoc-citations` is registered *before* `atBlock`/
  `atInline`, and marked offers the most recently registered inline extension
  first, so a registered name is claimed as a directive; the tokenizer also
  declines any name in the block-environment registry (plus `begin`/`end`). The
  glued-`@` (email) and preceding-backslash guards mirror the directive tokenizer's.
- **`CITE_RE` gained `\citeyear`/`\citeyearpar`** (group 4 = `year`, group 5 =
  `t|par|p`; the indices in `biblify-compile.js` shifted accordingly). natbib has
  both natively, so LaTeX is free; the compile-time pass renders the year from the
  entry data (`issued`), as natbib does, rather than through the CSL template. Note
  the **runtime** Biblify client (`../biblify/src/parsing.js`) has its own copy of
  the grammar and does *not* know `\citeyear` — so `[-@key]` needs
  `Resolve citations: true` (or a matching update to Biblify) to render in HTML.
- **What doesn't translate:** natbib gives a group ONE prenote and ONE postnote,
  pandoc gives every item its own. A group with per-item locators
  (`[see @a, p. 1; also @b, p. 2]`) or a suppressed author mixed into a group is
  **claimed as literal text and warned about** — claimed, not declined, because
  declining would let the in-text form pick the keys out of it one at a time.
- Fixture: `tests/features/citations/pandoc-citations` (compile-time resolved, so
  the golden shows the real rendered citations).

#### `\citefile[…]{key}` — link to a reference's file on disk
An inline command (registered in `citations.js`, backed by `bib-attachments.js`)
that emits a link to the attachment recorded in the `.bib` entry — and **nothing
at all** when the entry has none, so it is safe to drop into prose. Unlike the
`\cite` family it is resolved at **build time in both formats**, whether or not
`Resolve citations` is on: a file path is a static fact with no CSL in it, so the
runtime Biblify client never sees it.

- **Syntax:** `\citefile{key}` · `\citefile[file=2]{key}` ·
  `\citefile[text="the preprint"]{key}` · `\citefile[file=2, text="…"]{key}` ·
  `\citefile[2]{key}` (bare-number shorthand for `file=`). The optional argument is
  **LaTeX keyval** — comma-separated, values optionally quoted with straight *or
  curly* quotes — not the `{…}` attribute syntax used elsewhere. Default link text
  is the file's basename.
- **BibDesk numbering is sparse.** It doesn't renumber when an attachment is
  removed, so an entry's only attachment is routinely `Bdsk-File-2` with no
  `-1` (true of every attachment in the author's own bibliography). Attachments
  are collapsed to a **dense list in ascending field order**, and `file=n` indexes
  that — `file=1` is the first attachment present, whatever it is numbered.
- **Path resolution**, first hit wins: the plist's `relativePath` against the
  `.bib`'s own directory (right when `Bibliography` points at the live BibDesk
  file), then the bookmark's path components — which is what rescues a `.bib` that
  has been *copied* away from the tree its relative paths were written against.
  The bookmark records the volume's components after the file's own, so the
  candidates are tried longest-first with `fs.existsSync` as the oracle rather than
  reverse-engineering its table of contents.
- **A recorded-but-missing file still emits its link**, plus a build warning — a
  visible broken link beats a silent omission. An unknown key, an out-of-range
  index, or no `Bibliography` at all emit nothing and warn.
- **The two formats encode the path differently, deliberately.** HTML gets a
  percent-encoded `file://` URL (what a browser needs). LaTeX must NOT: hyperref
  turns a `file:`/`run:` target into a PDF *file action* whose `/F` is a **path**,
  where `%20` would be taken literally — raw spaces are correct and compile
  cleanly. A `.pdf` uses `file://` (hyperref emits `/GoToR`, so the viewer opens it
  as a document); anything else uses `run:` (`/Launch`, handing the file to its
  application). Only `%` and `#` are escaped, for TeX itself.
- Fixtures: `tests/features/citations/citefile` covers the deterministic
  emits-nothing cases; the resolved-path cases can't be goldens (the absolute path
  depends on the checkout location), so they live in **`tests/citefile/run.sh`** — a
  self-checking suite that builds in a temp directory and asserts against paths it
  computes at run time. It is wired into `tests/run-all.sh` as a gating suite.

#### Several bibliographies (`bibliographies.js`)
A note's `Bibliography:` **adds** to the configured one (since 2026-10-03; before,
it replaced it). The configured one is `Biblify.bibliography` from the config
files — `~/.jmarkdown/config.json`, overridden by the project's
`./.jmarkdown/config.json`, which is where Clew writes the vault's (absolute path,
`render-service.js #biblifyConfig`). Both are **lists**: an array or a
comma/newline-separated string in config; in a header, commas, a YAML flow list
`[a.bib, b.bib]`, a YAML block list or continuation lines (`parseBibliographyList`).
The header's value goes to `Biblify.note bibliography` (config-manager), not over
the configured value.

- **Host-named files:** `--bibliography <file>` (repeatable; `process` and `watch`)
  or processFile's `bibliography` option (string or list) — stored per build as
  `Biblify.host bibliography` (index.js, reset every build) and treated as
  CONFIGURED in every respect, after the config files'. For a host whose build
  doesn't run its own config: Clew's single-note exports run the user's config
  cascade, never the generated one that carries the vault's bibliography to its
  previews, so they pass it this way. An option, not an environment variable: it
  belongs to one build and shows in the call, where a variable left in a shell
  would add a bibliography to every build unseen. In LaTeX it is named by
  basename like any other, so the host's BIBINPUTS must reach its folder.
- **Order and precedence:** configured files, then the note's; a file **later** in
  the order wins a key. A relative path resolves against where it was written: a
  note's against the note's folder (as before); a CONFIGURED one against the working
  directory, where the project config is read from — it used to resolve against
  each note's folder, harmless while a header switched it off, wrong for every
  note in a subfolder once it adds.
- **Fixtures that name a `Bibliography` must pin `Bibliography mode: replace`**, as
  they pin `Bibliography style`: otherwise a machine's configured bibliography (the
  owner's gitignored `./.jmarkdown/config.json` sets `./bibliography.bib`) joins
  theirs and the goldens differ by machine.
- **`Bibliography mode: replace`** (header key; `add` is the default) uses the
  note's files alone. Chosen over a keyword inside the list (`Bibliography: only
  refs.bib`) so the value stays a plain list of paths — what a YAML/Obsidian
  property editor (Clew's) can type as a list — and the switch is a separate,
  discoverable property next to `Bibliography` and `Bibliography style`. Replace
  with no note `Bibliography` warns and uses the configured one.
- **Shadowed entries warn only when they differ** (whitespace aside), one warning
  per pair of files naming the keys; identical copies (a bibporter subset of the
  master) are silent. Names written as absolute paths are shown by basename.
- **Readers:** compile-time HTML (`biblify-compile.js`) indexes every readable file
  and merges the maps; `\citefile` (`bib-attachments.js`) looks a key up
  strongest-first and resolves attachments against THAT `.bib`'s folder; numbering
  under numeric styles and the reference list follow from the merged map.
- **One-file readers get a merged file** written beside the output as
  `<output>-bibliography.bib` (`writeMergedBibliography`; needs the `Output file`
  config key, which `index.js` sets before the parse): (1) **bibtex, when a key is
  in more than one listed file** — bibtex counts a repeated entry as an ERROR (exit
  2) and latexmk then stops, leaving every citation "?" (verified); with the keys
  apart, LaTeX lists the files themselves, strongest first:
  `\bibliography{note,…,configured}` (basenames, as one file always was — bibtex
  finds each on its search path, so a host's BIBINPUTS must reach the configured
  file's folder); (2) the **runtime Biblify client**, which reads one `bibfile`,
  whenever there are several. The merge is the files strongest-first with every
  entry a stronger file has removed, so `@string`/`@preamble`/comments survive; it
  starts with a `% Generated by jmarkdown` marker, is written only when changed,
  and a file of that name WITHOUT the marker is never overwritten (warn + list the
  files). With several files, one the build cannot read is LEFT OUT of
  `\bibliography` (warned): bibtex stops on a database it cannot open just as on a
  repeated key. One file alone is named regardless, as it always was. On stdout there is nowhere to write it: the files are listed, with a
  warning. A URL bibliography is the runtime client's alone (bibtex and the merge
  leave it out, with a warning).
- Suite: **`tests/bibliographies/run.sh`** (gating) — a project config as Clew
  writes it, HOME isolated; add/replace/list forms/config array/numeric/
  `\fullcite`/`\citefile`, the three LaTeX cases with a real bibtex run, the
  overwrite guard, stdout, the runtime client.

Metadata keys (all `Capitalised Words With Spaces`): `Bibliography` (path, or a list),
`Bibliography mode` (`add`/`replace`), `Bibliography style` (apa/harvard1/vancouver/bjps/chicago/ajp/econometrica/ergo, or a custom `foo.csl`), `Resolve citations`, `Citation tooltips`, `Minimal bibliography` (writes `<out>.cited.bib`), `LaTeX bib style` (natbib `.bst`). Bundled CSL files live in `src/csl/`. `citation-js` is a dependency, loaded via `createRequire` (it's CJS; `require('citation-js')` returns the `Cite` constructor with `Cite.plugins` static). An UNKNOWN key (not in the `.bib`) is left as its literal command in every style — numeric included (Vancouver used to print `[undefined]`, fixed 2026-10) — with one build warning per key, `citation: no bibliography entry for "key"` (`warnMissingKey`; it used to be a bare console line outside the summary); a known key cited with it still resolves. LaTeX is untouched (natbib prints `?`). A NUMERIC style is numeric in print too (2026-10): when the style's own CSL `citation-format` is `numeric` (`cslCitationFormat`, biblify-compile.js — vancouver, or a custom numeric `.csl`), LaTeX gets `\usepackage[numbers,sort&compress]{natbib}` and `\bibliographystyle{unsrtnat}` (numbered by first citation, groups sorted and ranged, as the HTML numbers them — checked through bibtex, both engines); author-date styles keep plainnat/apalike; an explicit `LaTeX bib style` still wins. Vancouver is a whole-document mode; per-section style switching and scoped/sectional bibliographies are HTML-only. Fixtures: `tests/features/citations/` (`bibliography`, `legacy-alias`) — they **must** pin `Bibliography style` in the header, since a global `~/.jmarkdown/config.json` can otherwise supply a machine-specific default and make the goldens non-reproducible. `docs/bibliographic-support.jmd` is deliberately **excluded** from docs-snapshots (external BibTeX), so those fixtures are the only automated cover.

## Style

- ES modules, `import`/`export`. No CommonJS in new code.
- Tabs for indentation in existing files; match the surrounding file's style when editing.
- Single quotes for strings; backticks for template literals.
- Comments are valued — directives in `additional-directives.js` carry block comments explaining *why*, not just *what*. Keep that habit.
- The codebase favours readable verbosity over clever density.

## Working with Jason

- **The handover document** at the top of a session lists open items, but treat it as a reference, not a queue. Jason often redirects to a more pressing issue immediately.
- **Match solution complexity to actual use frequency.** Don't over-engineer infrequent cases (e.g. a registry + post-processing for a problem solved by `if (global.isLatex) return ''`).
- **Architecture is strong; documentation and packaging are the remaining barriers to open-source release.** Don't propose large refactors unless asked.
- Jason actively catches inconsistencies (casing bugs, wrong file versions, misdiagnoses) mid-session. Update without defensiveness — no apology spirals.

## Known bugs (deferred, but don't reintroduce or rely on)

- Dead code after returns in the Mathematica renderer.

(The old `crossrefs`-never-resets bug is **fixed**: the cross-ref table lives in
`crossref.js`, reset per run via `resetCrossrefs()` at the top of
`postProcessHTML`. The codespan-breaks-on-`}` bug is **fixed**: `codespan` picks
a `\mintinline` delimiter the code doesn't contain. Inline code in a **heading**
is the exception (fixed 2026-10): a heading is a moving argument, where `|…|`
delimiters stop pdflatex, so there `codespan` emits `\mintinline{lang}{code}`, or
— when the code holds `#`, `%`, `\` or unbalanced braces, which no argument can
carry verbatim — `\texttt{…}` with every special escaped (`latex-renderer.js`,
`headingCode`). minted 3 copes with `|…|` inside `\textbf`/`\emph`/`\footnote`/
`\href`. Note: minted 3 highlights in a batch, so code appears on the SECOND
compile; the first shows `<MINTED>` placeholders. And a language minted has no
Pygments lexer for — an Obsidian fence such as `dataview`, `tasks`, `query`,
`kanban`, `base`, `mermaid`, `ad-*` — stopped the compile ("Pygments lexer …
is unknown"); `mintedLanguage` now hands minted `text` instead, with one warning
per language per build, for fences and inline code alike (only the first word
of an info string is the language). The list is `src/pygments-lexers.js`,
GENERATED by `scripts/pygments-lexers.py` from the Pygments TeX Live's minted
bundles (`latexminted` loads its own wheel, not the Pygments on PATH) — static,
so goldens don't depend on the machine; re-run it when TeX Live updates
minted.)

## LaTeX document-preparation system

`--to latex` emits a complete, compilable document. Document assembly and metadata
keys, the usage-driven preamble manager, cross-references and counters, and the
remaining pipeline work: the **`jmarkdown-latex-pipeline`** skill
(`.claude/skills/jmarkdown-latex-pipeline/`).

## Future feature: `:::grid`

Reuse the headerless-table tokenizer to parse pipe-delimited cells (`||` = column span, `^` = row span), but emit CSS grid `<div>`s instead of `<table>`. Container attributes like `{columns="..." gap="..."}` feed `grid-template-columns` and `gap`.
