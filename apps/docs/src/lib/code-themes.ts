import type { Theme } from '@pierre/highlights/core';

type Colors = Record<
  'background' | 'text' | 'comment' | 'value' | 'keyword' | 'name' | 'call',
  string
>;

/** Syntax colors taken from the Fuse mark, for the home page and the docs. */
function theme(name: string, appearance: 'light' | 'dark', colors: Colors): Theme {
  const paint = (color: string, ...names: string[]) =>
    Object.fromEntries(names.map((name) => [name, { color }]));
  return {
    name,
    appearance,
    style: {
      'editor.background': colors.background,
      'editor.foreground': colors.text,
      syntax: {
        ...paint(colors.comment, 'comment', 'comment.doc'),
        ...paint(colors.value, 'string', 'string.escape', 'string.special', 'number', 'boolean', 'constant'),
        ...paint(colors.keyword, 'keyword', 'operator.keyword', 'preproc'),
        ...paint(colors.name, 'type', 'constructor', 'property', 'tag', 'label', 'title'),
        ...paint(colors.call, 'function', 'function.method', 'attribute'),
        ...paint(colors.text, 'variable', 'variable.parameter', 'operator', 'punctuation', 'embedded'),
      },
    },
  };
}

export const fuseLight = theme('fuse-light', 'light', {
  background: '#ffffff',
  text: '#3a3556',
  comment: '#6f6a87',
  value: '#a8410c',
  keyword: '#5a41da',
  name: '#181529',
  call: '#5a41da',
});

export const fuseDark = theme('fuse-dark', 'dark', {
  background: '#181529',
  text: '#c9c5dc',
  comment: '#8f89ab',
  value: '#ffb38a',
  keyword: '#a999ff',
  name: '#ffffff',
  call: '#d5ccff',
});
