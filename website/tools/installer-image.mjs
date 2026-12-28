// The background of the installation window (../scripts/dmg): the corridor of the home page, drawn by the same code.
// Run `npm run dev` first, then `npm run installer-image`.
import { chromium } from 'playwright';

// Finder never stretches the picture, and what it does not cover is white: it goes on past any screen of a Mac.
const PAPER = { width: 2560, height: 1600 };
const site = 'http://localhost:4321';

const browser = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal'] });
for (const [scale, name] of [[1, 'background.png'], [2, 'background@2x.png']]) {
  const page = await browser.newPage({ viewport: PAPER, deviceScaleFactor: scale });
  // The dust falls at random: always the same dust, so that the picture only changes when the scene does.
  await page.addInitScript(() => {
    let seed = 7;
    Math.random = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  });
  await page.route(`${site}/installer`, (route) => route.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="fr"><body></body></html>' }));
  await page.goto(`${site}/installer`);
  await page.evaluate(async () => (await import('/tools/installer-scene.ts')).draw());
  await page.screenshot({ path: new URL(`../../scripts/dmg/${name}`, import.meta.url).pathname });
  await page.close();
}
await browser.close();
