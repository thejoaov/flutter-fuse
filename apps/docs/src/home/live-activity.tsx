'use client';

import { Coffee, RotateCcw, Timer } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import type { Copy } from './copy';

const duration = 180;
const formatTime = (seconds: number) =>
  Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0');

/** Both surfaces read the same deadline, including after a background tab resumes. */
export function LiveActivity({ copy }: { copy: Copy['activity'] }) {
  const preview = useRef<HTMLDivElement>(null);
  const [deadline, setDeadline] = useState<number>();
  const [remaining, setRemaining] = useState(duration);
  const [total, setTotal] = useState(duration);
  const [announcement, setAnnouncement] = useState('');
  const [skipped, setSkipped] = useState(false);

  useEffect(() => {
    const observer = new IntersectionObserver(([entry]) => {
      if (!entry.isIntersecting) return;
      const end = Date.now() + duration * 1000;
      setDeadline((previous) => previous ?? end);
      observer.disconnect();
    });
    if (preview.current) observer.observe(preview.current);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (!deadline) return;
    const tick = () => {
      const seconds = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
      setRemaining(seconds);
      if (seconds === 0) window.clearInterval(interval);
    };
    const interval = window.setInterval(tick, 1000);
    tick();
    document.addEventListener('visibilitychange', tick);
    return () => {
      window.clearInterval(interval);
      document.removeEventListener('visibilitychange', tick);
    };
  }, [deadline]);

  const clock = formatTime(remaining);
  const running = remaining > 0;
  const status = skipped ? copy.skipped : copy.ready;

  function extend() {
    const now = Date.now();
    setDeadline((end) => (end ?? now + duration * 1000) + 30000);
    setTotal((value) => value + 30);
    setAnnouncement(copy.extra + ', ' + formatTime(remaining + 30));
  }

  function toggle() {
    setSkipped(running);
    setAnnouncement('');
    setTotal(duration);
    setRemaining(running ? 0 : duration);
    setDeadline(running ? 0 : Date.now() + duration * 1000);
  }

  return (
    <div className="activity-preview" ref={preview} role="group" aria-label={copy.preview}>
      <div className="activity-compact" aria-hidden="true">
        <Timer size={20} /> {running ? clock : '80°C'}
      </div>
      <div className="activity-card">
        <div className="activity-info">
          <span className="activity-dial" aria-hidden="true">
            <svg viewBox="0 0 80 80">
              <circle cx="40" cy="40" r="36" opacity=".2" />
              <circle cx="40" cy="40" r="36" pathLength={1} strokeDasharray={1}
                strokeDashoffset={1 - remaining / total} transform="rotate(-90 40 40)" />
            </svg>
            <Coffee size="45%" />
          </span>
          <div>
            <strong>{copy.tea}</strong>
            <span>80°C</span>
          </div>
          <span className="activity-clock" role="timer">{clock}</span>
        </div>
        <div className="activity-actions">
          {running && <button type="button" onClick={extend}>+30 s</button>}
          {!running && <span>{status}</span>}
          <button type="button" onClick={toggle}>
            {!running && <RotateCcw size={16} aria-hidden="true" />}
            {running ? copy.skip : copy.again}
          </button>
        </div>
        <span className="sr-only" role="status">
          {running ? announcement : status}
        </span>
      </div>
    </div>
  );
}
