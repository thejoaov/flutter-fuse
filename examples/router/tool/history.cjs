// Run with tool/test_router_web.sh. Fulfill requests from the release bundle.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright-core');

async function verify(page) {
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.route('http://router.test/**', route => {
    const url = new URL(route.request().url());
    const file = path.join('build/web', url.pathname);
    const asset = fs.existsSync(file) && fs.statSync(file).isFile();
    return route.fulfill({ path: asset ? file : 'build/web/index.html' });
  });
  await page.route('**/canvaskit/**', route => {
    const url = new URL(route.request().url());
    const variant = url.pathname.includes('chromium/') ? 'chromium' : '';
    const file = path.join('build/web/canvaskit', variant, path.basename(url.pathname));
    return route.fulfill({ path: file });
  });

  async function boot() {
    const semantics = page.locator('flt-semantics-placeholder').first();
    await semantics.evaluate(el => el.click());
  }

  async function check(action, pathname, text) {
    await page.waitForFunction(([pathname, text]) =>
      location.pathname === pathname && document.body.innerText.includes(text),
      [pathname, text], {timeout: 10000});
    assert.deepEqual(errors, []);
    const length = await page.evaluate(() => history.length);
    console.log(action, pathname, text, length);
    return length;
  }

  async function tap(name) {
    const button = page.getByText(name, { exact: true });
    const rect = await button.boundingBox();
    await page.mouse.click(rect.x + rect.width / 2, rect.y + rect.height / 2);
  }

  await page.goto('http://router.test/p/77');
  await boot();
  await check('direct', '/p/77', '(a)/p/[id] 77');
  await page.reload();
  await boot();
  await check('reload', '/p/77', '(a)/p/[id] 77');
  await tap('group a');
  await check('first', '/p/42', '(a)/p/[id] 42');
  await tap('group b');
  await check('second', '/p/42', '(b)/p/[id] 42');
  await page.goBack();
  await check('back', '/p/42', '(a)/p/[id] 42');
  await page.goForward();
  const size = await check('forward', '/p/42', '(b)/p/[id] 42');
  await tap('replace');
  assert.equal(await check('replace', '/p/88', '(b)/p/[id] 88'), size);
  await tap('private');
  await check('private', '/private', '(b)/private');
  await tap('other');
  await check('public', '/other', '(b)/other');
  await tap('logout');
  await page.goBack();
  await check('revalidate', '/p/88', '(b)/p/[id] 88');
}

(async () => {
  const browser = await chromium.launch({channel: 'chrome', headless: true});
  try {
    await verify(await browser.newPage({viewport: {width: 400, height: 800}}));
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
