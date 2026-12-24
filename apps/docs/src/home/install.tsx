'use client';
import { useCopyButton } from 'fumadocs-ui/utils/use-copy-button';
import { Check, Copy as CopyIcon } from 'lucide-react';
import type { Copy } from './copy';

const command = "flutter pub add 'dev:fuse_cli@^0.1.0'";

export function Install({ copy }: { copy: Copy['hero'] }) {
  const [copied, onCopy] = useCopyButton(() => navigator.clipboard.writeText(command));
  const Icon = copied ? Check : CopyIcon;
  return (
    <div className="home-install">
      <code>{command}</code>
      <button type="button" onClick={onCopy} aria-label={copied ? copy.copied : copy.copy}>
        <Icon size={18} aria-hidden="true" />
      </button>
    </div>
  );
}
