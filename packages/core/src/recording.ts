// Port of apps/ios/Hanmo/Ink/InkRecording.swift: how a work was written, stroke by stroke, so
// that it can be written again in front of you.
//
// Only what is still on the sheet is kept: steps that were undone are dropped, and everything
// before the last time the sheet was cleared is left out. Each stroke carries the brush as it
// was when it touched the paper (kind, ink load, ink colour, the bristle seed), so playback
// needs nothing of the dipping and scraping that happened between strokes.
//
// On disk it is JSON with the float data base64-encoded, the same shape as the iOS app's
// property list, so the sample works can be carried over as they are.
import type { BrushState } from './brush';
import { findBrush, findPaper, type PaperKind, type Vec2 } from './models';
import type { BrushSample, StampList, StrokeEngine } from './stroke';

export const RECORDING_VERSION = 1;

/** Seconds since 2001, the clock the iOS app stamps ops with. */
export const recordingClock = () => Date.now() / 1000 - 978_307_200;

export interface RecordedStroke {
  /** The brush kind; the iOS app writes the whole kind, only its id is read. */
  brush: { id: string };
  scale: number;
  sensitivity: number;
  stabilizer: number;
  /** Ink on the brush when it touched down. */
  load: number;
  pigment: number[];
  /** Gold in the ink (泥金); left out when there is none. */
  metal?: number;
  paperID: string;
  evaporation: number;
  seed: number;
  isPencil: boolean;
  /** `STROKE_STRIDE` floats a sample: seconds since touch-down, x, y, force, altitude, azimuth x, azimuth y. */
  samples: Float32Array;
}

export interface RecordedErase {
  /** Rubber radius in sheet pixels; 0 when it took out whole guide cells. */
  radius: number;
  /** Round rubber: seconds, x, y. Cells: seconds, x0, y0, x1, y1. */
  points: Float32Array;
}

export interface RecordedSeal {
  x: number;
  y: number;
  width: number;
  height: number;
  rotation: number;
  duration: number;
  pigment: number[];
  /** PNG bytes (base64 on disk). */
  print: Uint8Array;
}

export interface RecordedOp {
  kind: 'stroke' | 'erase' | 'clear' | 'seal';
  /** When it began, seconds since 2001. */
  at: number;
  stroke?: RecordedStroke;
  erase?: RecordedErase;
  seal?: RecordedSeal;
}

export interface InkRecording {
  version: number;
  /** Simulation size of the sheet the strokes were written on, in pixels. */
  width: number;
  height: number;
  /** The first op was written on a blank sheet. When false, there was ink before recording
   *  began, so playing back would leave it out. */
  fromBlank: boolean;
  ops: RecordedOp[];
}

export const STROKE_STRIDE = 7;
const eraseStride = (e: RecordedErase) => (e.radius > 0 ? 3 : 5);

function lastTime(data: Float32Array, stride: number) {
  const n = Math.floor(data.length / stride);
  return n > 0 ? data[(n - 1) * stride] : 0;
}

/** Seconds from the first touch to the last. */
export function opDuration(op: RecordedOp) {
  if (op.kind === 'stroke') return op.stroke ? lastTime(op.stroke.samples, STROKE_STRIDE) : 0;
  if (op.kind === 'erase') return op.erase ? lastTime(op.erase.points, eraseStride(op.erase)) : 0;
  if (op.kind === 'seal') return op.seal ? Math.max(0, op.seal.duration || 0) : 0;
  return 0;
}

/** There is something to play, and nothing from before the recording is missing. */
export function isReplayable(r: InkRecording | null | undefined) {
  return !!r && r.fromBlank && r.ops.some((o) => o.kind === 'stroke' || o.kind === 'seal');
}

/**
 * The same recording on a sheet of the same paper simulated at another resolution: positions,
 * rubber sizes and cells scaled to fit. Null if the sheet is not the same shape.
 */
