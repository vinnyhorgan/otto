// the forge's editor.  Copyright (C) 2026 Vinny Horgan.  GPL v2, no warranty.
//
// the forge's editor: CodeMirror 6 with a hand-written pceas/HuC6280
// language mode and the otto theme. Exposed to the page as window.OttoEditor.

import {
  EditorView, keymap, lineNumbers, drawSelection,
  highlightActiveLine, highlightActiveLineGutter,
} from '@codemirror/view';
import { EditorState, Prec } from '@codemirror/state';
import { defaultKeymap, history, historyKeymap, indentWithTab } from '@codemirror/commands';
import {
  StreamLanguage, syntaxHighlighting, HighlightStyle, bracketMatching, indentUnit,
} from '@codemirror/language';
import { searchKeymap, highlightSelectionMatches } from '@codemirror/search';
import { tags as t } from '@lezer/highlight';

/* ------------------------- pceas language mode ------------------------- */

const set = (s) => new Set(s.split(' '));

// The full HuC6280 instruction set (6502 + 65C02 + Hudson extensions),
// plus `call` — the otto library's far-call macro, used like an opcode.
const OPCODES = set(
  'adc and asl bcc bcs beq bit bmi bne bpl bra brk bsr bvc bvs ' +
  'cla clc cld cli clv clx cly cmp cpx cpy csh csl dec dex dey eor ' +
  'inc inx iny jmp jsr lda ldx ldy lsr nop ora pha php phx phy pla plp plx ply ' +
  'rol ror rti rts sax say sbc sec sed sei set smb st0 st1 st2 sta stx sty stz sxy ' +
  'tai tam tax tay tdd tia tii tin tma trb tsb tst tsx txa txs tya ' +
  'bbr0 bbr1 bbr2 bbr3 bbr4 bbr5 bbr6 bbr7 bbs0 bbs1 bbs2 bbs3 bbs4 bbs5 bbs6 bbs7 ' +
  'rmb0 rmb1 rmb2 rmb3 rmb4 rmb5 rmb6 rmb7 smb0 smb1 smb2 smb3 smb4 smb5 smb6 smb7 ' +
  'call'
);

// pceas pseudo-ops (with or without a leading dot).
const DIRECTIVES = set(
  'include incbin incchr incchrpal incpal incbat incspr incsprpal ' +
  'inctile inctilepal incmap incmask incblk ' +
  'db dw dwl dwh dd byte word dword ds fill ascii ' +
  'org bank page align equ const rsset rs struct ends label alias ' +
  'code data bss zp zeropage segment ' +
  'proc endp procgroup endprocgroup macro endm endmacro func ' +
  'if else endif ifdef ifndef fail ' +
  'list nolist mlist nomlist opt outbin outzx0 padchr encoding'
);

const IDENT = /^[A-Za-z_][A-Za-z0-9_]*/;

