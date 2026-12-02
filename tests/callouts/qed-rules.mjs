// node qed-rules.mjs <jmarkdown.css>
//
// The proof ∎ rules in jmarkdown.css (the owner, 2026-12-02): a proof that
// ends in a list, a code block, a display or a numbered equation keeps its ∎
// on its own last line. Their selectors are Clew-app's preview.css rule's
// (39d49bd), which Clew's pages add after this stylesheet, so the two must
// not drift. Their effect was measured in a browser; this checks only that
// each rule is still there, selectors and declarations, and fails naming the
// one that is not. It is in the callouts suite because that suite already
// reads the stylesheet.
import fs from 'fs';

const RULES = [
	[".proof-env:has(> .qed), .proof-env > p:has(> mjx-container[display='true'] ~ .qed:last-child)",
		{ position: 'relative' }],
	[".proof-env > .qed, .proof-env > p > mjx-container[display='true'] ~ .qed:last-child",
		{ float: 'none', position: 'absolute', right: '0', bottom: '0' }],
	['.proof-env > pre:has(+ .qed)', { 'padding-right': '1.5em' }],
	['.proof-env > :is(ul, ol):has(+ .qed) > li:last-child', { 'padding-right': '1.5em' }],
	['.proof-env > .equation + .qed', { position: 'static', display: 'block', 'text-align': 'right' }],
];

// One spelling for a selector: single spaces, none around combinators, commas
// or parentheses, single quotes.
const tidy = (s) => s.replace(/"/g, "'").replace(/\s+/g, ' ').trim().replace(/\s*([>+~,()])\s*/g, '$1');
// A selector list's selectors, split at its top-level commas, sorted.
const selectors = (list) => {
	const out = [];
	let depth = 0, start = 0;
	const s = tidy(list);
	for (let i = 0; i < s.length; i++) {
		if (s[i] === '(') depth++;
		else if (s[i] === ')') depth--;
		else if (s[i] === ',' && depth === 0) { out.push(s.slice(start, i)); start = i + 1; }
	}
	out.push(s.slice(start));
	return out.sort().join(',');
};

const css = fs.readFileSync(process.argv[2], 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
const found = new Map();
for (const [, sel, body] of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
	const decls = found.get(selectors(sel)) || {};
	for (const d of body.split(';')) {
		const i = d.indexOf(':');
		if (i > 0) decls[d.slice(0, i).trim()] = d.slice(i + 1).trim().replace(/\s+/g, ' ');
	}
	found.set(selectors(sel), decls);
}

const problems = [];
for (const [sel, want] of RULES) {
	const have = found.get(selectors(sel));
	if (!have) { problems.push(`missing rule: ${sel}`); continue; }
	for (const [prop, value] of Object.entries(want)) {
		if (have[prop] !== value) problems.push(`${sel}: ${prop} is ${have[prop] ?? 'unset'}, not ${value}`);
	}
}
if (problems.length) { console.error(problems.join('\n')); process.exit(1); }