export function scaleRecording(r: InkRecording, width: number, height: number): InkRecording | null {
  if (r.width === width && r.height === height) return r;
  if (r.width <= 0 || r.height <= 0 || width <= 0 || height <= 0 || Math.abs(r.width / r.height - width / height) > 0.015 * (width / height)) return null;
  const kx = width / r.width, ky = height / r.height, kr = (kx + ky) * 0.5;
  const ops = r.ops.map((op): RecordedOp => {
    if (op.stroke) {
      const n = Math.floor(op.stroke.samples.length / STROKE_STRIDE) * STROKE_STRIDE;
      const samples = op.stroke.samples.slice(0, n);
      for (let o = 0; o < n; o += STROKE_STRIDE) {
        samples[o + 1] *= kx;
        samples[o + 2] *= ky;
      }
      return { ...op, stroke: { ...op.stroke, samples } };
    }
    if (op.erase) {
      const e = op.erase, stride = eraseStride(e);
      const n = Math.floor(e.points.length / stride) * stride;
      const points = e.points.slice(0, n);
      if (e.radius > 0) {
        for (let o = 0; o < n; o += stride) {
          points[o + 1] *= kx;
          points[o + 2] *= ky;
        }
      } else {
        for (let o = 0; o < n; o += stride) {
          points[o + 1] = Math.round(points[o + 1] * kx);
          points[o + 2] = Math.round(points[o + 2] * ky);
          points[o + 3] = Math.round(points[o + 3] * kx);
          points[o + 4] = Math.round(points[o + 4] * ky);
        }
      }
      return { ...op, erase: { radius: e.radius * kr, points } };
    }
    if (op.seal) {
      const s = op.seal;
      return { ...op, seal: { ...s, x: s.x * kx, y: s.y * ky, width: s.width * kx, height: s.height * ky } };
    }
    return op;
  });
  return { ...r, width, height, ops };
}

// MARK: File

const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const B64_DEC = (() => {
  const t = new Uint8Array(256);
  t.fill(255);
  for (let i = 0; i < 64; i++) t[B64_CHARS.charCodeAt(i)] = i;
  t[45] = 62; // '-'
  t[95] = 63; // '_'
  return t;
})();

const nativeToBase64 = (Uint8Array.prototype as unknown as { toBase64?: () => string }).toBase64;
const nativeFromBase64 = (Uint8Array as unknown as { fromBase64?: (s: string) => Uint8Array }).fromBase64;
const nodeBuffer = (globalThis as unknown as {
  Buffer?: {
    from(buf: ArrayBufferLike, byteOffset: number, length: number): { toString(enc: 'base64'): string };
    from(str: string, enc: 'base64'): Uint8Array;
  };
}).Buffer;

function bytesToBase64(bytes: Uint8Array): string {
  if (nativeToBase64) return nativeToBase64.call(bytes);
  if (nodeBuffer) return nodeBuffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).toString('base64');
  // Chunked at a multiple of 3 bytes (24,576 = 3 × 8,192) so each btoa() call produces unpadded
  // base64 without allocating one multi-megabyte intermediate binary string.
  const CHUNK = 24576;
  let out = '';
  for (let i = 0; i < bytes.length; i += CHUNK) {
    const sub = bytes.subarray(i, Math.min(bytes.length, i + CHUNK));
    out += btoa(String.fromCharCode.apply(null, sub as unknown as number[]));
  }
  return out;
}

function base64ToBytes(s: string): Uint8Array {
  if (nativeFromBase64) {
    try {
      return nativeFromBase64(s);
    } catch {
      /* fall through to tolerant decoder */
    }
  }
  if (nodeBuffer) {
    const b = nodeBuffer.from(s, 'base64');
    return new Uint8Array(b.buffer, b.byteOffset, b.byteLength);
  }
  let end = s.length;
  while (end > 0 && (s.charCodeAt(end - 1) === 61 || s.charCodeAt(end - 1) <= 32)) end--;
  const maxBytes = Math.floor((end * 3) / 4);
  const out = new Uint8Array(maxBytes);
  let o = 0, acc = 0, bits = 0;
  for (let i = 0; i < end; i++) {
    const c = s.charCodeAt(i);
    if (c >= 256) continue;
    const v = B64_DEC[c];
    if (v === 255) continue;
    acc = (acc << 6) | v;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[o++] = (acc >>> bits) & 255;
    }
  }
  return o === out.length ? out : out.subarray(0, o);
}