const pceas = StreamLanguage.define({
  name: 'pceas',
  token(stream) {
    // Column 0 is meaningful in pceas: identifiers there are label definitions.
    if (stream.sol() && stream.match(/^[.!]?[A-Za-z_][A-Za-z0-9_]*:?/)) {
      const word = stream.current().replace(/:$/, '').replace(/^[.!]/, '').toLowerCase();
      // A directive or opcode accidentally placed at column 0 still reads right.
      if (DIRECTIVES.has(word)) return 'meta';
      if (OPCODES.has(word)) return 'keyword';
      return 'labelName';
    }
    if (stream.eatSpace()) return null;
    const ch = stream.peek();
    if (ch === ';') { stream.skipToEnd(); return 'comment'; }
    if (ch === '"' || ch === "'") {
      const q = stream.next();
      while (!stream.eol()) {
        const c = stream.next();
        if (c === '\\') stream.next();
        else if (c === q) break;
      }
      return 'string';
    }
    if (ch === '$') { stream.next(); return stream.eatWhile(/[0-9A-Fa-f]/) ? 'number' : 'operator'; }
    if (ch === '%') { stream.next(); return stream.eatWhile(/[01]/) ? 'number' : 'operator'; }
    if (/[0-9]/.test(ch)) { stream.eatWhile(/[0-9A-Fa-f]/); return 'number'; }
    // .local / !local labels referenced in operands (bra .loop)
    if ((ch === '.' || ch === '!') && stream.match(/^[.!][A-Za-z_][A-Za-z0-9_]*/)) {
      const word = stream.current().slice(1).toLowerCase();
      return DIRECTIVES.has(word) ? 'meta' : 'labelName';
    }
    if (stream.match(IDENT)) {
      const word = stream.current().toLowerCase();
      if (OPCODES.has(word)) return 'keyword';
      if (DIRECTIVES.has(word)) return 'meta';
      return null;
    }
    stream.next();
    return /[#<>^=+\-*/&|~]/.test(ch) ? 'operator' : null;
  },
  languageData: {
    commentTokens: { line: ';' },
  },
});

/* ------------------------------ otto theme ----------------------------- */

const ottoHighlight = HighlightStyle.define([
  { tag: t.keyword, color: '#ff8c3b' },
  { tag: t.meta, color: '#4cc9f0' },
  { tag: t.labelName, color: '#e8e8e8', fontWeight: 'bold' },
  { tag: t.number, color: '#d9a35f' },
  { tag: t.string, color: '#9ece6a' },
  { tag: t.comment, color: '#5f5f68' },
  { tag: t.operator, color: '#9a9aa2' },
]);

const ottoTheme = EditorView.theme({
  '&': { backgroundColor: '#101014', color: '#d8d8d8', height: '100%' },
  '.cm-scroller': {
    fontFamily: 'ui-monospace, "Cascadia Mono", Menlo, monospace',
    fontSize: '13px',
    lineHeight: '1.45',
  },
  '.cm-content': { caretColor: '#ff8c3b', padding: '10px 0' },
  '.cm-cursor, .cm-dropCursor': { borderLeftColor: '#ff8c3b' },
  '&.cm-focused': { outline: 'none' },
  '&.cm-focused > .cm-scroller > .cm-selectionLayer .cm-selectionBackground, .cm-selectionBackground, ::selection':
    { backgroundColor: '#26364a' },
  '.cm-gutters': { backgroundColor: '#101014', color: '#44444c', border: 'none' },
  '.cm-activeLine': { backgroundColor: 'rgba(255,255,255,0.025)' },
  '.cm-activeLineGutter': { backgroundColor: 'transparent', color: '#ff8c3b' },
  '.cm-matchingBracket, &.cm-focused .cm-matchingBracket':
    { backgroundColor: 'rgba(76,201,240,0.15)', outline: 'none' },
  '.cm-selectionMatch': { backgroundColor: 'rgba(255,140,59,0.15)' },
  '.cm-searchMatch': { backgroundColor: 'rgba(76,201,240,0.25)' },
  '.cm-searchMatch.cm-searchMatch-selected': { backgroundColor: 'rgba(255,140,59,0.4)' },
  '.cm-panels': { backgroundColor: '#16161a', color: '#bbb' },
  '.cm-panels.cm-panels-bottom': { borderTop: '1px solid #333' },
  '.cm-panel input, .cm-panel button, .cm-panel label': {
    font: '12px ui-monospace, "Cascadia Mono", Menlo, monospace',
  },
  '.cm-panel input': {
    backgroundColor: '#101014', color: '#d8d8d8',
    border: '1px solid #3a3a42', borderRadius: '4px',
  },
  '.cm-panel button': {
    backgroundColor: '#26262c', color: '#bbb',
    border: '1px solid #3a3a42', borderRadius: '4px',
  },
  '.cm-tooltip': { backgroundColor: '#16161a', border: '1px solid #3a3a42' },
}, { dark: true });

/* -------------------------------- API ---------------------------------- */

function create(opts) {
  const view = new EditorView({
    parent: opts.parent,
    state: EditorState.create({
      doc: opts.doc || '',
      extensions: [
        // beats defaultKeymap's Mod-Enter (insertBlankLine)
        Prec.highest(keymap.of([{
          key: 'Mod-Enter',
          run: () => { if (opts.onSubmit) opts.onSubmit(); return true; },
        }])),
        lineNumbers(),
        highlightActiveLineGutter(),
        history(),
        drawSelection(),
        EditorState.allowMultipleSelections.of(true),
        bracketMatching(),
        highlightActiveLine(),
        highlightSelectionMatches(),
        keymap.of([...defaultKeymap, ...historyKeymap, ...searchKeymap, indentWithTab]),
        pceas,
        syntaxHighlighting(ottoHighlight),
        EditorState.tabSize.of(8),
        indentUnit.of('\t'),
        ottoTheme,
        EditorView.updateListener.of((u) => {
          if (u.docChanged && opts.onChange) opts.onChange();
        }),
      ],
    }),
  });
  return {
    view,
    getValue: () => view.state.doc.toString(),
    setValue: (v) => view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: v } }),
    focus: () => view.focus(),
  };
}

window.OttoEditor = { create };
