import type { Metadata } from 'next';
import Link from 'next/link';
import { LiveActivity } from '@/home/live-activity';
import { CodeFile, CodeLine } from '@/home/code';
import { copy as copies } from '@/home/copy';
import { Folders } from '@/home/folders';
import { highlight } from '@/home/highlight';
import { Install } from '@/home/install';
import { OpeningMark } from '@/home/opening-mark';
import { NativeRoutes, RouteExplorer } from '@/home/routes';
import { batteryDart, batteryKotlin, batterySwift, batteryUse, cityScreens, config, plist, plugin, streak, teaTimer } from '@/home/snippets';
import { Stage } from '@/home/stage';
import { Triptych } from '@/home/triptych';
import { Widgets } from '@/home/widgets';
import type { Lang } from '@/lib/i18n';
import { alternates, basePath, repository } from '@/lib/shared';

export async function generateMetadata({ params }: PageProps<'/[lang]'>): Promise<Metadata> {
  const lang = (await params).lang as Lang;
  const { metaTitle, metaDescription } = copies[lang];
  return {
    title: { absolute: metaTitle },
    description: metaDescription,
    alternates: alternates(lang, '/'),
    openGraph: { title: metaTitle, description: metaDescription, images: `${basePath}/og/docs/${lang}/image.png` },
  };
}

export default async function HomePage({ params }: PageProps<'/[lang]'>) {
  const lang = (await params).lang as Lang;
  const copy = copies[lang];
  const docs = `/${lang}/docs`;

  const steps = config(copy.stage.camera);
  const [yaml, dart, swift, kotlin, use, widget, activity, pluginCode, plistCode] = [
    highlight(steps.map((line) => line.text).join('\n'), 'yaml'),
    highlight(batteryDart, 'dart', 'light'),
    highlight(batterySwift, 'swift'),
    highlight(batteryKotlin, 'kotlin'),
    highlight(batteryUse, 'dart'),
    highlight(streak(copy.widgets.days), 'dart'),
    highlight(teaTimer(copy.activity), 'dart'),
    highlight(plugin, 'dart', 'light'),
    highlight(plist(copy.stage.camera), 'xml', 'light'),
  ];

  return (
    <main className="home">
      <header className="hero">
        <OpeningMark />
        <h1>{copy.hero.title}</h1>
        <p>{copy.hero.text}</p>
        <div className="hero-actions">
          <Link href={`${docs}/quick-start`} className="home-button">
            {copy.hero.start}
          </Link>
          <Install copy={copy.hero} />
        </div>
      </header>

      <Stage lines={yaml.map((line, index) => ({ line, step: steps[index].step }))} copy={copy.stage} />

      <section className="field field-violet">
        <h2>{copy.folders.title}</h2>
        <p className="field-text">{copy.folders.text}</p>
        <Folders copy={copy.folders} />
      </section>

      <section className="field field-lilac" id="router">
        <h2>{copy.router.title}</h2>
        <p className="field-text">{copy.router.text}</p>
        <RouteExplorer copy={copy.router} calls={[
          highlight('fuse.router.push(Routes.index());', 'dart'),
          highlight("fuse.router.push(Routes.profile(id: '0042'));", 'dart'),
          highlight("fuse.router.push(Routes.profile(id: '0017'));", 'dart'),
          highlight("fuse.router.push('/oops');", 'dart'),
        ]} />
        <Link href={`${docs}/router`} className="home-link">{copy.router.link}</Link>
      </section>

      <section className="field">
        <h2>{copy.widgets.title}</h2>
        <p className="field-text">{copy.widgets.text}</p>
        <Widgets lines={widget} copy={copy.widgets} />
        <Link href={`${docs}/widgets`} className="home-link">
          {copy.widgets.link}
        </Link>
      </section>

      <section className="field field-activity">
        <h2>{copy.activity.title}</h2>
        <p className="field-text">{copy.activity.text}</p>
        <div className="activity-example">
          <LiveActivity copy={copy.activity} />
          <CodeFile name="tea.dart" lines={activity} />
        </div>
        <Link href={`${docs}/live-activities`} className="home-link">
          {copy.activity.link}
        </Link>
      </section>

      <section className="field field-ink">
        <h2>{copy.native.title}</h2>
        <p className="field-text">{copy.native.text}</p>
        <Triptych dart={dart} swift={swift} kotlin={kotlin} />
        <div className="native-use">
          <p>{copy.native.result}</p>
          <code>
            <CodeLine line={use[0]} />
          </code>
        </div>
        <Link href={`${docs}/native-modules`} className="home-link">
          {copy.native.link}
        </Link>
      </section>

      <section className="field" id="native-routes">
        <h2>{copy.nativeRoutes.title}</h2>
        <p className="field-text">{copy.nativeRoutes.text}</p>
        <NativeRoutes copy={copy.nativeRoutes} screens={{
          ios: highlight(cityScreens.swift, 'swift'),
          android: highlight(cityScreens.kotlin, 'kotlin'),
          web: highlight(cityScreens.dart, 'dart'),
        }} />
        <Link href={`${docs}/router/native`} className="home-link">{copy.nativeRoutes.link}</Link>
      </section>

      <section className="field field-lilac">
        <h2>{copy.plugins.title}</h2>
        <p className="field-text">{copy.plugins.text}</p>
        <div className="plugins">
          <CodeFile name="plugins/camera.dart" lines={pluginCode} tone="light" />
          <CodeFile name="ios/Runner/Info.plist" lines={plistCode} tone="light" className="plugins-result" />
        </div>
        <Link href={`${docs}/plugins`} className="home-link">
          {copy.plugins.link}
        </Link>
      </section>

      <section className="field finish">
        <h2>{copy.finish.title}</h2>
        <p className="field-text">{copy.finish.text}</p>
        <Install copy={copy.hero} />
        <div className="hero-actions">
          <Link href={`${docs}/quick-start`} className="home-button">
            {copy.finish.start}
          </Link>
          <Link href={`${docs}/existing-app`} className="home-link">
            {copy.finish.adopt}
          </Link>
        </div>
      </section>

      <footer className="home-footer">
        <span>{copy.finish.versions}</span>
        <a href={repository}>GitHub</a>
        <a href="https://pub.dev/packages/fuse_cli">pub.dev</a>
      </footer>
    </main>
  );
}