function toBase64(a: Float32Array | Uint8Array) {
  const bytes = a instanceof Uint8Array ? a : new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
  return bytesToBase64(bytes);
}

function fromBase64Floats(s: string, stride: number): Float32Array {
  const bytes = base64ToBytes(s);
  const floats = Math.floor(bytes.byteLength / (4 * stride)) * stride;
  if (floats <= 0) return new Float32Array(0);
  const byteLen = floats * 4;
  if ((bytes.byteOffset & 3) === 0) {
    return new Float32Array(bytes.buffer, bytes.byteOffset, floats);
  }
  const copy = new Uint8Array(byteLen);
  copy.set(bytes.subarray(0, byteLen));
  return new Float32Array(copy.buffer);
}

export function encodeRecording(r: InkRecording): string {
  const hasSeal = r.ops.some((o) => o.kind === 'seal');
  const out = hasSeal && r.version < 2 ? { ...r, version: 2 } : !hasSeal && r.version === 2 ? { ...r, version: 1 } : r;
  return JSON.stringify(out, (_key, value) => (value instanceof Float32Array || value instanceof Uint8Array ? toBase64(value) : value));
}

export function decodeRecording(json: string): InkRecording | null {
  try {
    const r = JSON.parse(json);
    if (
      typeof r !== 'object' ||
      !r ||
      typeof r.version !== 'number' ||
      r.version < 1 ||
      r.version > RECORDING_VERSION ||
      !Number.isFinite(r.width) ||
      r.width <= 0 ||
      !Number.isFinite(r.height) ||
      r.height <= 0 ||
      !Array.isArray(r.ops)
    ) {
      return null;
    }
    const fin = (v: unknown, def: number) => (typeof v === 'number' && Number.isFinite(v) ? v : def);
    for (const op of r.ops as RecordedOp[]) {
      // Web has no synchronous PNG seal rasteriser yet (`printSeal`); reject v2/seal recordings so
      // existing saved ink on seal-bearing works is left untouched rather than rebuilt without seals.
      if (!op || (op.kind !== 'stroke' && op.kind !== 'erase' && op.kind !== 'clear')) return null;
      op.at = fin(op.at, 0);
      if (op.kind === 'stroke') {
        if (!op.stroke || typeof (op.stroke.samples as unknown) !== 'string' || !Array.isArray(op.stroke.pigment)) return null;
        const s = op.stroke;
        s.scale = fin(s.scale, 1);
        s.sensitivity = fin(s.sensitivity, 0.35);
        s.stabilizer = fin(s.stabilizer, 0.25);
        s.load = fin(s.load, 0.5);
        s.evaporation = fin(s.evaporation, 0.25);
        s.seed = fin(s.seed, 0);
        if (s.metal !== undefined) s.metal = fin(s.metal, 0);
        s.pigment = [fin(s.pigment[0], 0), fin(s.pigment[1], 0), fin(s.pigment[2], 0)];
        const arr = fromBase64Floats(s.samples as unknown as string, STROKE_STRIDE);
        for (let i = 0; i < arr.length; i++) if (!Number.isFinite(arr[i])) arr[i] = 0;
        s.samples = arr;
      } else if (op.kind === 'erase') {
        if (!op.erase || typeof (op.erase.points as unknown) !== 'string') return null;
        op.erase.radius = Math.max(0, fin(op.erase.radius, 0));
        const arr = fromBase64Floats(op.erase.points as unknown as string, eraseStride(op.erase));
        for (let i = 0; i < arr.length; i++) if (!Number.isFinite(arr[i])) arr[i] = 0;
        op.erase.points = arr;
      }
    }
    return { version: r.version, width: r.width, height: r.height, fromBlank: !!r.fromBlank, ops: r.ops };
  } catch {
    return null;
  }
}

