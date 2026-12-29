// Port of apps/ios/Hanmo/Ink/InkRebuild.swift: writes a recording onto a blank sheet of its own,
// off screen, and hands back the settled ink. This is how the sample works get their ink: only
// their recordings come with the site, and the ink is written the first time it is opened.
import { BrushState, findPaper, InkPlayer, simulationSize, StrokeEngine, type Artwork, type InkRecording } from '@hanmo/core';
import { createContext, fence, PaperRenderer, paperShaders, prebuild, type GL } from '@hanmo/render';
import { whenIdle } from './activity';
import { decorPicture } from './desk/decor';
import { WEB_SIM_PIXELS } from './desk/paper';

export interface RebuiltInk {
  ink: Uint16Array;
  fine: ArrayBuffer;
  width: number;
  height: number;
}

/** What works are written in, one after another: a context of its own, so nothing here disturbs the
 *  page's drawing state, and kept from one work to the next, so the sheet's shaders are built once. */
export class InkContext {
  private gl: GL | null = null;

  async open(): Promise<GL> {
    if (this.gl && !this.gl.isContextLost()) return this.gl;
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 1;
    const gl = (this.gl = createContext(canvas));
    for (const [vs, fs] of paperShaders()) await prebuild(gl, vs, fs);
    return gl;
  }

  release() {
    this.gl?.getExtension('WEBGL_lose_context')?.loseContext();
    this.gl = null;
  }
}

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/** For work the visitor is waiting on (a sample being put back on the desk): only lets the page
 *  draw a frame between slices, and takes a slice of about a frame. */
const yieldBriefly = () => sleep(0).then(() => 14);

/** Lets the page breathe between slices of work, and waits out whatever the visitor is doing (and
 *  the desk entirely): a slice holds the thread and the GPU, which a scroll or a stroke would feel.
 *  Says how long the next slice may take: the browser's idle time, within reason. */
const yieldToPage = () =>
  sleep(0)
    .then(() => whenIdle())
    .then((ms) => Math.max(4, Math.min(12, ms)));

/** Just after the page has handed over a frame: what is done now has until the next to finish.
 *  (Hidden, the page has no frames, and the work goes on without them.) */
const afterFrame = () =>
  new Promise<void>((resolve) => {
    const late = setTimeout(resolve, 250);
    requestAnimationFrame(() => {
      clearTimeout(late);
      setTimeout(resolve, 0);
    });
  });

/**
 * Does work in slices sized by how long the GPU takes over them, not by how long it takes to hand
 * them over: what a few ms of script can queue (hundreds of steps of the simulation) keeps the
 * GPU, and so the page, busy for a good part of a second.
 */
class Slicer {
  /** How many steps go into a slice, and whether the last one got through as many. */
  private steps = 2;
  private full = false;
  /** Passed once the GPU has done the last slice. */
  private inFlight: WebGLSync | null = null;

  constructor(private gl: GL, private urgent: () => boolean) {}

  /** Waits for its turn, then calls `step` for a slice's worth, or until there is no `more`. */
  async run(more: () => boolean, step: () => void) {
    const gl = this.gl;
    // Without fences there is no asking whether the GPU is done, only waiting until it is, or it
    // queues up work faster than it does it.
    if (typeof gl.fenceSync !== 'function') {
      const ms = await (this.urgent() ? yieldBriefly() : yieldToPage());
      const until = performance.now() + ms;
      while (more() && performance.now() < until) step();
      gl.finish();
      return;
    }
    const ms = await this.turn();
    if (gl.isContextLost()) return;
    const began = performance.now();
    const n = Math.round(this.steps);
    let done = 0;
    while (done < n && more() && (done === 0 || performance.now() - began < (ms ?? Infinity))) {
      step();
      done++;
    }
    this.full = done === n;
    this.inFlight = fence(gl);
    if (ms !== null) return;
    // Waited for: a slice may hold the GPU for a few frames, and the next follows at once.
    await this.drained();
    const took = Math.max(1, performance.now() - began);
    if (this.full) this.resize(this.steps * Math.min(2, Math.max(0.5, 40 / took)));
  }

  /** Resolves when the next slice may go: with how many ms of the thread it may take, or null if
   *  the visitor is waiting for the work. */
  private async turn(): Promise<number | null> {
    for (;;) {
      if (this.urgent()) {
        await this.drained();
        return null;
      }
      // Left alone, a slice goes to the GPU each display frame, and one at a time. Not done by the
      // next frame, it was too much (the page's frame waited behind it): slices shrink. Done, they
      // grow a little.
      await afterFrame();
      const ms = await whenIdle();
      if (this.gl.isContextLost()) return ms;
      if (this.inFlight) {
        if (this.busy()) {
          this.resize(this.steps * 0.7);
          continue;
        }
        this.landed();
        if (this.full) this.resize(this.steps * 1.1 + 0.5);
      }
      return Math.max(4, Math.min(12, ms));
    }
  }

  private resize(steps: number) {
    this.steps = Math.min(200, Math.max(1, steps));
  }

  private busy() {
    const gl = this.gl;
    return !gl.isContextLost() && !!this.inFlight && gl.clientWaitSync(this.inFlight, 0, 0) === gl.TIMEOUT_EXPIRED;
  }

  private landed() {
    if (this.inFlight && !this.gl.isContextLost()) this.gl.deleteSync(this.inFlight);
    this.inFlight = null;
  }

