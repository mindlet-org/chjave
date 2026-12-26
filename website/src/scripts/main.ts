import { startEar } from './ear';
import { replayIntro, startHero } from './hero';
import { announceCopy } from './island';
import { startSearch } from './search';
import { followBar, startButtons, startDrawer, startKeys, startPlaces, startRises, startSeams, startSharing, startWall, startWord } from './sections';

// In the order of the page: each pinned block shifts the ones after it.
startEar();
startHero().then(followBar);
startSearch(document.querySelector<HTMLElement>('[data-quick]')!);
startSeams();
startDrawer();
startWall();
startSharing();
startPlaces();
startKeys();
startWord();
startRises();
startButtons();

document.querySelector('[data-replay]')!.addEventListener('click', replayIntro);
document.querySelectorAll<HTMLElement>('[data-copy-text]').forEach((button) =>
  button.addEventListener('click', () => navigator.clipboard.writeText(button.dataset.copyText!).then(() => announceCopy())));
