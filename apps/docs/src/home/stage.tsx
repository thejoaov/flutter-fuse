'use client';
import {
  AnimatePresence,
  motion,
  useMotionValueEvent,
  useReducedMotion,
  useScroll,
  useSpring,
  useTransform,
} from 'motion/react';
import { useEffect, useRef, useState } from 'react';
import { CodeFile, CodeLine } from './code';
import type { Copy } from './copy';
import type { Line } from './highlight';
import { Phone } from './phone';

export type StepLine = { step: number; line: Line };

/**
 * The config grows while the person scrolls, and both home screens follow it.
 * The phones start folded behind the file and open like the mark of Fuse.
 */
export function Stage({ lines, copy }: { lines: StepLine[]; copy: Copy['stage'] }) {
  const section = useRef<HTMLElement>(null);
  const last = copy.steps.length - 1;
  const [step, setStep] = useState(0);
  const still = useReducedMotion() ?? false;
  // Match the static first frame until hydration, even with reduced motion.
  useEffect(() => {
    if (still) setStep(last);
  }, [still, last]);

  const { scrollYProgress } = useScroll({ target: section, offset: ['start start', 'end end'] });
  useMotionValueEvent(scrollYProgress, 'change', (value) => {
    if (!still) setStep(Math.min(last, Math.max(0, Math.floor(value * (last + 1)))));
  });

  const { scrollYProgress: entry } = useScroll({ target: section, offset: ['start 75%', 'start start'] });
  const open = useSpring(entry, { stiffness: 140, damping: 28 });
  const left = useTransform(open, [0, 1], [62, 0]);
  const right = useTransform(open, [0, 1], [-62, 0]);

  return (
    <section ref={section} className="stage" aria-label={copy.label}>
      <div className="stage-pin">
        <div className="stage-caption" aria-live="polite">
          <AnimatePresence mode="wait" initial={false}>
            <motion.p
              key={step}
              initial={{ opacity: 0, y: 14 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -14 }}
              transition={{ duration: 0.18 }}
            >
              {copy.steps[step]}
            </motion.p>
          </AnimatePresence>
        </div>

        <div className="stage-set">
          <motion.div className="stage-phone stage-phone-left" style={still ? undefined : { rotateY: left }}>
            <Phone platform="ios" step={step} copy={copy} />
          </motion.div>

          <CodeFile name="fuse.yaml" className="stage-file">
            <AnimatePresence initial={false}>
              {lines
                .filter((line) => line.step <= step)
                .map(({ step: from, line }) => {
                  const key = lines.findIndex((other) => other.line === line);
                  return (
                    <motion.span
                      key={key}
                      className="stage-line"
                      data-new={from === step && step > 0 ? '' : undefined}
                      initial={{ height: 0, opacity: 0 }}
                      animate={{ height: 'auto', opacity: 1 }}
                      exit={{ height: 0, opacity: 0 }}
                      transition={{ duration: 0.25 }}
                    >
                      <CodeLine line={line} />
                    </motion.span>
                  );
                })}
            </AnimatePresence>
          </CodeFile>

          <motion.div className="stage-phone stage-phone-right" style={still ? undefined : { rotateY: right }}>
            <Phone platform="android" step={step} copy={copy} />
          </motion.div>
        </div>
      </div>
    </section>
  );
}
