import { codeToTokens } from '@pierre/highlights';
import { fuseDark, fuseLight } from '@/lib/code-themes';

export type Line = { text: string; color?: string }[];

/** Colors code at build time, so the page ships no highlighter. */
export function highlight(code: string, lang: string, theme: 'light' | 'dark' = 'dark'): Line[] {
  const { tokens } = codeToTokens(code.trim(), {
    lang,
    theme: theme === 'dark' ? fuseDark : fuseLight,
  });
  return tokens.map((line) => line.map(({ content, color }) => ({ text: content, color })));
}