// MARK: Recording

/** A guide cell or rubbed area, in sheet pixels. */
export type SheetBox = { x0: number; y0: number; x1: number; y1: number };

/**
 * Writes down what happens on the sheet, in step with the canvas's undo history: every step
 * carries a tag, and undo and redo hand the tag back, so the two never disagree.
 */
export class InkRecorder {
  private width = 0;
  private height = 0;
  private fromBlank = true;
  private ops: { tag: number; op: RecordedOp }[] = [];
  private undone = new Set<number>();
  private nextTag = 1;
  /** The op being written, its tag, and the touch time it began at. */
  private current: { tag: number; op: RecordedOp; start: number } | null = null;
  private buf = new Float32Array(256);
  private bufLen = 0;

  private pushFloats3(a: number, b: number, c: number) {
    if (this.bufLen + 3 > this.buf.length) this.growBuf(3);
    const d = this.buf;
    let o = this.bufLen;
    d[o++] = a; d[o++] = b; d[o++] = c;
    this.bufLen = o;
  }

  private pushFloats5(a: number, b: number, c: number, e: number, f: number) {
    if (this.bufLen + 5 > this.buf.length) this.growBuf(5);
    const d = this.buf;
    let o = this.bufLen;
    d[o++] = a; d[o++] = b; d[o++] = c; d[o++] = e; d[o++] = f;
    this.bufLen = o;
  }

  private pushFloats7(a: number, b: number, c: number, e: number, f: number, g: number, h: number) {
    if (this.bufLen + 7 > this.buf.length) this.growBuf(7);
    const d = this.buf;
    let o = this.bufLen;
    d[o++] = a; d[o++] = b; d[o++] = c; d[o++] = e; d[o++] = f; d[o++] = g; d[o++] = h;
    this.bufLen = o;
  }

  private growBuf(need: number) {
    let cap = this.buf.length * 2;
    while (cap < this.bufLen + need) cap *= 2;
    const next = new Float32Array(cap);
    next.set(this.buf.subarray(0, this.bufLen));
    this.buf = next;
  }

  /** Starts over on a sheet of this size. `recording` continues one from storage; `blank` says
   *  whether the sheet is empty, which is what makes a fresh recording complete. */
  reset(width: number, height: number, recording: InkRecording | null, blank: boolean) {
    this.width = width;
    this.height = height;
    this.ops = [];
    this.undone.clear();
    this.current = null;
    this.bufLen = 0;
    // A recording made on a sheet simulated finer (on an iPad) carries on at this resolution.
    const scaled = recording && !blank ? scaleRecording(recording, width, height) : null;
    if (scaled) {
      this.fromBlank = scaled.fromBlank;
      for (const op of scaled.ops) this.ops.push({ tag: this.nextTag++, op });
    } else {
      this.fromBlank = blank;
    }
  }

  /** A new step closes off redo, so whatever was undone is gone for good. */
  private startStep() {
    this.current = null;
    this.bufLen = 0;
    if (this.undone.size) {
      this.ops = this.ops.filter((o) => !this.undone.has(o.tag));
      this.undone.clear();
    }
    return this.nextTag++;
  }

  /** Opens a stroke and returns the tag for its undo step. */
  beginStroke(brush: BrushState, paper: PaperKind, evaporation: number, seed: number, first: BrushSample) {
    const tag = this.startStep();
    const stroke: RecordedStroke = {
      brush: { id: brush.kind.id },
      scale: brush.scale,
      sensitivity: brush.sensitivity,
      stabilizer: brush.stabilizer,
      load: brush.load,
      pigment: [...brush.pigment],
      ...(brush.metal > 0 ? { metal: brush.metal } : {}),
      paperID: paper.id,
      evaporation,
      seed,
      isPencil: first.isPencil,
      samples: new Float32Array(0),
    };
    this.current = { tag, op: { kind: 'stroke', at: recordingClock(), stroke }, start: first.time };
    this.add(first);
    return tag;
  }

