// The button next to the notch, which mutes the small noises of the page. They are on unless someone turned them off.
import { sound } from '~/lib/sound/sound';
import { gsap } from './motion';

const button = document.querySelector<HTMLButtonElement>('[data-ear]')!;
const bars = [...button.querySelectorAll<HTMLElement>('i')];

const remember = (on: boolean) => { try { localStorage.setItem('sound', on ? 'on' : 'off'); } catch { /* private browsing */ } };
const muted = () => { try { return localStorage.getItem('sound') === 'off'; } catch { return false; } };

export function startEar() {
  button.addEventListener('click', () => {
    remember(!sound.on);
    // The answer to the click is the noise itself.
    if (sound.on) sound.stop();
    else sound.start().then(() => sound.play('latch'));
  });
  sound.watch((on) => {
    button.ariaPressed = String(on);
    if (!on) bars.forEach((bar) => bar.style.removeProperty('--v'));
  });

  // Right away where the browser allows it, otherwise at the first click or key press, wherever it is.
  if (!muted()) sound.start();
  for (const gesture of ['pointerdown', 'pointerup', 'touchend', 'keydown'] as const) {
    addEventListener(gesture, (e) => {
      if (!sound.on && !muted() && !button.contains(e.target as Node)) sound.start();
    }, { passive: true });
  }

  gsap.ticker.add(() => {
    const levels = sound.bands();
    if (levels) bars.forEach((bar, i) => bar.style.setProperty('--v', String(Math.min(levels[i] * 1.8, 1))));
  });
}
