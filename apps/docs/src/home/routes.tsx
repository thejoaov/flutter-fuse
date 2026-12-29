'use client';
import { ArrowLeft, Check, ChevronRight, FileCode, FolderOpen, MapPin } from 'lucide-react';
import { motion, useReducedMotion } from 'motion/react';
import { useRef, useState } from 'react';
import { CodeFile, CodeLine } from './code';
import type { Copy } from './copy';
import type { Line } from './highlight';
import { Ring } from './ring';

const profiles = [
  { id: '0042', name: 'Lia', days: 12 },
  { id: '0017', name: 'Tom', days: 21 },
];
const files = ['index.dart', 'profile/[id].dart', '+not-found.dart'];
const paths = ['/', ...profiles.map(({ id }) => `/profile/${id}`), '/oops'];

export function RouteExplorer({ copy, calls }: { copy: Copy['router']; calls: Line[][] }) {
  const [stack, setStack] = useState([0, 1]);
  const current = stack[stack.length - 1];
  const profile = profiles[current - 1];
  const selected = profile ? 1 : current === 0 ? 0 : 2;
  const still = useReducedMotion();

  function open(page: number) {
    if (page !== current) setStack([...stack, page]);
  }

  return (
    <div className="route-example">
      <div className="route-files" role="group" aria-label={copy.files}>
        <div><FolderOpen aria-hidden size={21} />lib/app/</div>
        {files.map((file, i) => (
          <button key={file} aria-pressed={selected === i} onClick={() => open([0, profile ? current : 1, 3][i])}>
            <FileCode aria-hidden size={18} />{file}
          </button>
        ))}
      </div>
      <div className="route-browser">
        <div className="route-address">
          <button aria-label={copy.back} disabled={stack.length === 1} onClick={() => setStack(stack.slice(0, -1))}>
            <ArrowLeft aria-hidden size={20} />
          </button>
          <code aria-live="polite">{paths[current]}</code>
        </div>
        <div className="route-screen">
          <motion.div key={current} className="route-person" initial={still ? false : { opacity: 0, x: 16 }}
            animate={{ opacity: 1, x: 0 }} transition={{ duration: 0.2 }}>
            {profile && <Ring days={profile.days} />}
            <div>
              <strong>{profile?.name ?? (current === 0 ? copy.home : copy.missing)}</strong>
              {profile && <p>{profile.days} {copy.days}</p>}
            </div>
          </motion.div>
          {current === 3 ? (
            <button className="home-button" onClick={() => open(0)}>{copy.returnHome}</button>
          ) : (
            <div className="route-ids">
              {profiles.map(({ id, name }, i) => (
                <button key={id} aria-pressed={current === i + 1} onClick={() => open(i + 1)}>
                  {name} · {id}
                </button>
              ))}
            </div>
          )}
        </div>
        <code className="route-call" tabIndex={0}><CodeLine line={calls[current][0]} /></code>
      </div>
    </div>
  );
}

const platforms = {
  ios: ['iOS', 'SwiftUI', 'swift'],
  android: ['Android', 'Compose', 'kt'],
  web: ['Web', 'Flutter', 'dart'],
} as const;
type Platform = keyof typeof platforms;

export function NativeRoutes({ copy, screens }: { copy: Copy['nativeRoutes']; screens: Record<Platform, Line[]> }) {
  const [platform, setPlatform] = useState<Platform>('ios');
  const [city, setCity] = useState<string>();
  const [, framework, extension] = platforms[platform];
  // Move keyboard focus only when the control that triggered the change disappears.
  const restoreFocus = useRef(false);
  function updateCity(value?: string) {
    restoreFocus.current = true;
    setCity(value);
  }
  function focusNext(button: HTMLButtonElement | null) {
    if (button && restoreFocus.current) {
      button.focus({ preventScroll: true });
      restoreFocus.current = false;
    }
  }
  const still = useReducedMotion();
  return (
    <div className="city-example">
      <div className="city-demo">
        <div className="city-platforms" role="group" aria-label={copy.platforms}>
          {(Object.keys(platforms) as Platform[]).map((key) => (
            <button key={key} aria-pressed={platform === key} onClick={() => {
              setPlatform(key);
              setCity(undefined);
            }}>{platforms[key][0]}</button>
          ))}
        </div>
        <div className="city-stack" data-platform={platform}>
          <div className="city-base">
            <code>Flutter</code>
            <span aria-live="polite">{city && <>{copy.result}<strong>{city}</strong></>}</span>
            {city && <button ref={focusNext} className="home-button" onClick={() => updateCity()}>{copy.again}</button>}
          </div>
          {!city && (
            <motion.div key={platform} className="city-view" initial={still ? false : { y: 18, opacity: 0 }}
              animate={{ y: 0, opacity: 1 }} transition={{ duration: 0.2 }}>
              <div><code>/cities</code><span>{framework}</span></div>
              <strong>{copy.select}</strong>
              {['Recife', 'Fortaleza'].map((name, i) => (
                <button key={name} ref={i === 0 ? focusNext : undefined} onClick={() => updateCity(name)}>
                  <MapPin aria-hidden size={18} />{name}<ChevronRight aria-hidden size={18} />
                </button>
              ))}
            </motion.div>
          )}
        </div>
        <code className="city-await">
          {city ? <><Check aria-hidden size={17} />city = '{city}'</> : 'await fuse.router.push<String>(Routes.cities())'}
        </code>
      </div>
      <CodeFile name={`lib/app/cities.${extension}`} lines={screens[platform]} />
    </div>
  );
}