  add(s: BrushSample) {
    const c = this.current;
    if (!c || c.op.kind !== 'stroke') return;
    this.pushFloats7(s.time - c.start, s.position[0], s.position[1], s.force, s.altitude, s.azimuth[0], s.azimuth[1]);
  }

  /** Opens a pass of the rubber; `radius` 0 for whole cells. Returns the tag for its undo step. */
  beginErase(radius: number, time: number) {
    const tag = this.startStep();
    this.current = { tag, op: { kind: 'erase', at: recordingClock(), erase: { radius, points: new Float32Array(0) } }, start: time };
    return tag;
  }

  erasedAt(p: { x: number; y: number }, time: number) {
    const c = this.current;
    if (!c || !c.op.erase || c.op.erase.radius <= 0) return;
    this.pushFloats3(time - c.start, p.x, p.y);
  }

  erasedCell(cell: SheetBox, time: number) {
    const c = this.current;
    if (!c || !c.op.erase || c.op.erase.radius !== 0) return;
    this.pushFloats5(time - c.start, cell.x0, cell.y0, cell.x1, cell.y1);
  }

  /** The stroke or rubbing in progress is done and stays. */
  finish() {
    const c = this.current;
    if (!c) return;
    const data = this.buf.slice(0, this.bufLen);
    if (c.op.stroke) c.op.stroke.samples = data;
    if (c.op.erase) c.op.erase.points = data;
    this.ops.push({ tag: c.tag, op: c.op });
    this.current = null;
    this.bufLen = 0;
  }

  /** The stroke in progress was taken back before it was finished. */
  abandon() {
    this.current = null;
    this.bufLen = 0;
  }

  /** The sheet was cleared. Returns the tag for its undo step. */
  clear() {
    const tag = this.startStep();
    this.ops.push({ tag, op: { kind: 'clear', at: recordingClock() } });
    return tag;
  }

  undid(tag: number) {
    this.undone.add(tag);
  }

  redid(tag: number) {
    this.undone.delete(tag);
  }

  /** What is on the sheet now, from the last time it was blank. */
  get recording(): InkRecording {
    let from = 0;
    let blank = this.fromBlank;
    for (let i = this.ops.length - 1; i >= 0; i--) {
      const item = this.ops[i];
      if (!this.undone.has(item.tag) && item.op.kind === 'clear') {
        from = i + 1;
        blank = true;
        break;
      }
    }
    const kept: RecordedOp[] = [];
    for (let i = from; i < this.ops.length; i++) {
      const item = this.ops[i];
      if (!this.undone.has(item.tag)) kept.push(item.op);
    }
    const hasSeal = kept.some((o) => o.kind === 'seal');
    return { version: hasSeal ? 2 : 1, width: this.width, height: this.height, fromBlank: blank, ops: kept };
  }

  get isReplayable() {
    let hasMark = false;
    for (let i = this.ops.length - 1; i >= 0; i--) {
      const item = this.ops[i];
      if (this.undone.has(item.tag)) continue;
      if (item.op.kind === 'stroke' || item.op.kind === 'seal') {
        if (this.fromBlank) return true;
        hasMark = true;
      } else if (item.op.kind === 'clear') {
        return hasMark;
      }
    }
    return false;
  }
}

// MARK: Playback

/** What the player needs of the paper. */
export interface PlaybackSheet {
  evaporation: number;
  beginStroke(): void;
  applyStamps?(contact: StampList, seep: StampList, min: Vec2, max: Vec2, now: number): void;
  erase(a: { x: number; y: number }, b: { x: number; y: number }, radius: number): SheetBox | null;
  eraseBox(box: SheetBox): SheetBox | null;
  printSeal?(seal: RecordedSeal): SheetBox | null;
  clear(): void;
}

