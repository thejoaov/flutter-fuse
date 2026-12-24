'use client';
import { motion, useReducedMotion, useScroll, useSpring, useTransform } from 'motion/react';
import { useRef } from 'react';
import { CodeFile } from './code';
import type { Line } from './highlight';

/** Three files hinged together. The native sides open as the person scrolls. */
export function Triptych({ dart, swift, kotlin }: { dart: Line[]; swift: Line[]; kotlin: Line[] }) {
  const ref = useRef<HTMLDivElement>(null);
  const still = useReducedMotion();
  const { scrollYProgress } = useScroll({ target: ref, offset: ['start 90%', 'center 55%'] });
  const open = useSpring(scrollYProgress, { stiffness: 140, damping: 28 });
  const left = useTransform(open, [0, 1], [84, 0]);
  const right = useTransform(open, [0, 1], [-84, 0]);

  return (
    <div ref={ref} className="triptych">
      <motion.div className="triptych-left" style={still ? undefined : { rotateY: left }}>
        <CodeFile name="Battery.swift" lines={swift} />
      </motion.div>
      <CodeFile name="battery.native.dart" lines={dart} tone="light" />
      <motion.div className="triptych-right" style={still ? undefined : { rotateY: right }}>
        <CodeFile name="Battery.kt" lines={kotlin} />
      </motion.div>
    </div>
  );
}
