'use client';
import { useId, useState } from 'react';
import { CodeFile, CodeLine } from './code';
import type { Copy } from './copy';
import type { Line } from './highlight';
import { Ring } from './ring';

/** The slider changes the data, and the drawings follow as after `update`. */
export function Widgets({ lines, copy }: { lines: Line[]; copy: Copy['widgets'] }) {
  const [days, setDays] = useState(12);
  const id = useId();

  return (
    <div className="widgets">
      <div className="widgets-shown">
        <figure>
          <div className="widget widget-small">
            <Ring days={days} />
          </div>
          <figcaption>{copy.small}</figcaption>
        </figure>
        <figure>
          <div className="widget widget-medium">
            <Ring days={days} />
            <span>{copy.days}</span>
          </div>
          <figcaption>{copy.medium}</figcaption>
        </figure>
        <div className="widgets-slider">
          <label htmlFor={id}>{copy.slider}</label>
          <input
            id={id}
            type="range"
            min={1}
            max={30}
            value={days}
            onChange={(event) => setDays(Number(event.target.value))}
            style={{ '--fill': `${((days - 1) / 29) * 100}%` } as React.CSSProperties}
          />
          <output htmlFor={id}>{days}</output>
        </div>
      </div>
      <CodeFile name="streak_widget.dart">
        {lines.map((line, index) => (
          <span key={index} className="block">
            <CodeLine
              line={line.map((token) => ({ ...token, text: token.text.replace('DAYS', String(days)) }))}
            />
          </span>
        ))}
      </CodeFile>
    </div>
  );
}