/**
 * Writes a recording onto a blank sheet again, on a clock of its own that can run faster than
 * the original or stand still. Long pauses between strokes are shortened. `scale` maps the
 * recording's pixels onto a sheet of another resolution (the same paper size simulated finer
 * or coarser, as a browser does a sheet written on an iPad).
 */
export class InkPlayer {
  /** Seconds into the playback. */
  clock = 0;
  /** Length of the whole playback. */
  readonly duration: number;
  private starts: number[] = [];
  private index = 0;
  /** Samples (or rubber points) of the current op already used. */
  private used = 0;
  private strokeOpen = false;
  private strokeClock = 0;

  constructor(
    readonly recording: InkRecording,
    private scale = 1,
    private scaleY = scale,
  ) {
    let t = 0.4;
    let previous: RecordedOp | null = null;
    for (const op of recording.ops) {
      if (previous) {
        // The real pause, but never so long that nothing seems to happen, nor so short that two
        // strokes run together.
        const pause = op.at - (previous.at + opDuration(previous));
        t += Math.min(0.8, Math.max(0.18, pause));
      }
      this.starts.push(t);
      t += opDuration(op);
      previous = op;
    }
    this.duration = t + 0.4;
  }

  get isFinished() {
    return this.index >= this.recording.ops.length;
  }

  /** Seconds until the next recorded operation starts while between ops (`0` if an op is active). */
  idleGap(): number {
    if (this.strokeOpen || this.used > 0) return 0;
    const next = this.index < this.starts.length ? this.starts[this.index] : this.duration;
    return Math.max(0, next - this.clock);
  }

  private sample(stroke: RecordedStroke, i: number, start: number): BrushSample {
    const f = stroke.samples, o = i * STROKE_STRIDE, kx = this.scale, ky = this.scaleY;
    return {
      time: start + f[o],
      position: [f[o + 1] * kx, f[o + 2] * ky],
      force: f[o + 3],
      altitude: f[o + 4],
      azimuth: [f[o + 5], f[o + 6]],
      isPencil: stroke.isPencil,
    };
  }

