'use client';
import { motion, useReducedMotion } from 'motion/react';

/** The pennant folds into place once, when the page opens. */
export function OpeningMark() {
  const still = useReducedMotion();
  return (
    <svg viewBox="250 105 560 815" className="hero-mark" aria-hidden="true">
      <motion.g
        initial={still ? false : { scaleY: 0 }}
        animate={{ scaleY: 1 }}
        transition={{ delay: 0.5, duration: 0.55, ease: [0.2, 0.9, 0.3, 1] }}
        style={{ transformOrigin: '50% 0%', transformBox: 'fill-box' }}
      >
        <path d="M346 402H756L346 895Z" fill="#fff" stroke="#cdc5fb" strokeWidth="20" />
        <path d="M514 402H656L346 774.5V601Z" fill="#d5ccff" />
      </motion.g>
      <motion.path
        d="M273 129H787L273 738Z"
        fill="#7b64f7"
        initial={still ? false : { scaleX: 0 }}
        animate={{ scaleX: 1 }}
        transition={{ duration: 0.55, ease: [0.2, 0.9, 0.3, 1] }}
        style={{ transformOrigin: '0% 50%', transformBox: 'fill-box' }}
      />
    </svg>
  );
}