  /** Resolves once the GPU has done the last slice, without holding the page up meanwhile. */
  private async drained() {
    while (this.busy()) await sleep(1);
    this.landed();
  }

  dispose() {
    this.landed();
  }
}

/**
 * Plays `recording` on a sheet the size of `work` as fast as the page allows, a slice at a time
 * so the page stays responsive. `progress` is told how far along it is, 0…1, now and then.
 * `cancelled` stops it early (the work was deleted).
 * `urgent`: the visitor is waiting for it, so it does not wait for the page to be left alone.
 * Asked before every slice: a tap on a sample whose ink is under way makes it so.
 * `context`: what to write it in, kept for the next; without one it has its own.
 */
export async function rebuildInk(
  work: Artwork,
  recording: InkRecording,
  progress?: (p: number) => void,
  cancelled?: () => boolean,
  urgent: () => boolean = () => false,
  context?: InkContext,
): Promise<RebuiltInk | null> {
  const own = context ? null : new InkContext();
  const gl = await (context ?? own!).open();
  const renderer = new PaperRenderer(gl);
  const slicer = new Slicer(gl, urgent);
  try {
    renderer.fineBudget = 8_000_000;
    renderer.paper = findPaper(work.paperID);
    renderer.guide = { ...work.guide };
    const maxTex = gl.getParameter(gl.MAX_TEXTURE_SIZE) as number;
    const size = simulationSize(work.widthCM, work.heightCM, WEB_SIM_PIXELS, maxTex);
    // The detail layer as the desk would make it on this screen (see PaperScene.layOut).
    const dpr = Math.min(2, devicePixelRatio || 1);
    renderer.resize(size.width, size.height, ((96 / 2.54) * dpr) / size.pxPerCM);
    renderer.pxPerCM = size.pxPerCM;
    const engine = new StrokeEngine(new BrushState());
    engine.paper = renderer.paper;
    engine.pxPerCM = size.pxPerCM;
    const player = new InkPlayer(
      recording,
      size.width / Math.max(1, recording.width),
      size.height / Math.max(1, recording.height),
    );

    let clock = 0;
    const step = (dt: number) => {
      if (player.clock < player.duration) player.advance(dt, engine, renderer, clock);
      const pending = engine.takeStamps();
      renderer.applyStamps(pending.contact, pending.seep, pending.min, pending.max, clock);
      renderer.simulate(dt, clock);
      clock += dt;
    };
    const dt = 1 / 120;
    // Drying takes the last fifth of the bar.
    while (player.clock < player.duration) {
      await slicer.run(() => player.clock < player.duration, () => step(dt));
      if (cancelled?.() || gl.isContextLost()) return null;
      progress?.((0.8 * player.clock) / Math.max(player.duration, 0.01));
    }
    // Let every last drop settle and dry (at <= 8/240s per step so simulation never drops residual dt).
    const dryDT = 1 / 30;
    let waited = 0;
    const drying = () => renderer.isWet && waited < 150;
    while (drying()) {
      await slicer.run(drying, () => {
        step(dryDT);
        waited += dryDT;
      });
      if (cancelled?.() || gl.isContextLost()) return null;
      progress?.(0.8 + 0.2 * Math.min(1, waited / 30));
    }
    const reading = renderer.inkData();
    if (!reading) return null;
    const [ink, fine] = await Promise.all([reading, renderer.fineData()]);
    // Read from a context lost meanwhile, the ink would be blank.
    if (gl.isContextLost()) return null;
    progress?.(1);
    return { ink, fine, width: renderer.width, height: renderer.height };
  } finally {
    slicer.dispose();
    renderer.dispose();
    own?.release();
  }
}

/**
 * A picture of a work from its saved ink, drawn off screen: its thumbnail, without whatever lay
 * on the strokes when the last one was taken (snow).
 */
export async function inkPicture(work: Artwork, ink: Uint16Array, fine: ArrayBuffer | null, maxSide: number): Promise<Blob | null> {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 1;
  const gl = createContext(canvas);
  const renderer = new PaperRenderer(gl);
  try {
    renderer.fineBudget = 8_000_000;
    renderer.paper = findPaper(work.paperID);
    renderer.guide = { ...work.guide };
    const maxTex = gl.getParameter(gl.MAX_TEXTURE_SIZE) as number;
    const size = simulationSize(work.widthCM, work.heightCM, WEB_SIM_PIXELS, maxTex);
    if (size.width !== work.inkWidth || size.height !== work.inkHeight) return null;
    const dpr = Math.min(2, devicePixelRatio || 1);
    renderer.resize(size.width, size.height, ((96 / 2.54) * dpr) / size.pxPerCM);
    renderer.pxPerCM = size.pxPerCM;
    renderer.loadInk(ink);
    if (fine) renderer.loadFine(fine);
    const decor = await decorPicture(work.decor, work.widthCM, work.heightCM, work.guide, Math.min(4096, maxSide * 2));
    if (decor) renderer.setDecorImage(decor, true);
    const img = await renderer.imageLater(maxSide, true);
    if (!img || gl.isContextLost()) return null;
    const c = document.createElement('canvas');
    c.width = img.width;
    c.height = img.height;
    c.getContext('2d')!.putImageData(img, 0, 0);
    return await new Promise((resolve) => c.toBlob(resolve, 'image/jpeg', 0.85));
  } finally {
    renderer.dispose();
    gl.getExtension('WEBGL_lose_context')?.loseContext();
  }
}
