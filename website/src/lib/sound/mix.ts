// How loud each noise is. The recordings all have the same peak, so these numbers alone decide.
export type Noise = 'turn' | 'bolt' | 'dive' | 'page' | 'drawer' | 'key' | 'return' | 'latch' | 'tap' | 'tick';

/** The level in decibels, the share of the room from 0 to 1, and the shortest time between two of them in ms. */
export const MIX: Record<Noise, [level: number, room: number, every: number]> = {
  // The key turns: the one moment that stands out.
  turn: [-13, 0.12, 0],
  bolt: [-12, 0.3, 0],
  dive: [-22, 0.2, 0],
  // All the rest is small and close, like things on a desk.
  page: [-25, 0.05, 130],
  drawer: [-20, 0.08, 400],
  key: [-23, 0, 35],
  return: [-20, 0.04, 80],
  latch: [-24, 0.06, 80],
  tap: [-25, 0.06, 60],
  tick: [-30, 0, 60],
};

/** What the first seconds need: the turn of the key, and the latch of the button. The rest comes right after. */
export const FIRST: Noise[] = ['turn', 'bolt', 'dive', 'latch'];
