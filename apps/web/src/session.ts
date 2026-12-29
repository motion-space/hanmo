// Port of DeskSession (apps/ios/Hanmo/Models/DeskSession.swift): the brush, ink and pen settings,
// kept in localStorage between visits.
import { host } from './host';
import { BrushState, defaultInk, findBrush, inkMetal, inkPigment, type BrushKind, type InkSettings } from '@hanmo/core';

const read = <T,>(key: string, fallback: T): T => {
  try {
    const v = host.kv.get(`hanmo.${key}`);
    return v === null ? fallback : (JSON.parse(v) as T);
  } catch {
    return fallback;
  }
};
const write = (key: string, value: unknown) => host.kv.set(`hanmo.${key}`, JSON.stringify(value));

/** How the rubber takes ink off: under a round tip, or a whole guide cell at a touch. */
export type EraserMode = 'free' | 'cell';

export interface SessionState {
  brush: BrushKind;
  brushScale: number;
  ink: InkSettings;
  pressure: number;
  stabilizer: number;
  waterEpoch: number;
  /** The rubber is in the hand instead of the brush. Not kept between visits. */
  erasing: boolean;
  eraserMode: EraserMode;
  /** Width of the round rubber on the paper, in centimetres. */
  eraserSize: number;
  /** Ink on the brush, refreshed a few times a second for the gauge. */
  load: number;
}

export class DeskSession {
  readonly brushState = new BrushState();
  private state: SessionState;
  private listeners = new Set<() => void>();
  private loadTimer = 0;
  private lastLoadSync = 0;
  private pendingWrites = new Map<string, unknown>();
  private writeTimer = 0;

  constructor() {
    this.state = {
      brush: findBrush(read<string | null>('brush', null)),
      brushScale: read('brushScale', 1),
      ink: read('ink', defaultInk()),
      pressure: read('pressure', 0.35),
      stabilizer: read('stabilizer', 0.25),
      waterEpoch: 0,
      erasing: false,
      eraserMode: read<EraserMode>('eraserMode', 'free'),
      eraserSize: read('eraserSize', 1.6),
      load: 0,
    };
    const b = this.brushState;
    b.kind = this.state.brush;
    b.scale = this.state.brushScale;
    b.sensitivity = this.state.pressure;
    b.stabilizer = this.state.stabilizer;
    b.poolPigment = inkPigment(this.state.ink);
    b.pigment = [...b.poolPigment];
    b.metal = b.poolMetal = inkMetal(this.state.ink);
    // Event-driven load meter updates: zero timer wakeups while idle.
    b.onChange = () => this.syncLoad();
  }

  private syncLoad() {
    const b = this.brushState;
    const diff = Math.abs(b.load - this.state.load);
    if (diff <= 0.004 && !(b.load === 0 && this.state.load !== 0)) return;
    const t = performance.now();
    if (t - this.lastLoadSync >= 90 || b.load === 0 || b.load >= 0.999) {
      if (this.loadTimer) {
        clearTimeout(this.loadTimer);
        this.loadTimer = 0;
      }
      this.lastLoadSync = t;
      this.set({ load: b.load });
    } else if (!this.loadTimer) {
      this.loadTimer = window.setTimeout(() => {
        this.loadTimer = 0;
        this.lastLoadSync = performance.now();
        if (Math.abs(b.load - this.state.load) > 0.001) this.set({ load: b.load });
      }, 90);
    }
  }

  private scheduleWrite(key: string, value: unknown) {
    this.pendingWrites.set(key, value);
    if (!this.writeTimer) {
      this.writeTimer = window.setTimeout(() => this.flushWrites(), 180);
    }
  }

  private flushWrites() {
    if (this.writeTimer) {
      clearTimeout(this.writeTimer);
      this.writeTimer = 0;
    }
    for (const [k, v] of this.pendingWrites) write(k, v);
    this.pendingWrites.clear();
  }

  dispose() {
    this.brushState.onChange = null;
    if (this.loadTimer) clearTimeout(this.loadTimer);
    this.flushWrites();
  }

  subscribe = (l: () => void) => {
    this.listeners.add(l);
    return () => this.listeners.delete(l);
  };
  get = () => this.state;

  private set(patch: Partial<SessionState>) {
    this.state = { ...this.state, ...patch };
    for (const l of this.listeners) l();
  }

  setBrush(brush: BrushKind) {
    // A brush taken fresh from the rest is dry.
    if (brush.id !== this.state.brush.id) this.brushState.load = 0;
    this.brushState.kind = brush;
    this.scheduleWrite('brush', brush.id);
    this.set({ brush, load: this.brushState.load });
  }

  setBrushScale(v: number) {
    this.brushState.scale = v;
    this.scheduleWrite('brushScale', v);
    this.set({ brushScale: v });
  }

  setInk(ink: InkSettings) {
    this.brushState.poolPigment = inkPigment(ink);
    this.brushState.poolMetal = inkMetal(ink);
    this.scheduleWrite('ink', ink);
    this.set({ ink });
  }

  setPressure(v: number) {
    this.brushState.sensitivity = v;
    this.scheduleWrite('pressure', v);
    this.set({ pressure: v });
  }

  setStabilizer(v: number) {
    this.brushState.stabilizer = v;
    this.scheduleWrite('stabilizer', v);
    this.set({ stabilizer: v });
  }

  setErasing(v: boolean) {
    this.set({ erasing: v });
  }

  setEraserMode(v: EraserMode) {
    this.scheduleWrite('eraserMode', v);
    this.set({ eraserMode: v });
  }

  setEraserSize(v: number) {
    this.scheduleWrite('eraserSize', v);
    this.set({ eraserSize: v });
  }

  /** 换一盂清水 */
  changeWater() {
    this.brushState.waterMurk = [0, 0, 0];
    this.set({ waterEpoch: this.state.waterEpoch + 1 });
  }
}
