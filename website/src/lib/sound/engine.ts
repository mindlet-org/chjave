// The sound engine, on the Web Audio of the browser. It is only loaded once the browser lets the page be heard.
// Small recordings, played when something moves. No music, nothing that goes on by itself.
import { FIRST, MIX, type Noise } from './mix';

// `page-1`, `page-2`, `page-3` are three takes of the same noise: one is picked each time.
const files = import.meta.glob<string>('~/assets/sound/*.mp3', { query: '?url', import: 'default', eager: true });
const takes = new Map<Noise, string[]>();
for (const [path, url] of Object.entries(files)) {
  const name = path.match(/([a-z]+)(-\d)?\.mp3$/)![1] as Noise;
  takes.set(name, [...(takes.get(name) ?? []), url]);
}

const loaded = new Map<Noise, { buffer: AudioBuffer; lead: number }[]>();
const loading = new Map<string, Promise<void>>();

/** Downloads and decodes, which needs no permission: only playing does. */
export function load(names: Noise[] = [...takes.keys()]) {
  const decoder = new OfflineAudioContext(2, 1, 44100);
  return Promise.all(names.flatMap((name) => takes.get(name)!.map((url) => {
    if (!loading.has(url)) {
      loading.set(url, fetch(url)
        .then((r) => r.arrayBuffer())
        .then((data) => decoder.decodeAudioData(data))
        .then((buffer) => { loaded.set(name, [...(loaded.get(name) ?? []), { buffer, lead: lead(buffer) }]); })
        .catch(() => { loading.delete(url); }));
    }
    return loading.get(url)!;
  })));
}
export const loadFirst = () => load(FIRST);

/** The silence before the noise, that encoders add and that would make it late. */
function lead(buffer: AudioBuffer) {
  const first = buffer.getChannelData(0).findIndex((v) => Math.abs(v) > 0.012);
  return Math.max(first / buffer.sampleRate - 0.004, 0);
}

export interface Play {
  /** Decibels added to the level of the mix. */
  level?: number;
  /** From -1, on the left, to 1, on the right. */
  pan?: number;
  /** Speed, and so pitch. */
  rate?: number;
  /** In how many seconds. */
  at?: number;
}

export class Engine {
  private readonly out: GainNode;
  private readonly room: ConvolverNode;
  private readonly analyser: AnalyserNode;
  private readonly bins: Uint8Array<ArrayBuffer>;
  private readonly last = new Map<Noise, number>();

  constructor(readonly ctx: AudioContext) {
    this.analyser = ctx.createAnalyser();
    this.analyser.fftSize = 1024;
    this.analyser.smoothingTimeConstant = 0.7;
    this.analyser.minDecibels = -95;
    this.bins = new Uint8Array(this.analyser.frequencyBinCount);
    this.analyser.connect(ctx.destination);
    this.out = ctx.createGain();
    this.out.connect(this.analyser);
    this.room = ctx.createConvolver();
    this.room.buffer = this.stone();
    this.room.connect(this.out);
  }

  /** A small room of stone: noise that dies, its highs first, the two ears apart. */
  private stone() {
    const { sampleRate } = this.ctx;
    const buffer = this.ctx.createBuffer(2, sampleRate * 1.2, sampleRate);
    for (let side = 0; side < 2; side++) {
      const data = buffer.getChannelData(side);
      let soft = 0;
      for (let i = 0; i < data.length; i++) {
        const t = i / data.length;
        soft += (Math.random() * 2 - 1 - soft) * (0.5 * (1 - t) ** 2 + 0.04);
        data[i] = soft * Math.exp(-6 * t);
      }
    }
    return buffer;
  }

  play(name: Noise, { level = 0, pan = 0, rate = 1, at = 0 }: Play = {}) {
    const choices = loaded.get(name);
    const [base, share, every] = MIX[name];
    const when = this.ctx.currentTime + at;
    if (!choices || (when - (this.last.get(name) ?? -1)) * 1000 < every) return;
    this.last.set(name, when);

    const { buffer, lead } = choices[Math.floor(Math.random() * choices.length)];
    const source = this.ctx.createBufferSource();
    source.buffer = buffer;
    // Never twice exactly the same, like a hand.
    source.playbackRate.value = rate * (choices.length > 1 ? 0.95 + Math.random() * 0.1 : 1);
    const volume = this.ctx.createGain();
    volume.gain.value = 10 ** ((base + level) / 20);
    const side = this.ctx.createStereoPanner();
    side.pan.value = Math.min(Math.max(pan, -1), 1) * 0.6;
    source.connect(volume).connect(side).connect(this.out);
    if (share) {
      const send = this.ctx.createGain();
      send.gain.value = share;
      side.connect(send).connect(this.room);
    }
    source.start(when, lead);
  }

  fade(level: number, time = 0.02) {
    this.out.gain.cancelScheduledValues(this.ctx.currentTime);
    this.out.gain.setTargetAtTime(level, this.ctx.currentTime, time);
  }

  /** What is heard right now, from low to high, in four bands from 0 to 1. */
  bands() {
    this.analyser.getByteFrequencyData(this.bins);
    const width = this.ctx.sampleRate / this.analyser.fftSize;
    return Array.from({ length: 4 }, (_, i) => {
      const from = Math.max(Math.floor((90 * 3.1 ** i) / width), 1);
      const to = Math.max(Math.ceil((90 * 3.1 ** (i + 1)) / width), from + 1);
      return this.bins.subarray(from, to).reduce((sum, v) => sum + v, 0) / (to - from) / 255;
    });
  }
}