  /** Moves the clock on by `dt` and feeds the engine and the sheet what happened meanwhile.
   *  Returns areas the rubber changed, and whether the whole sheet changed. */
  advance(dt: number, engine: StrokeEngine, sheet: PlaybackSheet, stampNow?: number): { rubbed: SheetBox[]; cleared: boolean } {
    this.clock = Math.min(this.duration, this.clock + Math.max(0, dt));
    const rubbed: SheetBox[] = [];
    let cleared = false;
    const ops = this.recording.ops, kx = this.scale, ky = this.scaleY, kr = (kx + ky) * 0.5;
    const tickTo = (until: number) => {
      const span = Math.min(10, until - this.strokeClock);
      if (span <= 1e-6) {
        if (until > this.strokeClock) this.strokeClock = until;
        return;
      }
      const steps = Math.max(1, Math.ceil(span / (1 / 60)));
      const sub = span / steps;
      for (let s = 1; s <= steps; s++) engine.tick(sub, this.strokeClock + sub * s);
      this.strokeClock = until;
    };
    const flush = () => {
      if (!engine.hasPendingStamps || !sheet.applyStamps) return;
      const b = engine.takeStamps();
      if (b.contact.count > 0 || b.seep.count > 0) {
        sheet.applyStamps(b.contact, b.seep, b.min, b.max, stampNow ?? this.clock);
        rubbed.push({
          x0: Math.floor(b.min[0]) - 24,
          y0: Math.floor(b.min[1]) - 24,
          x1: Math.ceil(b.max[0]) + 24,
          y1: Math.ceil(b.max[1]) + 24,
        });
      }
    };
    while (this.index < ops.length && this.clock >= this.starts[this.index]) {
      const op = ops[this.index];
      const start = this.starts[this.index];
      const local = this.clock - start;
      let done = false;
      if (op.kind === 'stroke') {
        const stroke = op.stroke;
        const count = stroke ? Math.floor(stroke.samples.length / STROKE_STRIDE) : 0;
        if (!stroke || count === 0) {
          done = true;
        } else {
          if (!this.strokeOpen) {
            flush();
            this.apply(stroke, engine, sheet);
            sheet.beginStroke();
            const first = this.sample(stroke, 0, start);
            engine.begin(first, stroke.seed);
            this.strokeClock = first.time;
            this.used = 1;
            this.strokeOpen = true;
          }
          while (this.used < count && stroke.samples[this.used * STROKE_STRIDE] <= local) {
            const next = this.sample(stroke, this.used, start);
            // If the hand rested still before this sample, let it seep at its resting spot first.
            // Only up to a frame short of it, so the sample itself still moves over a real time step.
            if (next.time - this.strokeClock > 0.025) tickTo(next.time - 1 / 120);
            engine.move(next);
            tickTo(next.time);
            this.used++;
          }
          if (this.used >= count) {
            engine.end();
            flush();
            this.strokeOpen = false;
            done = true;
          } else {
            // Resting brushes keep seeping on the playback's clock, sub-stepped so 4x/8x speeds keep full seep.
            tickTo(this.clock);
          }
        }
      } else if (op.kind === 'erase') {
        flush();
        const erase = op.erase;
        if (!erase) {
          done = true;
        } else {
          const stride = eraseStride(erase);
          const count = Math.floor(erase.points.length / stride);
          const v = erase.points;
          // Fold the last stroke's detail into the sheet first, or it would come back over what
          // is rubbed out when the next stroke begins.
          if (this.used === 0) sheet.beginStroke();
          while (this.used < count) {
            const o = this.used * stride;
            if (v[o] > local) break;
            if (erase.radius > 0) {
              const p = { x: v[o + 1] * kx, y: v[o + 2] * ky };
              const from = this.used > 0 ? { x: v[o - stride + 1] * kx, y: v[o - stride + 2] * ky } : p;
              const box = sheet.erase(from, p, erase.radius * kr);
              if (box) rubbed.push(box);
            } else {
              const box = sheet.eraseBox({
                x0: Math.round(v[o + 1] * kx),
                y0: Math.round(v[o + 2] * ky),
                x1: Math.round(v[o + 3] * kx),
                y1: Math.round(v[o + 4] * ky),
              });
              if (box) rubbed.push(box);
            }
            this.used++;
          }
          done = this.used >= count;
        }
      } else if (op.kind === 'seal') {
        flush();
        const seal = op.seal;
        if (!seal) {
          done = true;
        } else {
          if (this.used === 0) {
            sheet.beginStroke();
            const scaled: RecordedSeal = { ...seal, x: seal.x * kx, y: seal.y * ky, width: seal.width * kx, height: seal.height * ky };
            const box = sheet.printSeal?.(scaled);
            if (box) rubbed.push(box);
            this.used = 1;
          }
          done = local >= seal.duration;
        }
      } else {
        flush();
        sheet.clear();
        cleared = true;
        done = true;
      }
      if (!done) break;
      this.index++;
      this.used = 0;
      if (this.index < ops.length && this.clock >= this.starts[this.index] && engine.hasPendingStamps && !sheet.applyStamps) {
        // Without a direct sheet flush callback, yield so the caller renders this op's stamps before the next op.
        break;
      }
    }
    return { rubbed, cleared };
  }

  /** Puts the brush in the state it was in when this stroke touched down. */
  private apply(stroke: RecordedStroke, engine: StrokeEngine, sheet: PlaybackSheet) {
    const b = engine.brush;
    b.kind = findBrush(stroke.brush?.id);
    b.scale = stroke.scale;
    b.sensitivity = stroke.sensitivity;
    b.stabilizer = stroke.stabilizer;
    b.load = stroke.load;
    if (Array.isArray(stroke.pigment) && stroke.pigment.length === 3) {
      b.pigment = [stroke.pigment[0], stroke.pigment[1], stroke.pigment[2]];
    }
    b.metal = stroke.metal ?? 0;
    engine.paper = findPaper(stroke.paperID);
    sheet.evaporation = stroke.evaporation;
  }
}
