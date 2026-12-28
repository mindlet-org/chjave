# chjave.app

The website of Chjave: the home page, the brand page and the privacy page, in English (`/`) and in French (`/fr`).

```bash
npm install
npm run dev
```

It opens on http://localhost:4321.

## Where to change what

| To change | File |
| --- | --- |
| A text | `src/i18n/en.ts` and `src/i18n/fr.ts` |
| The version offered for download | `src/lib/links.ts` |
| A screenshot | `../docs/images/`, shared with the README of the project |
| A colour, the logotype, the icons | `../design/brand/build_identity.py`, which rewrites what the site uses |
| The key, the corridor, the files and the logotype in 3D | `src/lib/three/` |
| The sound: how loud each noise is | `src/lib/sound/mix.ts`; the recordings are in `src/assets/sound/` |
| The image shown when the link is shared | `npm run share-image`, with the site running |
| The pictures of the App Store | `npm run store-images`, with the site running, after `scripts/phone-tests.sh` and `scripts/phone-tests.sh --autofill` |

## Publishing

`wrangler.jsonc` describes the Worker `chjave-app`, which serves `dist/` on chjave.app.

```bash
npm run build
npx wrangler deploy
```

## Rules

- No real account or password: all the example data is made up.
- No outside service: no remote font, no analytics, no cookie.
- The effects are written for Chjave. Nothing is copied from a library whose licence forbids it.
- With reduced motion, the site reads without movement.
- The sound is only small noises, when something moves: no music, no ambience. The button of the notch mutes it, and the site remembers.
- The noises were made with earshot, free to use in any product.
