import type { ReactNode } from 'react';
import type { Line } from './highlight';

export function CodeLine({ line }: { line: Line }) {
  return (
    <>
      {line.length === 0
        ? '\n'
        : line.map((token, index) => (
            <span key={index} style={{ color: token.color }}>
              {token.text}
            </span>
          ))}
    </>
  );
}

/** A file, with its name on top. */
export function CodeFile({
  name,
  lines,
  tone = 'dark',
  className = '',
  children,
}: {
  name: string;
  lines?: Line[];
  tone?: 'light' | 'dark';
  className?: string;
  children?: ReactNode;
}) {
  return (
    <figure className={`home-file home-file-${tone} ${className}`}>
      <figcaption>{name}</figcaption>
      <pre tabIndex={0}>
        <code>
          {children ??
            lines?.map((line, index) => (
              <span key={index} className="block">
                <CodeLine line={line} />
              </span>
            ))}
        </code>
      </pre>
    </figure>
  );
}
