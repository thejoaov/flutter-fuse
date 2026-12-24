'use client';
import { AnimatePresence, motion } from 'motion/react';
import type { Copy } from './copy';
import { Ring } from './ring';

const pop = {
  initial: { opacity: 0, scale: 0.7 },
  animate: { opacity: 1, scale: 1 },
  exit: { opacity: 0, scale: 0.9 },
  transition: { type: 'spring', stiffness: 320, damping: 26 },
} as const;

function AppIcon({ designed }: { designed: boolean }) {
  return (
    <span className="phone-icon phone-icon-app">
      <AnimatePresence initial={false}>
        {designed && (
          <motion.svg key="icon" viewBox="0 0 60 60" {...pop} aria-hidden="true">
            <rect width="60" height="60" fill="#f26b21" />
            <circle cx="30" cy="30" r="15" fill="none" stroke="#fff" strokeOpacity="0.35" strokeWidth="6.5" />
            <path d="M30 15a15 15 0 1 1-14.3 10.5" fill="none" stroke="#fff" strokeWidth="6.5" strokeLinecap="round" />
          </motion.svg>
        )}
      </AnimatePresence>
    </span>
  );
}

/** A home screen that follows the steps of the config. */
export function Phone({
  platform,
  step,
  copy,
}: {
  platform: 'ios' | 'android';
  step: number;
  copy: Copy['stage'];
}) {
  const ios = platform === 'ios';
  const widget = step >= 4;
  return (
    <div className={`phone phone-${platform}`}>
      <div className="phone-screen">
        <div className="phone-status">
          <span>9:41</span>
          <span className="phone-battery" />
        </div>

        <motion.div layout className="phone-grid">
          <AnimatePresence mode="popLayout">
            {widget && (
              <motion.div key="widget" layout {...pop} className="phone-widget">
                <Ring days={12} />
                {!ios && <span>{copy.days}</span>}
              </motion.div>
            )}
          </AnimatePresence>
          <motion.div layout className="phone-app">
            <AppIcon designed={step >= 2} />
            <span className="phone-label">{step >= 1 ? 'Streaks' : 'streaks'}</span>
          </motion.div>
          {Array.from({ length: widget ? (ios ? 5 : 3) : 7 }, (_, index) => (
            <motion.div layout key={index} className="phone-app">
              <span className="phone-icon" />
              <span className="phone-label phone-label-blank" />
            </motion.div>
          ))}
        </motion.div>

        <div className="phone-dock">
          {Array.from({ length: 4 }, (_, index) => (
            <span key={index} className="phone-icon" />
          ))}
        </div>

        <AnimatePresence>
          {step === 3 && (
            <motion.div
              key="alert"
              className="phone-dim"
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
            >
              <motion.div className="phone-alert" {...pop}>
                <strong>{ios ? copy.iosAlert : copy.androidAlert}</strong>
                {ios && <p>{copy.camera}</p>}
                <div>
                  <span>{ios ? copy.deny : copy.androidAllow}</span>
                  <span>{ios ? copy.allow : copy.androidDeny}</span>
                </div>
              </motion.div>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </div>
  );
}
