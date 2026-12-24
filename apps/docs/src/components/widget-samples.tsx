import { basePath } from '@/lib/shared';

/** The drawings of the example app, as the system shows them. */
export function WidgetSamples({
  small,
  medium,
  all = false,
}: {
  small: string;
  medium: string;
  all?: boolean;
}) {
  const image = (file: string, alt: string, width: number, height: number) => (
    // eslint-disable-next-line @next/next/no-img-element
    <img
      key={file}
      src={`${basePath}/${file}.png`}
      alt={alt}
      width={width}
      height={height}
      className="m-0 h-auto w-full rounded-[1.4rem] ring-1 ring-fd-border"
    />
  );
  return (
    <div className="not-prose my-6 grid max-w-xl grid-cols-[1fr_2.06fr] gap-4">
      {image('streak_small', small, 510, 510)}
      {image('streak_medium_dark', medium, 1050, 510)}
      {all && image('streak_small_dark', '', 510, 510)}
      {all && image('streak_medium', '', 1050, 510)}
    </div>
  );
}
