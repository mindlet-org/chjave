// The pictures of the App Store: the header, the search result, and the captures of the iPhone under a short line.
// First `scripts/phone-tests.sh`, then `scripts/phone-tests.sh --autofill`, which take the captures;
// then `npm run dev` and `npm run store-images`. Result: dist/app-store/visuals/, sizes of App Store Connect.
import { mkdir, readFile } from 'node:fs/promises';
import { chromium } from 'playwright';

const site = 'http://localhost:4321';
const store = new URL('../../dist/app-store/', import.meta.url);
const only = process.argv.slice(2);

// Apple crops the edges on some screens: what matters stays in the middle (its templates, November 2026).
const HEADER = { width: 1920, height: 823, scale: 2 }; // 3840 × 1646, middle 1646 × 661
const SEARCH = { width: 3840, height: 2560, scale: 1 }; // middle 2168 × 1030
// iPhone 6.3 inches, 1206 × 2622: Apple uses them for the other sizes.
const SCREEN = { width: 1320, height: 2870, scale: 1206 / 1320 };

const KEY = { corridor: true, align: 1, travel: 0, yaw: -0.66, pitch: 0.17, roll: 0, span: 27, x: -0.5, y: 0.75, shade: 0.92 };
const CORRIDOR = { ...KEY, empty: true };
// Upright, the title stands on the ceiling, between two doors.
const UPRIGHT = { ...CORRIDOR, travel: 4.5, shade: 0.7 };

// One picture, one idea. The capture is the real app, on the made-up vault of the bench.
const captures = [
  { name: '1-list', from: '1-list', world: 'corridor', fr: ['Tes mots', 'de passe, à toi'], en: ['Passwords', 'you own'] },
  { name: '2-autofill', from: '6-autofill', autofill: true, world: 'lavande', fr: ['Connecte-toi', 'sans rien taper'], en: ['Sign in', 'without typing'] },
  { name: '3-entry', from: '2-entry', world: 'nuit', fr: ['Le code 2FA,', 'juste à côté'], en: ['The 2FA code,', 'right there'] },
  { name: '4-spaces', from: '3-spaces', world: 'myrte', fr: ['Partage un dossier,', 'garde le reste'], en: ['Share one folder,', 'keep the rest'] },
  { name: '5-generator', from: '4-generator', world: 'carte', fr: ['Des mots', 'de passe forts'], en: ['Strong', 'passwords'] },
  { name: '6-search', from: '5-search', world: 'nuit', fr: ['Quelques lettres', 'suffisent'], en: ['A few letters', 'are enough'] },
];

const css = `
  body { margin: 0; overflow: hidden; }
  body > img { position: absolute; inset: 0; width: 100%; height: 100%; }
  .sheet { position: absolute; inset: 0; overflow: hidden; }
  .corridor { background: none; color: var(--lait); --accent: var(--lavande); }
  .title { position: absolute; font: 560 var(--size) / 0.98 var(--sans); letter-spacing: -0.052em; white-space: nowrap; }
  .phone { position: absolute; padding: calc(var(--w) * 0.022); background: #050608; border-radius: calc(var(--w) * 0.172);
    box-shadow: inset 0 0 0 calc(var(--w) * 0.004) #3a3d46, 0 calc(var(--w) * 0.05) calc(var(--w) * 0.12) rgb(11 12 15 / 0.38); }
  .phone img { width: var(--w); height: auto; max-width: none; border-radius: calc(var(--w) * 0.15); }
  .phone::after { content: ''; position: absolute; left: 50%; top: calc(var(--w) * 0.054); width: calc(var(--w) * 0.29); height: calc(var(--w) * 0.086);
    translate: -50% 0; border-radius: 99px; background: #050608; }
`;

const asked = (path) => !only.length || only.some((name) => path.includes(name));
const lines = (text) => text.map((line, i) => `<div>${line}${i === text.length - 1 ? '<span class="dot"></span>' : ''}</div>`).join('');
const picture = async (path) => `data:image/png;base64,${(await readFile(new URL(path, store))).toString('base64')}`;
const phone = (image, width, left, top) => `<div class="phone" style="--w:${width}px;left:${left}px;top:${top}px"><img src="${image}"></div>`;

const browser = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal'] });

// Behind the sheet of AutoFill, the page is a plain grey: the logo of the site, cut in half there, goes under it.
async function withoutLogo(image) {
  const page = await browser.newPage();
  const clean = await page.evaluate(async (source) => {
    const picture = new Image();
    picture.src = source;
    await picture.decode();
    const canvas = Object.assign(document.createElement('canvas'), { width: picture.width, height: picture.height });
    const context = canvas.getContext('2d');
    context.drawImage(picture, 0, 0);
    context.fillStyle = '#ccc';
    context.fillRect(480, 90, 260, 96);
    return canvas.toDataURL();
  }, image);
  await page.close();
  return clean;
}

async function take(path, { width, height, scale }, scene, html = '') {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: scale });
  // The dust falls at random: always the same dust, so that the picture only changes when the scene does.
  await page.addInitScript(() => {
    let seed = 7;
    Math.random = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  });
  await page.route(`${site}/store`, (route) => route.fulfill({ contentType: 'text/html', body: '<!doctype html><html><body></body></html>' }));
  await page.goto(`${site}/store`);
  await page.evaluate(async ({ scene, html, css }) => {
    const { draw } = await import('/tools/store-scene.ts');
    if (scene) await draw(scene);
    const style = document.createElement('style');
    style.textContent = css;
    document.head.append(style);
    document.body.insertAdjacentHTML('beforeend', html);
    await Promise.all([document.fonts.load('560 100px Inter'), ...[...document.images].map((image) => image.decode())]);
  }, { scene, html, css });
  const file = new URL(`visuals/${path}.png`, store);
  await mkdir(new URL('.', file), { recursive: true });
  await page.screenshot({ path: file.pathname });
  await page.close();
  console.log(path);
}

if (asked('header')) await take('header', HEADER, KEY);
for (const language of ['fr', 'en']) {
  const slogan = language === 'fr' ? ['Tes mots', 'de passe,', 'à toi'] : ['Passwords', 'you own'];
  if (asked(`${language}/search`)) await take(`${language}/search`, SEARCH, { ...CORRIDOR, shade: 0.8 }, `
    <div class="sheet corridor">
      <div class="title" style="--size:${language === 'fr' ? 288 : 236}px;left:836px;top:50%;translate:0 -50%">${lines(slogan)}</div>
      ${phone(await picture(`${language}/1-list.png`), 880, 2085, 300)}
    </div>`);
  for (const { name, from, autofill, world, ...text } of captures) {
    if (!asked(`${language}/${name}`)) continue;
    const capture = await picture(`${language}${autofill ? '-autofill' : ''}/${from}.png`);
    const image = autofill ? await withoutLogo(capture) : capture;
    await take(`${language}/${name}`, SCREEN, world === 'corridor' ? UPRIGHT : null, `
      <div class="sheet ${world}">
        <div class="title" style="--size:148px;left:104px;top:128px">${lines(text[language])}</div>
        ${phone(image, 1024, 125, 520)}
      </div>`);
  }
}
await browser.close();
