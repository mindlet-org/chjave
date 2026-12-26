// What the page says to the sound. While it is off, every word here does nothing.
import type { Engine, Play } from './engine';
import type { Noise } from './mix';

let ctx: AudioContext | undefined;
let engine: Engine | undefined;
let on = false;
const watchers = new Set<(on: boolean) => void>();

export const sound = {
  get on() {
    return on;
  },

  /**
   * Turns the sound on, if the browser lets it. Most of them refuse before the first click or key press:
   * then nothing happens, nothing is downloaded, and it can be called again.
   */
  async start() {
    if (on) return;
    ctx ??= new AudioContext();
    await Promise.race([ctx.resume(), new Promise((r) => setTimeout(r, 300))]);
    if (on || ctx.state !== 'running') return;
    on = true;
    watchers.forEach((w) => w(true));
    try {
      const m = await import('./engine');
      const first = m.loadFirst();
      m.load();
      await Promise.race([first, new Promise((r) => setTimeout(r, 1500))]);
      if (!on) return;
      engine ??= new m.Engine(ctx);
      engine.fade(1);
    } catch {
      sound.stop();
    }
  },

  stop() {
    if (!on) return;
    on = false;
    watchers.forEach((w) => w(false));
    engine?.fade(0);
    setTimeout(() => { if (!on) ctx?.suspend(); }, 300);
  },

  play(name: Noise, options?: Play) {
    if (on) engine?.play(name, options);
  },

  bands: () => (on && engine ? engine.bands() : null),

  watch(run: (on: boolean) => void) {
    watchers.add(run);
  },
};

// A hidden tab goes silent, and comes back where it was.
if (typeof document !== 'undefined') {
  document.addEventListener('visibilitychange', () => {
    if (!on || !ctx) return;
    if (document.hidden) ctx.suspend();
    else ctx.resume();
  });
}

/** The side of the screen where something happens, from -1 to 1. */
export const sideOf = (x: number) => (x / innerWidth) * 2 - 1;
