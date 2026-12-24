'use client';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import { useState } from 'react';
import type { Copy } from './copy';

const yours = ['fuse.yaml', 'lib/', 'assets/icon.png', 'plugins/', 'pubspec.yaml'];
const generated = {
  ios: [
    'Runner.xcodeproj',
    'Runner/Info.plist',
    'Runner/AppDelegate.swift',
    'Runner/Runner.entitlements',
    'Runner/Assets.xcassets',
    'StreakWidget/',
  ],
  android: [
    'settings.gradle.kts',
    'gradle.properties',
    'app/build.gradle.kts',
    'app/src/main/AndroidManifest.xml',
    'app/src/main/kotlin/MainActivity.kt',
    'app/src/main/res/',
  ],
};

// Fixed values keep the server and the browser in agreement.
const falls = [
  { x: -46, rotate: -28 },
  { x: 30, rotate: 19 },
  { x: -14, rotate: 34 },
  { x: 58, rotate: -16 },
  { x: -70, rotate: 22 },
  { x: 12, rotate: -38 },
];

export function Folders({ copy }: { copy: Copy['folders'] }) {
  const [present, setPresent] = useState(true);
  const still = useReducedMotion();

  return (
    <div className="folders">
      <div className="folders-yours">
        <h3>{copy.yours}</h3>
        <ul>
          {yours.map((file) => (
            <li key={file}>{file}</li>
          ))}
        </ul>
      </div>

      <div className="folders-generated">
        <h3>{copy.generated}</h3>
        <div className="folders-pair">
          {Object.entries(generated).map(([folder, files], column) => (
            <div key={folder}>
              <p className="folders-name" data-gone={present ? undefined : ''}>
                {folder}/
              </p>
              <ul>
                <AnimatePresence initial={false}>
                  {present &&
                    files.map((file, index) => (
                      <motion.li
                        key={file}
                        initial={still ? { opacity: 0 } : { opacity: 0, rotateX: -95 }}
                        animate={{
                          opacity: 1,
                          rotateX: 0,
                          transition: { delay: still ? 0 : column * 0.12 + index * 0.07, duration: 0.35 },
                        }}
                        exit={
                          still
                            ? { opacity: 0 }
                            : {
                                ...falls[(index + column * 2) % falls.length],
                                y: 420,
                                opacity: [1, 1, 0],
                                transition: { duration: 0.75, ease: [0.5, 0, 0.9, 0.6], delay: (files.length - index) * 0.035 },
                              }
                        }
                      >
                        {file}
                      </motion.li>
                    ))}
                </AnimatePresence>
              </ul>
            </div>
          ))}
          <p className="folders-gone" role="status" data-shown={present ? undefined : ''}>
            {present ? '' : copy.gone}
          </p>
        </div>
      </div>

      <div className="folders-run">
        <code>{present ? 'rm -rf ios android' : 'dart run fuse_cli prebuild'}</code>
        <button type="button" className="home-button home-button-ink" onClick={() => setPresent(!present)}>
          {present ? copy.remove : copy.build}
        </button>
      </div>
    </div>
  );
}
