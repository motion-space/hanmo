// WebGL2 port of apps/ios/Hanmo/Ink/PaperRenderer.swift: owns the ink/water textures of one
// sheet and runs the simulation on them.
import { guideCellAt, guideIndex, guideLayout, PAPERS, STAMP_FLOATS, type GuideLayout, type Copybook, type GuideConfig, type PaperKind, type StampList } from '@hanmo/core';
import { copyRect, drawFullscreen, fence, floatsToHalves, formats, FULLSCREEN_VS, maxTextureSize, Pair, Program, Target, type GL } from './gl';
import * as S from './shaders/paper';

export type Box = { x0: number; y0: number; x1: number; y1: number };

const union = (a: Box | null, b: Box): Box =>
  a ? { x0: Math.min(a.x0, b.x0), y0: Math.min(a.y0, b.y0), x1: Math.max(a.x1, b.x1), y1: Math.max(a.y1, b.y1) } : b;

const intersectBox = (a: Box, b: Box): Box | null => {
  const x0 = Math.max(a.x0, b.x0), y0 = Math.max(a.y0, b.y0);
  const x1 = Math.min(a.x1, b.x1), y1 = Math.min(a.y1, b.y1);
  return x1 > x0 && y1 > y0 ? { x0, y0, x1, y1 } : null;
};

const FINE_TILE = 128;

interface FinePatch {
  box: Box;
  tex: Target;
}

interface UndoEntry {
  x: number;
  y: number;
  w: number;
  h: number;
  wet: Target;
  dry: Target;
  finePatches: FinePatch[];
  fineContent: Box | null;
  hasGold: boolean;
  /** Remaining simulation drying seconds inside this region (0 when already dry). */
  wetLeft: number;
  /** The caller's name for the step, handed back when it is undone or redone. */
  tag: number;
}

const entryBytes = (e: UndoEntry) => {
  let n = e.wet.bytes + e.dry.bytes;
  for (const p of e.finePatches) n += p.tex.bytes;
  return n;
};
const disposeEntry = (e: UndoEntry) => {
  e.wet.dispose();
  e.dry.dispose();
  for (const p of e.finePatches) p.tex.dispose();
};

/** Every program a sheet uses, for building them ahead of the first sheet. */
export const paperShaders = (): [string, string][] => [
  [S.STAMP_VS, S.STAMP_LAYER_FS],
  [S.STAMP_VS, S.STAMP_FINE_FS],
  [S.STAMP_VS, S.STAMP_SEEP_FS],
  [S.TILE_STEP_VS, S.STEP_FS],
  ...[S.TRANSFER_FS, S.STEP_FS, S.PAPERGEN_FS, S.COMPOSITE_FS, S.COPY_FS, S.FOLD_FS, S.COVER_FS, S.COVER_FINE_FS, S.NOTHING_FS, S.ERASE_FS, S.ERASE_FINE_FS, S.SENSE_FS, S.BLIT_FS].map((fs): [string, string] => [FULLSCREEN_VS, fs]),
];

const FINE_MAGIC = 0x31464d48; // "HMF1"

/** Whether contexts hand half floats back as they are: the browser's answer, asked once a page. */
let readsHalves: boolean | null = null;

export class PaperRenderer {
  private stampLayer: Program;
  private stampFine: Program;
  private stampSeep: Program;
  private transfer: Program;
  private step: Program;
  private tileStep: Program;
  private gen: Program;
  private compositeP: Program;
  private copy: Program;
  private fold: Program;
  private cover: Program;
  private coverFine: Program;
  private nothing: Program;
  private eraseP: Program;
  private eraseFineP: Program;
  private senseP: Program;
  private blitP: Program;
  private stampVAO: WebGLVertexArrayObject;
  private stampBuffer: WebGLBuffer;
  private stampCapBytes = 0;
  private tileVAO: WebGLVertexArrayObject;
  private tileBuffer: WebGLBuffer;
  private tileCapFloats = 0;
  private tileOrigins = new Float32Array(256);
  private cornerBuffer: WebGLBuffer;
  private emptyVAO: WebGLVertexArrayObject;
  private fmt;

  width = 0;
  height = 0;
  private wet: Target[] = [];
  private dry: Target[] = [];
  private pairs: Pair[] = [];
  private paperTex: Target | null = null;
  /** The stroke in progress (max-blended) and the part of it already put on the sheet. */
  private layer: Target | null = null;
  private layerDone: Target | null = null;
  private layerBox: Box | null = null;
  private cur = 0;

  // The pigment that fixes where the hairs touch is kept apart at display resolution.
  private fine: Target | null = null;
  private fineStroke: Target | null = null;
  fineWidth = 0;
  fineHeight = 0;
  private fineScale = 1;
  private readonly fixedShare = 0.72;
  private fineBox: Box | null = null;
  private fineContent: Box | null = null;
  private pendingFine: FinePatch[] = [];
  private pendingFineTiles = new Set<number>();
  /** 泥金: there may be gold on the sheet, and the stroke not yet folded in has some. */
  private hasGold = false;
  private strokeGold = false;

  private undoStack: UndoEntry[] = [];
  private redoStack: UndoEntry[] = [];
  private undoBytes = 0;
  private readonly maxUndoSteps = 200;
  private readonly undoBudget = 256 << 20;
  private base: { wet: Target; dry: Target } | null = null;
  private baseDirtyTiles: boolean[] = [];
  private stepOpen = false;
  private stepBox: Box | null = null;
  private stepTag = 0;
  private stepHadGold = false;
  private stepHadFineContent: Box | null = null;
  /** Per-tile remaining drying seconds captured when `base.wet` was snapshotted in `beginUndoStep`. */
  private stepTileWetLeft: Float64Array = new Float64Array(0);

  private readonly tileSize = 32;
  private tilesX = 0;
  private tilesY = 0;
  private tileUntil: Float64Array = new Float64Array(0);
  private liveCount = 0;
  private simClock = 0;
  private simAge = 0;
  private simStepIndex = 0;
  private expandSteps = 0;
  /** Active wavefronts that expand outward by 1 tile every 24 simulation steps up to `maxBox`. */
  private wavefronts: { cur: Box; max: Box; until: number }[] = [];
  // Water laid by one stroke does not pile up on itself (its footprints are merged), but it does
  // on what earlier strokes left: each tile remembers how long it still had to dry when the
  // stroke now being written first reached it.
  private tileCarry: Float64Array = new Float64Array(0);
  private tileStroke: Int32Array = new Int32Array(0);
  private strokeID = 0;
  private readonly stepDT = 1 / 240;

  paper: PaperKind = PAPERS[0];
  guide: GuideConfig = { style: 'none', rows: 4, cols: 3, margin: 0.06 };
  /** Sheet pixels to a centimetre, for guides with a gap in centimetres; 0 counts pixels as centimetres. */
  pxPerCM = 36;
  /** Water evaporation per second. */
  evaporation = 0.25;
  /** Brush-tip hover shadow: uv.xy, height, strength. */
  hover: [number, number, number, number] = [0, 0, 0, 0];
  /** Tiles that dried out in the last simulation call; they want one last redraw. */
  retiredRects: Box[] = [];
  /** Upper bound on the detail layer, in pixels. */
  fineBudget = 12_000_000;
  /** 字帖: where the picture to write over lies. Shown once its picture is set too. */
  copybook: Copybook | null = null;
  private copyTex: WebGLTexture | null = null;
  private decorTex: WebGLTexture | null = null;

  constructor(readonly gl: GL) {
    this.fmt = formats(gl);
    this.stampLayer = new Program(gl, S.STAMP_VS, S.STAMP_LAYER_FS);
    this.stampFine = new Program(gl, S.STAMP_VS, S.STAMP_FINE_FS);
    this.stampSeep = new Program(gl, S.STAMP_VS, S.STAMP_SEEP_FS);
    this.transfer = new Program(gl, FULLSCREEN_VS, S.TRANSFER_FS);
    this.step = new Program(gl, FULLSCREEN_VS, S.STEP_FS);
    this.tileStep = new Program(gl, S.TILE_STEP_VS, S.STEP_FS);
    this.gen = new Program(gl, FULLSCREEN_VS, S.PAPERGEN_FS);
    this.compositeP = new Program(gl, FULLSCREEN_VS, S.COMPOSITE_FS);
    this.copy = new Program(gl, FULLSCREEN_VS, S.COPY_FS);
    this.fold = new Program(gl, FULLSCREEN_VS, S.FOLD_FS);
    this.cover = new Program(gl, FULLSCREEN_VS, S.COVER_FS);
    this.coverFine = new Program(gl, FULLSCREEN_VS, S.COVER_FINE_FS);
    this.nothing = new Program(gl, FULLSCREEN_VS, S.NOTHING_FS);
    this.eraseP = new Program(gl, FULLSCREEN_VS, S.ERASE_FS);
    this.eraseFineP = new Program(gl, FULLSCREEN_VS, S.ERASE_FINE_FS);
    this.senseP = new Program(gl, FULLSCREEN_VS, S.SENSE_FS);
    this.blitP = new Program(gl, FULLSCREEN_VS, S.BLIT_FS);

    this.emptyVAO = gl.createVertexArray()!;
    this.stampVAO = gl.createVertexArray()!;
    this.stampBuffer = gl.createBuffer()!;
    gl.bindVertexArray(this.stampVAO);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.stampBuffer);
    for (let i = 0; i < 5; i++) {
      gl.enableVertexAttribArray(i);
      gl.vertexAttribPointer(i, 4, gl.FLOAT, false, 80, i * 16);
      gl.vertexAttribDivisor(i, 1);
    }
    // Some implementations refuse to draw when every attribute is per instance.
    this.cornerBuffer = gl.createBuffer()!;
    gl.bindBuffer(gl.ARRAY_BUFFER, this.cornerBuffer);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(5);
    gl.vertexAttribPointer(5, 2, gl.FLOAT, false, 0, 0);

    this.tileVAO = gl.createVertexArray()!;
    this.tileBuffer = gl.createBuffer()!;
    gl.bindVertexArray(this.tileVAO);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.tileBuffer);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 8, 0);
    gl.vertexAttribDivisor(0, 1);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.cornerBuffer);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 0, 0);
    gl.bindVertexArray(null);
  }

  get canUndo() {
    return (this.stepOpen && this.stepBox !== null) || this.undoStack.length > 0;
  }
  get canRedo() {
    return this.redoStack.length > 0;
  }
  get isWet() {
    return this.liveCount > 0;
  }

  // MARK: Sheet setup

  private makeTarget(w: number, h: number, fmt = this.fmt.rgba16f) {
    return new Target(this.gl, Math.max(1, w), Math.max(1, h), fmt);
  }

  private disposeSheet() {
    for (const t of [...this.wet, ...this.dry, this.paperTex, this.layer, this.layerDone, this.fine, this.fineStroke, this.base?.wet, this.base?.dry]) {
      t?.dispose();
    }
    for (const p of this.pendingFine) p.tex.dispose();
    for (const p of this.pairs) p.dispose();
    for (const e of [...this.undoStack, ...this.redoStack]) disposeEntry(e);
    this.wet = [];
    this.dry = [];
    this.pairs = [];
    this.paperTex = null;
    this.layer = null;
    this.layerDone = null;
    this.layerBox = null;
    this.fine = null;
    this.fineStroke = null;
    this.undoStack = [];
    this.redoStack = [];
    this.undoBytes = 0;
    this.base = null;
    this.pendingFine = [];
    this.pendingFineTiles.clear();
    this.wavefronts = [];
    this.width = 0;
    this.height = 0;
  }

  /** Lays out a fresh, blank sheet. `detail` is how many times finer the crisp layer should be. */
  resize(w: number, h: number, detail = 1) {
    this.disposeSheet();
    const max = maxTextureSize(this.gl);
    const rawW = Math.max(1, Math.round(w));
    const rawH = Math.max(1, Math.round(h));
    const fit = Math.min(1, max / Math.max(rawW, rawH));
    w = Math.max(1, Math.min(max, Math.round(rawW * fit)));
    h = Math.max(1, Math.min(max, Math.round(rawH * fit)));
    this.width = w;
    this.height = h;
    const cap = Math.min(Math.sqrt(this.fineBudget / Math.max(1, w * h)), max / Math.max(w, h));
    this.fineScale = Math.min(Math.max(1, detail), cap);
    this.fineWidth = Math.max(1, Math.min(max, Math.round(w * this.fineScale)));
    this.fineHeight = Math.max(1, Math.min(max, Math.round(h * this.fineScale)));
    this.fine = this.makeTarget(this.fineWidth, this.fineHeight);
    this.fineStroke = this.makeTarget(this.fineWidth, this.fineHeight);
    this.fineBox = null;
    this.fineContent = null;
    this.wet = [this.makeTarget(w, h), this.makeTarget(w, h)];
    this.dry = [this.makeTarget(w, h), this.makeTarget(w, h)];
    this.pairs = [new Pair(this.gl, this.wet[0], this.dry[0]), new Pair(this.gl, this.wet[1], this.dry[1])];
    this.paperTex = this.makeTarget(w, h, this.fmt.rgba8);
    this.layer = this.makeTarget(w, h);
    this.layerDone = this.makeTarget(w, h);
    this.layerBox = null;
    this.undoStack = [];
    this.redoStack = [];
    this.undoBytes = 0;
    this.stepOpen = false;
    this.stepBox = null;
    this.stepHadGold = false;
    this.stepHadFineContent = null;
    this.cur = 0;
    this.tilesX = Math.ceil(w / this.tileSize);
    this.tilesY = Math.ceil(h / this.tileSize);
    const totalTiles = this.tilesX * this.tilesY;
    this.tileUntil = new Float64Array(totalTiles);
    this.stepTileWetLeft = new Float64Array(totalTiles);
    this.tileCarry = new Float64Array(totalTiles);
    this.tileStroke = new Int32Array(totalTiles).fill(-1);
    this.baseDirtyTiles = new Array(totalTiles).fill(true);
    this.liveCount = 0;
    this.simClock = 0;
    this.simAge = 0;
    this.expandSteps = 0;
    this.wavefronts = [];
    this.clear();
    this.regeneratePaper();
    this.layer?.clear();
    this.layerDone?.clear();
  }

  private clearTargetBox(t: Target | null, box: Box | null) {
    if (!t || !box || box.x1 <= box.x0 || box.y1 <= box.y0) return;
    const gl = this.gl;
    gl.bindFramebuffer(gl.FRAMEBUFFER, t.fbo);
    gl.enable(gl.SCISSOR_TEST);
    gl.scissor(box.x0, box.y0, box.x1 - box.x0, box.y1 - box.y0);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.disable(gl.SCISSOR_TEST);
  }

  clear() {
    for (const t of [...this.wet, ...this.dry, this.fine, this.fineStroke]) t?.clear();
    this.fineBox = null;
    this.fineContent = null;
    this.hasGold = false;
    this.strokeGold = false;
    this.tileUntil.fill(0);
    this.baseDirtyTiles.fill(true);
    this.wavefronts = [];
    this.liveCount = 0;
    this.simClock = 0;
    this.expandSteps = 0;
    this.strokeID++;
  }

  private alignToTiles(box: Box): Box {
    if (this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return box;
    const ts = this.tileSize;
    const tx0 = Math.max(0, Math.floor(box.x0 / ts));
    const ty0 = Math.max(0, Math.floor(box.y0 / ts));
    const tx1 = Math.min(this.tilesX, Math.ceil(box.x1 / ts));
    const ty1 = Math.min(this.tilesY, Math.ceil(box.y1 / ts));
    return { x0: tx0 * ts, y0: ty0 * ts, x1: Math.min(this.width, tx1 * ts), y1: Math.min(this.height, ty1 * ts) };
  }

  private maxWetLeftIn(box: Box): number {
    if (this.liveCount === 0 || this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return 0;
    const tx0 = Math.max(0, Math.floor(box.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(box.y0 / this.tileSize));
    const tx1 = Math.min(this.tilesX - 1, Math.floor((box.x1 - 1) / this.tileSize));
    const ty1 = Math.min(this.tilesY - 1, Math.floor((box.y1 - 1) / this.tileSize));
    let best = 0;
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        const u = this.tileUntil[ty * this.tilesX + tx];
        if (u > this.simAge) best = Math.max(best, u - this.simAge);
      }
    }
    for (const wf of this.wavefronts) {
      if (wf.until > this.simAge && intersectBox(wf.max, box)) {
        best = Math.max(best, wf.until - this.simAge);
      }
    }
    return best;
  }

  private maxSnapshotWetLeftIn(box: Box): number {
    if (this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0 || this.stepTileWetLeft.length === 0) return 0;
    const tx0 = Math.max(0, Math.floor(box.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(box.y0 / this.tileSize));
    const tx1 = Math.min(this.tilesX - 1, Math.floor((box.x1 - 1) / this.tileSize));
    const ty1 = Math.min(this.tilesY - 1, Math.floor((box.y1 - 1) / this.tileSize));
    let best = 0;
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        best = Math.max(best, this.stepTileWetLeft[ty * this.tilesX + tx]);
      }
    }
    return best;
  }

  private retireTilesInside(box: Box) {
    if (this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return;
    const tx0 = Math.max(0, Math.floor(box.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(box.y0 / this.tileSize));
    const tx1 = Math.min(this.tilesX - 1, Math.floor((box.x1 - 1) / this.tileSize));
    const ty1 = Math.min(this.tilesY - 1, Math.floor((box.y1 - 1) / this.tileSize));
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        const i = ty * this.tilesX + tx;
        if (this.tileUntil[i] > 0) {
          this.tileUntil[i] = 0;
          this.liveCount--;
        }
      }
    }
    if (this.liveCount <= 0) {
      this.liveCount = 0;
      this.wavefronts = [];
    }
  }

  private tileRect(tx0: number, ty: number, tx1: number): Box {
    return { x0: tx0 * this.tileSize, y0: ty * this.tileSize, x1: Math.min(this.width, tx1 * this.tileSize), y1: Math.min(this.height, (ty + 1) * this.tileSize) };
  }

  private markDirtyBoxes(box: Box) {
    if (this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return;
    const tx0 = Math.max(0, Math.floor(box.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(box.y0 / this.tileSize));
    const tx1 = Math.min(this.tilesX - 1, Math.floor((box.x1 - 1) / this.tileSize));
    const ty1 = Math.min(this.tilesY - 1, Math.floor((box.y1 - 1) / this.tileSize));
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        this.baseDirtyTiles[ty * this.tilesX + tx] = true;
      }
    }
  }

  /** Keeps the tiles under `box` simulating for the `drying` seconds this stroke's water needs, on
   *  top of whatever earlier strokes left there still wet: water from crossing strokes adds up. */
  private markWet(box: Box, drying: number) {
    if (this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return;
    if (this.liveCount === 0) this.simClock = 0;
    const tx0 = Math.max(0, Math.floor(box.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(box.y0 / this.tileSize));
    const tx1 = Math.min(this.tilesX - 1, Math.floor((box.x1 - 1) / this.tileSize));
    const ty1 = Math.min(this.tilesY - 1, Math.floor((box.y1 - 1) / this.tileSize));
    const longest = this.dryingTimeFor(3);
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        const i = ty * this.tilesX + tx;
        this.baseDirtyTiles[i] = true;
        if (this.tileStroke[i] !== this.strokeID) {
          this.tileStroke[i] = this.strokeID;
          this.tileCarry[i] = Math.max(0, this.tileUntil[i] - this.simAge);
        }
        if (this.tileUntil[i] === 0) this.liveCount++;
        this.tileUntil[i] = Math.max(this.tileUntil[i], this.simAge + Math.min(longest, this.tileCarry[i] + drying));
      }
    }
  }

  private markLive(box: Box, untilAge: number) {
    if (this.tilesX === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return;
    if (this.liveCount === 0) this.simClock = 0;
    const tx0 = Math.max(0, Math.floor(box.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(box.y0 / this.tileSize));
    const tx1 = Math.min(this.tilesX - 1, Math.floor((box.x1 - 1) / this.tileSize));
    const ty1 = Math.min(this.tilesY - 1, Math.floor((box.y1 - 1) / this.tileSize));
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        const i = ty * this.tilesX + tx;
        this.baseDirtyTiles[i] = true;
        if (this.tileUntil[i] === 0) this.liveCount++;
        this.tileUntil[i] = Math.max(this.tileUntil[i], untilAge);
      }
    }
  }

  /** The wet tiles, as one rectangle per run along each row. */
  get wetRects(): Box[] {
    const rects: Box[] = [];
    for (let ty = 0; ty < this.tilesY; ty++) {
      let tx = 0;
      while (tx < this.tilesX) {
        if (this.tileUntil[ty * this.tilesX + tx] <= 0) {
          tx++;
          continue;
        }
        const start = tx;
        while (tx < this.tilesX && this.tileUntil[ty * this.tilesX + tx] > 0) tx++;
        rects.push(this.tileRect(start, ty, tx));
      }
    }
    return rects;
  }

  /** Builds the fibre structure of the current paper kind. */
  regeneratePaper() {
    const gl = this.gl;
    if (!this.paperTex) return;
    let seed = 0;
    for (const ch of this.paper.id) seed = (seed * 31 + ch.codePointAt(0)!) % 97;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.paperTex.fbo);
    gl.viewport(0, 0, this.width, this.height);
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.BLEND);
    gl.bindVertexArray(this.emptyVAO);
    this.gen.use().f4('uA', [seed, this.paper.fiber, 3.0, this.paper.flecks]);
    drawFullscreen(gl);
  }

  /** The copybook's picture (top row first), or null to take it away. `premultiply` asks WebGL to premultiply on upload. */
  setCopybookImage(source: TexImageSource | null, premultiply = false) {
    const gl = this.gl;
    if (this.copyTex) gl.deleteTexture(this.copyTex);
    this.copyTex = null;
    if (!source) return;
    const tex = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, premultiply);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, source);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    // Shown far smaller than it is stored, more often than not.
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    this.copyTex = tex;
  }

  /** The sheet's 装饰 (top row first, the whole sheet), or null for none. */
  setDecorImage(source: TexImageSource | null, premultiply = false) {
    const gl = this.gl;
    if (this.decorTex) gl.deleteTexture(this.decorTex);
    this.decorTex = null;
    if (!source) return;
    const tex = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, premultiply);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, source);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    this.decorTex = tex;
  }

  get hasCopybookImage() {
    return !!this.copyTex;
  }

  // MARK: Undo

  private snapshot(src: Target, box: Box): Target {
    const w = box.x1 - box.x0, h = box.y1 - box.y0;
    const t = this.makeTarget(w, h);
    copyRect(this.gl, src, box.x0, box.y0, w, h, t, 0, 0);
    return t;
  }

  private backupFineRegion(box: Box) {
    if (!this.fine || !this.fineContent) return;
    const hit = intersectBox(box, this.fineContent);
    if (!hit) return;
    const cols = Math.max(1, Math.ceil(this.fineWidth / FINE_TILE));
    const rows = Math.max(1, Math.ceil(this.fineHeight / FINE_TILE));
    const tx0 = Math.max(0, Math.floor(hit.x0 / FINE_TILE)), ty0 = Math.max(0, Math.floor(hit.y0 / FINE_TILE));
    const tx1 = Math.min(cols - 1, Math.floor((hit.x1 - 1) / FINE_TILE)), ty1 = Math.min(rows - 1, Math.floor((hit.y1 - 1) / FINE_TILE));
    for (let ty = ty0; ty <= ty1; ty++) {
      for (let tx = tx0; tx <= tx1; tx++) {
        if (this.pendingFineTiles.has(ty * cols + tx)) continue;
        let xEnd = tx + 1;
        while (xEnd <= tx1 && !this.pendingFineTiles.has(ty * cols + xEnd)) xEnd++;
        let yEnd = ty + 1;
        while (yEnd <= ty1) {
          let rowFree = true;
          for (let c = tx; c < xEnd; c++) {
            if (this.pendingFineTiles.has(yEnd * cols + c)) {
              rowFree = false;
              break;
            }
          }
          if (!rowFree) break;
          yEnd++;
        }
        for (let r = ty; r < yEnd; r++) {
          for (let c = tx; c < xEnd; c++) this.pendingFineTiles.add(r * cols + c);
        }
        const tb = intersectBox(
          {
            x0: tx * FINE_TILE,
            y0: ty * FINE_TILE,
            x1: Math.min(this.fineWidth, xEnd * FINE_TILE),
            y1: Math.min(this.fineHeight, yEnd * FINE_TILE),
          },
          this.fineContent,
        );
        if (tb) this.pendingFine.push({ box: tb, tex: this.snapshot(this.fine, tb) });
      }
    }
  }

  /** Files the step in progress as a history entry and folds the finished stroke's detail in. */
  private closeStep() {
    let entry: UndoEntry | null = null;
    const box = this.stepBox;
    if (this.stepOpen && box && this.base && box.x1 > box.x0 && box.y1 > box.y0) {
      entry = {
        x: box.x0,
        y: box.y0,
        w: box.x1 - box.x0,
        h: box.y1 - box.y0,
        wet: this.snapshot(this.base.wet, box),
        dry: this.snapshot(this.base.dry, box),
        finePatches: [],
        fineContent: this.stepHadFineContent ? { ...this.stepHadFineContent } : null,
        hasGold: this.stepHadGold,
        wetLeft: this.maxSnapshotWetLeftIn(box),
        tag: this.stepTag,
      };
      if (this.pendingFine.length > 0) {
        entry.finePatches = this.pendingFine;
        this.pendingFine = [];
      } else if (this.fineBox && this.fine) {
        entry.finePatches = [{ box: this.fineBox, tex: this.snapshot(this.fine, this.fineBox) }];
      }
    }
    for (const p of this.pendingFine) p.tex.dispose();
    this.pendingFine = [];
    this.pendingFineTiles.clear();
    const fb = this.fineBox;
    if (fb && this.fine && this.fineStroke) {
      const gl = this.gl;
      if (this.strokeGold) this.coverUnderGold(fb);
      this.strokeGold = false;
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.fine.fbo);
      gl.viewport(0, 0, this.fineWidth, this.fineHeight);
      gl.enable(gl.SCISSOR_TEST);
      gl.scissor(fb.x0, fb.y0, fb.x1 - fb.x0, fb.y1 - fb.y0);
      gl.enable(gl.BLEND);
      gl.blendEquation(gl.FUNC_ADD);
      gl.blendFunc(gl.ONE, gl.ONE);
      gl.bindVertexArray(this.emptyVAO);
      this.fold.use().tex('uSrc', 0, this.fineStroke.tex);
      drawFullscreen(gl);
      gl.disable(gl.BLEND);
      gl.disable(gl.SCISSOR_TEST);
      this.clearTargetBox(this.fineStroke, fb);
      this.fineContent = union(this.fineContent, fb);
      this.fineBox = null;
    }
    if (entry) {
      this.clearRedo();
      this.undoStack.push(entry);
      this.undoBytes += entryBytes(entry);
      while (this.undoStack.length > this.maxUndoSteps || (this.undoBytes > this.undoBudget && this.undoStack.length > 1)) {
        const old = this.undoStack.shift()!;
        this.undoBytes -= entryBytes(old);
        disposeEntry(old);
      }
    }
    this.stepOpen = false;
    this.stepBox = null;
    this.stepHadFineContent = null;
  }

  /** Takes the ink under the finished stroke's gold off the sheet, inside `fb` of the detail layer. */
  private coverUnderGold(fb: Box) {
    if (!this.fine || !this.fineStroke) return;
    const gl = this.gl, s = this.fineScale;
    gl.bindVertexArray(this.emptyVAO);
    gl.enable(gl.SCISSOR_TEST);
    gl.enable(gl.BLEND);
    gl.blendEquation(gl.FUNC_ADD);
    // The water and the gold already there, both in alpha, are left alone.
    gl.blendFuncSeparate(gl.ZERO, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE);
    const x0 = Math.max(0, Math.floor(fb.x0 / s)), y0 = Math.max(0, Math.floor(fb.y0 / s));
    const x1 = Math.min(this.width, Math.ceil(fb.x1 / s)), y1 = Math.min(this.height, Math.ceil(fb.y1 / s));
    if (x1 > x0 && y1 > y0) {
      gl.scissor(x0, y0, x1 - x0, y1 - y0);
      this.cover.use().tex('uSrc', 0, this.fineStroke.tex);
      for (const pair of this.pairs) {
        pair.bind();
        drawFullscreen(gl);
      }
      this.markDirtyBoxes({ x0, y0, x1, y1 });
    }
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.fine.fbo);
    gl.viewport(0, 0, this.fineWidth, this.fineHeight);
    gl.scissor(fb.x0, fb.y0, fb.x1 - fb.x0, fb.y1 - fb.y0);
    this.coverFine.use().tex('uSrc', 0, this.fineStroke.tex);
    drawFullscreen(gl);
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE);
  }

  private clearRedo() {
    for (const e of this.redoStack) {
      this.undoBytes -= entryBytes(e);
      disposeEntry(e);
    }
    this.redoStack = [];
  }

  private refreshUndoBase() {
    if (!this.base) return;
    const gl = this.gl;
    let dirtyCount = 0;
    for (const d of this.baseDirtyTiles) if (d) dirtyCount++;
    if (dirtyCount * 2 >= this.baseDirtyTiles.length) {
      copyRect(gl, this.wet[this.cur], 0, 0, this.width, this.height, this.base.wet, 0, 0);
      copyRect(gl, this.dry[this.cur], 0, 0, this.width, this.height, this.base.dry, 0, 0);
    } else if (dirtyCount > 0) {
      for (let i = 0; i < this.baseDirtyTiles.length; i++) {
        if (!this.baseDirtyTiles[i]) continue;
        const x = i % this.tilesX, y = Math.floor(i / this.tilesX);
        let xEnd = x + 1, yEnd = y + 1;
        while (xEnd < this.tilesX && this.baseDirtyTiles[y * this.tilesX + xEnd]) xEnd++;
        while (yEnd < this.tilesY) {
          let rowAll = true;
          for (let col = x; col < xEnd; col++) {
            if (!this.baseDirtyTiles[yEnd * this.tilesX + col]) {
              rowAll = false;
              break;
            }
          }
          if (!rowAll) break;
          yEnd++;
        }
        for (let row = y; row < yEnd; row++) {
          for (let col = x; col < xEnd; col++) this.baseDirtyTiles[row * this.tilesX + col] = false;
        }
        const ox = x * this.tileSize, oy = y * this.tileSize;
        const sw = Math.min(this.width, xEnd * this.tileSize) - ox;
        const sh = Math.min(this.height, yEnd * this.tileSize) - oy;
        copyRect(gl, this.wet[this.cur], ox, oy, sw, sh, this.base.wet, ox, oy);
        copyRect(gl, this.dry[this.cur], ox, oy, sw, sh, this.base.dry, ox, oy);
      }
    }
    for (let i = 0; i < this.tileUntil.length; i++) this.baseDirtyTiles[i] = this.tileUntil[i] > 0;
  }

  /** Call before anything that should be undoable as one step (a stroke, clearing the sheet).
   *  `tag` names the step; `undo` and `redo` hand it back. */
  beginUndoStep(wholeSheet = false, tag = 0) {
    if (this.wet.length === 0) return;
    this.closeStep();
    this.clearRedo();
    if (!this.base) this.base = { wet: this.makeTarget(this.width, this.height), dry: this.makeTarget(this.width, this.height) };
    this.refreshUndoBase();
    if (wholeSheet && this.fine && this.fineContent) {
      this.pendingFine = [{ box: this.fineContent, tex: this.snapshot(this.fine, this.fineContent) }];
      const cols = Math.max(1, Math.ceil(this.fineWidth / FINE_TILE));
      const rows = Math.max(1, Math.ceil(this.fineHeight / FINE_TILE));
      for (let i = 0; i < cols * rows; i++) this.pendingFineTiles.add(i);
    }
    this.stepOpen = true;
    this.stepTag = tag;
    this.stepHadGold = this.hasGold;
    this.stepHadFineContent = this.fineContent ? { ...this.fineContent } : null;
    // Capture per-tile remaining wet time at the exact instant `base.wet` was snapshotted, so
    // even if a slow stroke or erase reaches an area after it dried on the live sheet, undoing
    // back to `base.wet` still wakes every tile that was wet in `base.wet`.
    if (this.stepTileWetLeft.length !== this.tileUntil.length) {
      this.stepTileWetLeft = new Float64Array(this.tileUntil.length);
    }
    for (let i = 0; i < this.tileUntil.length; i++) {
      const u = this.tileUntil[i];
      this.stepTileWetLeft[i] = u > this.simAge ? u - this.simAge : 0;
    }
    for (const wf of this.wavefronts) {
      const rem = wf.until - this.simAge;
      if (rem <= 0) continue;
      const tx0 = Math.max(0, Math.floor(wf.max.x0 / this.tileSize)), ty0 = Math.max(0, Math.floor(wf.max.y0 / this.tileSize));
      const tx1 = Math.min(this.tilesX - 1, Math.floor((wf.max.x1 - 1) / this.tileSize));
      const ty1 = Math.min(this.tilesY - 1, Math.floor((wf.max.y1 - 1) / this.tileSize));
      for (let ty = ty0; ty <= ty1; ty++) {
        for (let tx = tx0; tx <= tx1; tx++) {
          const idx = ty * this.tilesX + tx;
          if (rem > this.stepTileWetLeft[idx]) this.stepTileWetLeft[idx] = rem;
        }
      }
    }
    this.stepBox = wholeSheet ? { x0: 0, y0: 0, x1: this.width, y1: this.height } : null;
  }

  /** Takes back the step in progress (a cancelled stroke) without touching older ones. */
  abandonStep(_now: number) {
    if (!this.stepOpen) return;
    const gl = this.gl;
    if (this.stepBox && this.base && this.stepBox.x1 > this.stepBox.x0 && this.stepBox.y1 > this.stepBox.y0) {
      const b = this.stepBox, w = b.x1 - b.x0, h = b.y1 - b.y0;
      const wetLeft = this.maxSnapshotWetLeftIn(b);
      for (let i = 0; i < 2; i++) {
        copyRect(gl, this.base.wet, b.x0, b.y0, w, h, this.wet[i], b.x0, b.y0);
        copyRect(gl, this.base.dry, b.x0, b.y0, w, h, this.dry[i], b.x0, b.y0);
      }
      this.markDirtyBoxes(b);
      if (wetLeft > 0) this.markLive(b, this.simAge + wetLeft);
      else this.retireTilesInside(b);
    }
    if (this.pendingFine.length > 0 && this.fine) {
      for (const p of this.pendingFine) {
        const fb = p.box;
        copyRect(gl, p.tex, 0, 0, fb.x1 - fb.x0, fb.y1 - fb.y0, this.fine, fb.x0, fb.y0);
        p.tex.dispose();
      }
    } else {
      for (const p of this.pendingFine) p.tex.dispose();
    }
    this.fineContent = this.stepHadFineContent ? { ...this.stepHadFineContent } : null;
    this.pendingFine = [];
    this.pendingFineTiles.clear();
    this.clearTargetBox(this.fineStroke, this.fineBox);
    this.clearTargetBox(this.layer, this.layerBox);
    this.clearTargetBox(this.layerDone, this.layerBox);
    this.layerBox = null;
    this.fineBox = null;
    this.strokeGold = false;
    this.hasGold = this.stepHadGold;
    this.stepOpen = false;
    this.stepBox = null;
    this.stepHadFineContent = null;
  }

  /** Puts an entry's contents on the sheet and returns the entry that would put back what was there. */
  private exchange(entry: UndoEntry): UndoEntry {
    const box: Box = { x0: entry.x, y0: entry.y, x1: entry.x + entry.w, y1: entry.y + entry.h };
    const invPatches: FinePatch[] = [];
    if (this.fine) {
      for (const p of entry.finePatches) {
        invPatches.push({ box: p.box, tex: this.snapshot(this.fine, p.box) });
      }
    }
    const curWetLeft = this.maxWetLeftIn(box);
    const inverse: UndoEntry = {
      ...entry,
      wet: this.snapshot(this.wet[this.cur], box),
      dry: this.snapshot(this.dry[this.cur], box),
      finePatches: invPatches,
      fineContent: this.fineContent ? { ...this.fineContent } : null,
      hasGold: this.hasGold,
      wetLeft: curWetLeft,
    };
    this.hasGold = entry.hasGold;
    for (let i = 0; i < 2; i++) {
      copyRect(this.gl, entry.wet, 0, 0, entry.w, entry.h, this.wet[i], entry.x, entry.y);
      copyRect(this.gl, entry.dry, 0, 0, entry.w, entry.h, this.dry[i], entry.x, entry.y);
    }
    if (this.fine) {
      for (const p of entry.finePatches) {
        const fb = p.box;
        copyRect(this.gl, p.tex, 0, 0, fb.x1 - fb.x0, fb.y1 - fb.y0, this.fine, fb.x0, fb.y0);
      }
    }
    this.fineContent = entry.fineContent ? { ...entry.fineContent } : null;
    this.markDirtyBoxes(box);
    disposeEntry(entry);
    // Wake simulation if the restored region held unsettled water when captured; otherwise retire it.
    if (entry.wetLeft > 0) this.markLive(box, this.simAge + entry.wetLeft);
    else this.retireTilesInside(box);
    return inverse;
  }

  /** Returns the tag of the step taken back. */
  undo(_now: number): number | null {
    this.closeStep();
    const entry = this.undoStack.pop();
    if (!entry) return null;
    const oldBytes = entryBytes(entry);
    const inverse = this.exchange(entry);
    this.undoBytes += entryBytes(inverse) - oldBytes;
    this.redoStack.push(inverse);
    return entry.tag;
  }

  /** Returns the tag of the step brought back. */
  redo(_now: number): number | null {
    const entry = this.redoStack.pop();
    if (!entry) return null;
    const oldBytes = entryBytes(entry);
    const inverse = this.exchange(entry);
    this.undoBytes += entryBytes(inverse) - oldBytes;
    this.undoStack.push(inverse);
    return entry.tag;
  }

  // MARK: Rubbing out

  /** Where the guide cells lie on this sheet, or null without guides. */
  guideLayout(): GuideLayout | null {
    if (this.guide.style === 'none' || this.width <= 0 || this.height <= 0 || !(this.pxPerCM > 0)) return null;
    return guideLayout(this.guide, this.width / this.pxPerCM, this.height / this.pxPerCM);
  }

  /** Sheet pixels of the guide cell under `point`, or null off the grid, in a gap or without guides. */
  guideCell(point: { x: number; y: number }): Box | null {
    const l = this.guideLayout();
    if (!l) return null;
    const W = this.width, H = this.height;
    const at = guideCellAt(l, point.x / W, point.y / H);
    if (!at) return null;
    const lx = (l.x + at.col * (l.cellW + l.gapW)) * W, ly = (l.y + at.row * (l.cellH + l.gapH)) * H;
    return { x0: Math.round(lx), y0: Math.round(ly), x1: Math.round(lx + l.cellW * W), y1: Math.round(ly + l.cellH * H) };
  }

  /**
   * Rubs out along the path from `a` to `b` (sheet pixels) and returns the area that changed.
   * Wants an undo step open; a whole drag of the rubber is one step.
   */
  erase(a: { x: number; y: number }, b: { x: number; y: number }, radius: number): Box | null {
    const box: Box = {
      x0: Math.max(0, Math.floor(Math.min(a.x, b.x) - radius - 1)),
      y0: Math.max(0, Math.floor(Math.min(a.y, b.y) - radius - 1)),
      x1: Math.min(this.width, Math.ceil(Math.max(a.x, b.x) + radius + 1)),
      y1: Math.min(this.height, Math.ceil(Math.max(a.y, b.y) + radius + 1)),
    };
    return this.wipe(box, (p, s) => {
      p.f4('uSeg', [a.x * s, a.y * s, b.x * s, b.y * s]).f4('uP', [radius * s, Math.max(1.2, Math.min(radius * 0.25, 2.5) * s), 0, 0]);
    });
  }

  /** Rubs out everything inside `box` (sheet pixels). */
  eraseBox(box: Box): Box | null {
    const b = { x0: Math.max(0, box.x0), y0: Math.max(0, box.y0), x1: Math.min(this.width, box.x1), y1: Math.min(this.height, box.y1) };
    return this.wipe(b, (p) => {
      p.f4('uSeg', [0, 0, 0, 0]).f4('uP', [0, 0, 1, 0]);
    });
  }

  private wipe(box: Box, uniforms: (p: Program, scale: number) => void): Box | null {
    if (this.wet.length === 0 || box.x1 <= box.x0 || box.y1 <= box.y0) return null;
    const gl = this.gl;
    const s = this.fineScale;
    const fb: Box = {
      x0: Math.max(0, Math.floor(box.x0 * s)),
      y0: Math.max(0, Math.floor(box.y0 * s)),
      x1: Math.min(this.fineWidth, Math.ceil(box.x1 * s)),
      y1: Math.min(this.fineHeight, Math.ceil(box.y1 * s)),
    };
    const fineHit = !!this.fine && fb.x1 > fb.x0 && fb.y1 > fb.y0;
    // Back up touched 128×128 detail tiles on first contact within the step: O(1) per tile for long drags, tiny for spot erases.
    if (this.stepOpen && fineHit) this.backupFineRegion(fb);
    gl.bindVertexArray(this.emptyVAO);
    gl.enable(gl.BLEND);
    gl.blendEquation(gl.FUNC_ADD);
    // What is there, times one minus the alpha drawn.
    gl.blendFuncSeparate(gl.ZERO, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE_MINUS_SRC_ALPHA);
    gl.enable(gl.SCISSOR_TEST);
    this.eraseP.use();
    uniforms(this.eraseP, 1);
    gl.scissor(box.x0, box.y0, box.x1 - box.x0, box.y1 - box.y0);
    for (const pair of this.pairs) {
      pair.bind();
      drawFullscreen(gl);
    }
    if (this.fine && fineHit) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.fine.fbo);
      gl.viewport(0, 0, this.fineWidth, this.fineHeight);
      gl.scissor(fb.x0, fb.y0, fb.x1 - fb.x0, fb.y1 - fb.y0);
      this.eraseFineP.use();
      uniforms(this.eraseFineP, s);
      drawFullscreen(gl);
    }
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE);
    const aligned = this.alignToTiles(box);
    this.markDirtyBoxes(aligned);
    if (this.stepOpen) {
      this.stepBox = union(this.stepBox, aligned);
    }
    return box;
  }

  // MARK: Per-frame work

  /** Starts a fresh stroke layer. */
  beginStroke() {
    this.strokeID++;
    if (!this.stepOpen) this.closeStep();
    this.clearTargetBox(this.layer, this.layerBox);
    this.clearTargetBox(this.layerDone, this.layerBox);
    this.layerBox = null;
  }

  private uploadStamps(list: StampList) {
    const gl = this.gl;
    const view = list.view;
    gl.bindVertexArray(this.stampVAO);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.stampBuffer);
    if (view.byteLength > this.stampCapBytes) {
      this.stampCapBytes = Math.max(4096, view.byteLength * 2);
      gl.bufferData(gl.ARRAY_BUFFER, this.stampCapBytes, gl.STREAM_DRAW);
    }
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, view);
  }

  private drawUploadedStamps(count: number) {
    this.gl.bindVertexArray(this.stampVAO);
    this.gl.drawArraysInstanced(this.gl.TRIANGLE_STRIP, 0, 4, count);
  }

  private dryingTimeFor(peakWater: number) {
    return Math.min(120, Math.max(0.18, Math.min(3, peakWater)) / Math.max(0.7 * this.evaporation, 0.007)) + 0.4;
  }

  /** `contact` are footprints of the moving brush (coverage), `seep` ink soaking out of a resting one. */
  applyStamps(contact: StampList, seep: StampList, min: [number, number], max: [number, number], _now: number) {
    if ((contact.count === 0 && seep.count === 0) || !this.layer || !this.layerDone || !this.paperTex) return;
    const gl = this.gl;
    const bx0 = Math.max(0, Math.floor(min[0]) - 12), by0 = Math.max(0, Math.floor(min[1]) - 12);
    const bx1 = Math.min(this.width, Math.floor(max[0]) + 13), by1 = Math.min(this.height, Math.floor(max[1]) + 13);
    if (bx1 <= bx0 || by1 <= by0) return;
    gl.disable(gl.SCISSOR_TEST);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE);

    if (contact.count > 0) {
      if (contact.hasGold) this.hasGold = this.strokeGold = true;
      // Upload contact stamps ONCE and reuse across both layer and fineStroke passes.
      this.uploadStamps(contact);
      gl.blendEquation(gl.MAX);
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.layer.fbo);
      gl.viewport(0, 0, this.width, this.height);
      this.stampLayer.use().f2('uSimSize', this.width, this.height).tex('uPaper', 0, this.paperTex.tex);
      this.drawUploadedStamps(contact.count);
      this.layerBox = union(this.layerBox, { x0: bx0, y0: by0, x1: bx1, y1: by1 });

      if (this.fineStroke) {
        gl.bindFramebuffer(gl.FRAMEBUFFER, this.fineStroke.fbo);
        gl.viewport(0, 0, this.fineWidth, this.fineHeight);
        this.stampFine
          .use()
          .f2('uSimSize', this.width, this.height)
          .f4('uA', [this.fineScale, this.fixedShare, this.width, this.height])
          .tex('uPaper', 0, this.paperTex.tex);
        this.drawUploadedStamps(contact.count);
        const pad = 12, s = this.fineScale;
        const fx0 = Math.max(0, Math.floor((min[0] - pad) * s)), fy0 = Math.max(0, Math.floor((min[1] - pad) * s));
        const fx1 = Math.min(this.fineWidth, Math.floor((max[0] + pad) * s) + 1), fy1 = Math.min(this.fineHeight, Math.floor((max[1] + pad) * s) + 1);
        if (fx1 > fx0 && fy1 > fy0) this.fineBox = union(this.fineBox, { x0: fx0, y0: fy0, x1: fx1, y1: fy1 });
      }
    }

    gl.blendEquation(gl.FUNC_ADD);
    this.pairs[this.cur].bind();
    if (contact.count > 0) {
      gl.enable(gl.SCISSOR_TEST);
      gl.scissor(bx0, by0, bx1 - bx0, by1 - by0);
      gl.bindVertexArray(this.emptyVAO);
      this.transfer
        .use()
        .f4('uA', [this.fineStroke ? 0 : this.fixedShare, 1 - this.fixedShare, 0, 0])
        .tex('uLayer', 0, this.layer.tex)
        .tex('uDone', 1, this.layerDone.tex);
      drawFullscreen(gl);
      gl.disable(gl.SCISSOR_TEST);
    }
    if (seep.count > 0) {
      this.uploadStamps(seep);
      this.stampSeep.use().f2('uSimSize', this.width, this.height).tex('uPaper', 0, this.paperTex.tex);
      this.drawUploadedStamps(seep.count);
    }
    gl.disable(gl.BLEND);

    if (contact.count > 0) copyRect(gl, this.layer, bx0, by0, bx1 - bx0, by1 - by0, this.layerDone, bx0, by0);

    let peakWater = 0.22;
    for (let i = 0; i < contact.count; i++) peakWater = Math.max(peakWater, contact.data[i * STAMP_FLOATS + 11]);
    if (seep.count > 0) peakWater = 3;

    // Water <= cap (0.28, e.g. gold ink or dry brush) has exC == 0 and moves 0 texels;
    // mobile water (> 0.28) moves <= 1 texel/step, so start tight and expand wavefronts on demand.
    const maxPad = peakWater <= 0.28 && seep.count === 0 ? 2 : 110;
    const maxBox = this.alignToTiles({
      x0: Math.max(0, Math.floor(min[0] - maxPad)),
      y0: Math.max(0, Math.floor(min[1] - maxPad)),
      x1: Math.min(this.width, Math.ceil(max[0] + maxPad)),
      y1: Math.min(this.height, Math.ceil(max[1] + maxPad)),
    });
    const initBox = this.alignToTiles({
      x0: Math.max(0, bx0 - 2),
      y0: Math.max(0, by0 - 2),
      x1: Math.min(this.width, bx1 + 2),
      y1: Math.min(this.height, by1 + 2),
    });
    if (maxBox.x1 <= maxBox.x0 || maxBox.y1 <= maxBox.y0) return;
    if (this.stepOpen) {
      this.stepBox = union(this.stepBox, maxBox);
    }
    const drying = this.dryingTimeFor(peakWater);
    this.markWet(initBox, drying);
    if (maxPad > 2 && (initBox.x0 > maxBox.x0 || initBox.y0 > maxBox.y0 || initBox.x1 < maxBox.x1 || initBox.y1 < maxBox.y1)) {
      const until = this.simAge + Math.min(this.dryingTimeFor(3), drying + 1.5);
      // Coalesce with overlapping recent wavefront if possible.
      const last = this.wavefronts[this.wavefronts.length - 1];
      if (last && Math.abs(last.until - until) < 0.5 && intersectBox(last.max, maxBox)) {
        last.cur = union(last.cur, initBox);
        last.max = union(last.max, maxBox);
        last.until = Math.max(last.until, until);
      } else {
        this.wavefronts.push({ cur: initBox, max: maxBox, until });
      }
    }
  }

  private runStep(settle: boolean, rects: Box[] | null) {
    const gl = this.gl;
    if (!this.paperTex) return;
    const absorb = this.paper.absorbency;
    const dt = this.stepDT;
    this.simStepIndex = (this.simStepIndex + 1) & 0xffff;
    this.pairs[1 - this.cur].bind();
    gl.disable(gl.BLEND);
    gl.bindVertexArray(this.emptyVAO);
    this.step
      .use()
      .f4('uA', [0.085 * Math.pow(absorb, 1.15), 0.8, 0.28, this.evaporation * dt])
      .f4('uB', [(0.2 + 1.4 * this.evaporation) * dt, settle ? 1 : 0, 3.0, this.simStepIndex])
      .tex('uWet', 0, this.wet[this.cur].tex)
      .tex('uDry', 1, this.dry[this.cur].tex)
      .tex('uPaper', 2, this.paperTex.tex);
    if (rects) {
      gl.enable(gl.SCISSOR_TEST);
      for (const b of rects) {
        gl.scissor(b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0);
        drawFullscreen(gl);
      }
      gl.disable(gl.SCISSOR_TEST);
    } else {
      gl.disable(gl.SCISSOR_TEST);
      drawFullscreen(gl);
    }
  }

  private expandWavefronts() {
    if (!this.wavefronts.length) return;
    const ts = this.tileSize;
    let keep = 0;
    for (let i = 0; i < this.wavefronts.length; i++) {
      const wf = this.wavefronts[i];
      if (this.simAge >= wf.until) continue;
      const next: Box = {
        x0: Math.max(wf.max.x0, wf.cur.x0 - ts),
        y0: Math.max(wf.max.y0, wf.cur.y0 - ts),
        x1: Math.min(wf.max.x1, wf.cur.x1 + ts),
        y1: Math.min(wf.max.y1, wf.cur.y1 + ts),
      };
      this.markLive(next, wf.until);
      wf.cur = next;
      if (next.x0 > wf.max.x0 || next.y0 > wf.max.y0 || next.x1 < wf.max.x1 || next.y1 < wf.max.y1) {
        this.wavefronts[keep++] = wf;
      }
    }
    this.wavefronts.length = keep;
  }

  private uploadActiveTiles(): number {
    const n = this.liveCount;
    if (n <= 0) return 0;
    if (n * 2 > this.tileOrigins.length) {
      let cap = this.tileOrigins.length;
      while (cap < n * 2) cap *= 2;
      this.tileOrigins = new Float32Array(cap);
    }
    const out = this.tileOrigins;
    const ts = this.tileSize, txCount = this.tilesX, total = this.tileUntil.length;
    let k = 0;
    for (let i = 0; i < total; i++) {
      if (this.tileUntil[i] > 0) {
        out[k++] = (i % txCount) * ts;
        out[k++] = Math.floor(i / txCount) * ts;
      }
    }
    const count = k >> 1;
    if (count === 0) return 0;
    const gl = this.gl;
    gl.bindBuffer(gl.ARRAY_BUFFER, this.tileBuffer);
    if (k > this.tileCapFloats) {
      this.tileCapFloats = Math.max(256, k * 2);
      gl.bufferData(gl.ARRAY_BUFFER, this.tileCapFloats * 4, gl.STREAM_DRAW);
    }
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, out.subarray(0, k));
    return count;
  }

  /** Advances capillary flow and drying by `dt` seconds of wall time. */
  simulate(dt: number, _now: number) {
    this.retiredRects = [];
    if (this.liveCount === 0) return;
    this.simClock += Math.min(Math.max(0, dt), 0.05);
    let steps = 0;
    while (this.simClock >= this.stepDT && steps < 8) {
      this.simClock -= this.stepDT;
      this.simAge += this.stepDT;
      steps++;
    }
    // Preserve sub-step fraction across 30fps jitter instead of zeroing up to 12.5% of sim time.
    if (steps === 8 && this.simClock > this.stepDT) this.simClock = this.stepDT;

    if (steps > 0 && this.paperTex) {
      // Water moves <= 1 texel/step, so a 32-px tile ring takes >= 32 steps to cross; expand every 24 steps.
      this.expandSteps += steps;
      while (this.expandSteps >= 24) {
        this.expandSteps -= 24;
        this.expandWavefronts();
      }
      const count = this.uploadActiveTiles();
      if (count > 0) {
        const gl = this.gl;
        const absorb = this.paper.absorbency;
        const sDT = this.stepDT;
        gl.disable(gl.BLEND);
        gl.disable(gl.SCISSOR_TEST);
        gl.bindVertexArray(this.tileVAO);
        this.tileStep
          .use()
          .f2('uSimSize', this.width, this.height)
          .f1('uTileSize', this.tileSize)
          .f4('uA', [0.085 * Math.pow(absorb, 1.15), 0.8, 0.28, this.evaporation * sDT])
          .tex('uPaper', 2, this.paperTex.tex);
        for (let s = 0; s < steps; s++) {
          this.simStepIndex = (this.simStepIndex + 1) & 0xffff;
          this.pairs[1 - this.cur].bind();
          this.tileStep
            .f4('uB', [(0.2 + 1.4 * this.evaporation) * sDT, 0, 3.0, this.simStepIndex])
            .tex('uWet', 0, this.wet[this.cur].tex)
            .tex('uDry', 1, this.dry[this.cur].tex);
          gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
          this.cur = 1 - this.cur;
        }
      }
    }

    const retired: Box[] = [];
    for (let ty = 0; ty < this.tilesY; ty++) {
      let tx = 0;
      while (tx < this.tilesX) {
        const i = ty * this.tilesX + tx;
        if (this.tileUntil[i] > 0 && this.simAge >= this.tileUntil[i]) {
          const start = tx;
          while (tx < this.tilesX) {
            const j = ty * this.tilesX + tx;
            if (!(this.tileUntil[j] > 0 && this.simAge >= this.tileUntil[j])) break;
            this.tileUntil[j] = 0;
            this.baseDirtyTiles[j] = true;
            this.liveCount--;
            tx++;
          }
          retired.push(this.tileRect(start, ty, tx));
        } else {
          tx++;
        }
      }
    }
    // Settle any residual dampness and sync both copies in dried tiles so they cannot flicker.
    if (retired.length > 0) {
      this.runStep(true, retired);
      for (const b of retired) {
        copyRect(this.gl, this.wet[1 - this.cur], b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0, this.wet[this.cur], b.x0, b.y0);
        copyRect(this.gl, this.dry[1 - this.cur], b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0, this.dry[this.cur], b.x0, b.y0);
      }
    }
    this.retiredRects = retired;
  }

  /**
   * Draws the sheet into the bound framebuffer, whose height is `viewH`. `rect` is the sheet in
   * that framebuffer's pixels with y running down; `scissors` (same space) limit what is redrawn.
   */
  composite(rect: [number, number, number, number], viewW: number, viewH: number, shadow: boolean, guides = true, scissors?: Box[], bare = false, copybook = true, straightBare = false) {
    const gl = this.gl;
    if (!this.paperTex || !this.fine || !this.fineStroke) return;
    const p = this.paper;
    const cb = copybook && this.copyTex && this.copybook && !this.copybook.hidden ? this.copybook : null;
    const gold = p.flecks > 0;
    const layout = this.guideLayout();
    gl.viewport(0, 0, viewW, viewH);
    if (straightBare) {
      gl.disable(gl.BLEND);
    } else {
      // Premultiplied over what is there: outside the sheet only its shadow shows.
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    }
    gl.bindVertexArray(this.emptyVAO);
    const sampleBounds = (b: Box | null): [number, number, number, number] => {
      if (!b) return [1, 1, -1, -1];
      const fw = Math.max(1, this.fineWidth), fh = Math.max(1, this.fineHeight);
      const dx = 1 / fw + 0.5 / Math.max(1, rect[2]), dy = 1 / fh + 0.5 / Math.max(1, rect[3]);
      return [b.x0 / fw - dx, b.y0 / fh - dy, b.x1 / fw + dx, b.y1 / fh + dy];
    };
    this.compositeP
      .use()
      .f4('uRect', rect)
      .f4('uTint', [p.tint.r, p.tint.g, p.tint.b, p.fiber])
      .f4('uGuide', [layout ? guideIndex(this.guide.style) : 0, layout?.rows ?? 1, layout?.cols ?? 1, 0])
      .f4('uGuideGrid', layout ? [layout.x, layout.y, layout.cellW, layout.cellH] : [0, 0, 1, 1])
      .f4('uGuideGap', layout ? [layout.gapW, layout.gapH, 0, 0] : [0, 0, 0, 0])
      .f4('uGuideColor', [p.guide.r, p.guide.g, p.guide.b, gold ? 0.75 : 0.55])
      .f4('uHover', this.hover)
      .f4('uMisc', [p.flecks, bare ? (straightBare ? 3 : 2) : shadow ? 1 : 0, this.width / Math.max(this.height, 1), guides ? 1 : 0])
      .f1('uViewH', viewH)
      .f4('uGold', [this.hasGold ? 1 : 0, this.width / (this.pxPerCM || 36), this.height / (this.pxPerCM || 36), 0])
      .f4('uFineBounds', sampleBounds(this.fineContent))
      .f4('uStrokeBounds', sampleBounds(this.fineBox))
      .tex('uWet', 0, this.wet[this.cur].tex)
      .tex('uDry', 1, this.dry[this.cur].tex)
      .tex('uPaperT', 2, this.paperTex.tex)
      .tex('uFine', 3, this.fine.tex)
      .tex('uStroke', 4, this.fineStroke.tex)
      .tex('uCopyT', 5, cb ? this.copyTex! : this.paperTex.tex)
      .f4('uCopy', cb ? [cb.cx, cb.cy, cb.width, cb.width * cb.aspect] : [0, 0, 1, 1])
      .f4('uCopy2', cb ? [Math.cos(cb.rotation), Math.sin(cb.rotation), cb.opacity, 0] : [1, 0, 0, 0])
      .tex('uDecorT', 6, this.decorTex ?? this.paperTex.tex)
      .f1('uDecorOn', this.decorTex ? 1 : 0);
    if (scissors) {
      gl.enable(gl.SCISSOR_TEST);
      for (const s of scissors) {
        gl.scissor(s.x0, viewH - s.y1, s.x1 - s.x0, s.y1 - s.y0);
        drawFullscreen(gl);
      }
      gl.disable(gl.SCISSOR_TEST);
    } else {
      gl.disable(gl.SCISSOR_TEST);
      drawFullscreen(gl);
    }
    gl.disable(gl.BLEND);
  }

  /**
   * Lays a picture of the sheet kept in `tex` (premultiplied, drawn by `composite` into a target
   * of its own) over the bound framebuffer, texel for pixel: its first texel at (`x`, `y`), in
   * the framebuffer's own pixels with y running up. The caller sets the scissor to where it lies.
   */
  blit(tex: WebGLTexture, x: number, y: number) {
    const gl = this.gl;
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.bindVertexArray(this.emptyVAO);
    this.blitP.use().f2('uOff', x, y).tex('uSrc', 0, tex);
    drawFullscreen(gl);
    gl.disable(gl.BLEND);
  }

  /**
   * Draws into `target`, a coarse grid laid over the sheet, how much ink covers each of its
   * texels inside `box` (grid texels): for whatever lies on the strokes (snow).
   */
  inkCover(target: Target, box: Box) {
    const gl = this.gl;
    if (!this.fine || !this.fineStroke || this.wet.length === 0) return;
    gl.bindFramebuffer(gl.FRAMEBUFFER, target.fbo);
    gl.viewport(0, 0, target.width, target.height);
    gl.disable(gl.BLEND);
    gl.enable(gl.SCISSOR_TEST);
    gl.scissor(box.x0, box.y0, box.x1 - box.x0, box.y1 - box.y0);
    gl.bindVertexArray(this.emptyVAO);
    this.senseP
      .use()
      .f2('uGrid', target.width, target.height)
      .tex('uWet', 0, this.wet[this.cur].tex)
      .tex('uDry', 1, this.dry[this.cur].tex)
      .tex('uFine', 2, this.fine.tex)
      .tex('uStroke', 3, this.fineStroke.tex);
    drawFullscreen(gl);
    gl.disable(gl.SCISSOR_TEST);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  }

  // MARK: Saving & loading

  private microYield(): Promise<void> {
    if (typeof MessageChannel !== 'undefined') {
      return new Promise((resolve) => {
        const ch = new MessageChannel();
        ch.port1.onmessage = () => resolve();
        ch.port2.postMessage(0);
      });
    }
    return new Promise((resolve) => setTimeout(resolve, 0));
  }

  /**
   * Reads a rectangle of `t` as RGBA16F without holding the page up: uses only spec-guaranteed
   * readPixels formats (`RGBA/HALF_FLOAT` when supported by the implementation, else `RGBA/FLOAT`
   * converted via `floatsToHalves`).
   */
  private async readHalves(t: Target, x: number, y: number, w: number, h: number): Promise<Uint16Array> {
    const gl = this.gl;
    if (readsHalves === null && !gl.isContextLost()) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, t.fbo);
      readsHalves =
        gl.getParameter(gl.IMPLEMENTATION_COLOR_READ_FORMAT) === gl.RGBA &&
        gl.getParameter(gl.IMPLEMENTATION_COLOR_READ_TYPE) === gl.HALF_FLOAT;
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    }
    const halves = !!readsHalves;
    const out = halves ? new Uint16Array(w * h * 4) : new Float32Array(w * h * 4);
    await this.readLater(t.fbo, x, y, w, h, gl.RGBA, halves ? gl.HALF_FLOAT : gl.FLOAT, out);
    return out instanceof Uint16Array ? out : floatsToHalves(out);
  }

  /** Fills `out` with a rectangle of `fbo` as it is now, once the GPU has got that far. */
  private async readLater(fbo: WebGLFramebuffer, x: number, y: number, w: number, h: number, format: number, type: number, out: ArrayBufferView) {
    const gl = this.gl;
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    const buffer = gl.createBuffer();
    if (!buffer) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      if (gl.isContextLost()) throw new Error('WebGL context lost');
      throw new Error('Failed to create readback buffer');
    }
    gl.bindBuffer(gl.PIXEL_PACK_BUFFER, buffer);
    gl.bufferData(gl.PIXEL_PACK_BUFFER, out.byteLength, gl.STREAM_READ);
    gl.readPixels(x, y, w, h, format, type, 0);
    gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    const sync = fence(gl);
    try {
      if (sync) {
        try {
          for (let tries = 0; tries < 2000; tries++) {
            if (gl.isContextLost()) break;
            const state = gl.clientWaitSync(sync, 0, 0);
            if (state !== gl.TIMEOUT_EXPIRED) break;
            if (tries < 6) await this.microYield();
            else await new Promise((resolve) => setTimeout(resolve, 4));
          }
        } finally {
          if (!gl.isContextLost()) gl.deleteSync(sync);
        }
      }
      if (gl.isContextLost()) throw new Error('WebGL context lost');
      gl.bindBuffer(gl.PIXEL_PACK_BUFFER, buffer);
      gl.getBufferSubData(gl.PIXEL_PACK_BUFFER, 0, out);
      gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
    } finally {
      if (!gl.isContextLost()) gl.deleteBuffer(buffer);
    }
  }

  /**
   * The whole ink layer with everything settled, as raw RGBA16F: the sheet as it is when this is
   * called, whatever is written while the answer is on its way. Does not disturb the live sheet.
   */
  inkData(): Promise<Uint16Array> | null {
    if (this.wet.length === 0) return null;
    if (!this.stepOpen) {
      // Gold takes the ink under it off as its stroke is folded in.
      this.closeStep();
    }
    const needsGoldCover = !!(this.stepOpen && this.fineBox && this.strokeGold && this.fineStroke);
    // Fast path: when the sheet is already completely dry and no open gold stroke needs covering,
    // `dry[cur]` already holds the exact settled ink — skip full-sheet settle + double copy!
    if (this.liveCount === 0 && !needsGoldCover) {
      return this.readHalves(this.dry[this.cur], 0, 0, this.width, this.height);
    }
    const wetBoxes = this.liveCount > 0 ? this.wetRects : [];
    let dirtyBoxes = wetBoxes;
    if (wetBoxes.length > 0) this.runStep(true, wetBoxes);
    if (needsGoldCover) {
      const gl = this.gl, fb = this.fineBox!, s = this.fineScale;
      const x0 = Math.max(0, Math.floor(fb.x0 / s)), y0 = Math.max(0, Math.floor(fb.y0 / s));
      const x1 = Math.min(this.width, Math.ceil(fb.x1 / s)), y1 = Math.min(this.height, Math.ceil(fb.y1 / s));
      if (x1 > x0 && y1 > y0) {
        gl.bindVertexArray(this.emptyVAO);
        gl.enable(gl.SCISSOR_TEST);
        gl.enable(gl.BLEND);
        gl.blendEquation(gl.FUNC_ADD);
        gl.blendFuncSeparate(gl.ZERO, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE);
        gl.scissor(x0, y0, x1 - x0, y1 - y0);
        this.cover.use().tex('uSrc', 0, this.fineStroke!.tex);
        this.pairs[1 - this.cur].bind();
        drawFullscreen(gl);
        gl.disable(gl.SCISSOR_TEST);
        gl.disable(gl.BLEND);
        gl.blendFunc(gl.ONE, gl.ONE);
        dirtyBoxes = [...wetBoxes, { x0, y0, x1, y1 }];
      }
    }
    const data = this.readHalves(this.dry[1 - this.cur], 0, 0, this.width, this.height);
    for (const b of dirtyBoxes) {
      const bw = b.x1 - b.x0, bh = b.y1 - b.y0;
      copyRect(this.gl, this.wet[this.cur], b.x0, b.y0, bw, bh, this.wet[1 - this.cur], b.x0, b.y0);
      copyRect(this.gl, this.dry[this.cur], b.x0, b.y0, bw, bh, this.dry[1 - this.cur], b.x0, b.y0);
    }
    return data;
  }

  loadInk(data: Uint16Array) {
    if (data.length !== this.width * this.height * 4) return;
    this.baseDirtyTiles.fill(true);
    this.tileUntil.fill(0);
    this.wavefronts = [];
    this.liveCount = 0;
    const gl = this.gl;
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    for (const t of this.wet) t.clear();
    for (const t of this.dry) {
      gl.bindTexture(gl.TEXTURE_2D, t.tex);
      gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, this.width, this.height, gl.RGBA, gl.HALF_FLOAT, data);
    }
  }

  /** The detail layer as it is now: a header (magic, full size, box) and RGBA16F inside the box that holds ink. */
  async fineData(): Promise<ArrayBuffer> {
    if (!this.stepOpen) this.closeStep();
    const box = this.fineBox ? union(this.fineContent, this.fineBox) : (this.fineContent ?? { x0: 0, y0: 0, x1: 0, y1: 0 });
    const w = box.x1 - box.x0, h = box.y1 - box.y0;
    const header = new Int32Array([FINE_MAGIC, this.fineWidth, this.fineHeight, box.x0, box.y0, w, h]);
    if (w <= 0 || h <= 0 || !this.fine) return header.buffer;
    let pixels: Uint16Array;
    if (this.stepOpen && this.fineBox && this.fineStroke) {
      // Allocate temp for ONLY the open stroke's `fineBox` (~<1MB) instead of the entire `box` (up to 64MB)!
      const gl = this.gl, fb = this.fineBox;
      const fw = fb.x1 - fb.x0, fh = fb.y1 - fb.y0;
      const temp = this.snapshot(this.fine, fb);
      gl.bindFramebuffer(gl.FRAMEBUFFER, temp.fbo);
      gl.viewport(-fb.x0, -fb.y0, this.fineWidth, this.fineHeight);
      gl.disable(gl.SCISSOR_TEST);
      gl.enable(gl.BLEND);
      gl.bindVertexArray(this.emptyVAO);
      if (this.strokeGold) {
        gl.blendEquation(gl.FUNC_ADD);
        gl.blendFuncSeparate(gl.ZERO, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE);
        this.coverFine.use().tex('uSrc', 0, this.fineStroke.tex);
        drawFullscreen(gl);
      }
      gl.blendEquation(gl.FUNC_ADD);
      gl.blendFunc(gl.ONE, gl.ONE);
      this.fold.use().tex('uSrc', 0, this.fineStroke.tex);
      drawFullscreen(gl);
      gl.disable(gl.BLEND);
      let patchPixels: Uint16Array;
      try {
        [pixels, patchPixels] = await Promise.all([
          this.readHalves(this.fine, box.x0, box.y0, w, h),
          this.readHalves(temp, 0, 0, fw, fh),
        ]);
      } finally {
        temp.dispose();
      }
      const ox = fb.x0 - box.x0, oy = fb.y0 - box.y0;
      for (let r = 0; r < fh; r++) {
        pixels.set(patchPixels.subarray(r * fw * 4, (r + 1) * fw * 4), ((oy + r) * w + ox) * 4);
      }
    } else {
      pixels = await this.readHalves(this.fine, box.x0, box.y0, w, h);
    }
    const out = new Uint8Array(header.byteLength + pixels.byteLength);
    out.set(new Uint8Array(header.buffer), 0);
    out.set(new Uint8Array(pixels.buffer), header.byteLength);
    return out.buffer;
  }

  loadFine(buffer: ArrayBuffer) {
    const headerBytes = 28;
    const max = maxTextureSize(this.gl);
    if (!this.fine || buffer.byteLength < headerBytes) return;
    const dv = new DataView(buffer, 0, headerBytes);
    const magic = dv.getInt32(0, true);
    const fullW = dv.getInt32(4, true), fullH = dv.getInt32(8, true);
    const x = dv.getInt32(12, true), y = dv.getInt32(16, true);
    const w = dv.getInt32(20, true), h = dv.getInt32(24, true);
    if (magic !== FINE_MAGIC || w <= 0 || h <= 0 || fullW <= 0 || fullH <= 0 || w > 16384 || h > 16384 || x < 0 || y < 0 || x + w > fullW || y + h > fullH) return;
    if (buffer.byteLength !== headerBytes + w * h * 8) return;
    const pixels = new Uint16Array(buffer, headerBytes);
    const gl = this.gl;
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    // Gold is a number below zero in alpha: as a half float, one with its sign bit set;
    // old files before gold hold positive alpha > 0.
    this.hasGold = false;
    let hasOldPositiveAlpha = false;
    for (let i = 3; i < pixels.length; i += 4) {
      const a = pixels[i];
      if (a > 0x8000) this.hasGold = true;
      else if (a > 0 && a < 0x8000) hasOldPositiveAlpha = true;
      if (this.hasGold && hasOldPositiveAlpha) break;
    }
    if (fullW === this.fineWidth && fullH === this.fineHeight) {
      gl.bindTexture(gl.TEXTURE_2D, this.fine.tex);
      gl.texSubImage2D(gl.TEXTURE_2D, 0, x, y, w, h, gl.RGBA, gl.HALF_FLOAT, pixels);
      this.fineContent = { x0: x, y0: y, x1: x + w, y1: y + h };
      if (hasOldPositiveAlpha) this.dropOldAlpha(this.fineContent);
      return;
    }
    if (w > max || h > max) return;
    // Saved at another resolution: rescale into this one's.
    const source = this.makeTarget(w, h);
    gl.bindTexture(gl.TEXTURE_2D, source.tex);
    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, w, h, gl.RGBA, gl.HALF_FLOAT, pixels);
    const sx = this.fineWidth / fullW, sy = this.fineHeight / fullH;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.fine.fbo);
    gl.viewport(Math.round(x * sx), Math.round(y * sy), Math.max(1, Math.round(w * sx)), Math.max(1, Math.round(h * sy)));
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.BLEND);
    gl.bindVertexArray(this.emptyVAO);
    this.copy.use().tex('uSrc', 0, source.tex);
    drawFullscreen(gl);
    source.dispose();
    this.fineContent = {
      x0: Math.max(0, Math.floor(x * sx)),
      y0: Math.max(0, Math.floor(y * sy)),
      x1: Math.min(this.fineWidth, Math.ceil((x + w) * sx)),
      y1: Math.min(this.fineHeight, Math.ceil((y + h) * sy)),
    };
    if (hasOldPositiveAlpha) this.dropOldAlpha(this.fineContent);
  }

  /** Files from before there was gold hold the strokes' cover, above zero, where gold now goes. */
  private dropOldAlpha(box?: Box) {
    if (!this.fine) return;
    const gl = this.gl;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.fine.fbo);
    gl.viewport(0, 0, this.fineWidth, this.fineHeight);
    if (box) {
      gl.enable(gl.SCISSOR_TEST);
      gl.scissor(box.x0, box.y0, box.x1 - box.x0, box.y1 - box.y0);
    } else {
      gl.disable(gl.SCISSOR_TEST);
    }
    gl.enable(gl.BLEND);
    gl.blendEquationSeparate(gl.FUNC_ADD, gl.MIN);
    gl.blendFunc(gl.ONE, gl.ONE);
    gl.bindVertexArray(this.emptyVAO);
    this.nothing.use();
    drawFullscreen(gl);
    gl.blendEquation(gl.FUNC_ADD);
    gl.disable(gl.BLEND);
    gl.disable(gl.SCISSOR_TEST);
  }

  /**
   * Renders the sheet (paper, guides and ink) to RGBA pixels, top row first. `bare` leaves the
   * paper out: ink (and guides, if asked for) on a transparent ground.
   */
  image(maxSide: number, guides = true, bare = false, copybook = true, over?: (w: number, h: number) => void): ImageData | null {
    const drawn = this.drawImage(maxSide, guides, bare, copybook, over);
    if (!drawn) return null;
    const { target, w, h, needsUnpremul } = drawn;
    const gl = this.gl;
    const px = new Uint8ClampedArray(w * h * 4);
    gl.bindFramebuffer(gl.FRAMEBUFFER, target.fbo);
    gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
    target.dispose();
    return this.imageFrom(px, w, h, needsUnpremul);
  }

  /** `image`, without holding the page up while the GPU gets to it: the sheet as it is at the call. */
  imageLater(maxSide: number, guides = true, bare = false, copybook = true, over?: (w: number, h: number) => void): Promise<ImageData> | null {
    const drawn = this.drawImage(maxSide, guides, bare, copybook, over);
    if (!drawn) return null;
    const { target, w, h, needsUnpremul } = drawn;
    const px = new Uint8ClampedArray(w * h * 4);
    const read = this.readLater(target.fbo, 0, 0, w, h, this.gl.RGBA, this.gl.UNSIGNED_BYTE, px);
    return read.then(
      () => {
        target.dispose();
        return this.imageFrom(px, w, h, needsUnpremul);
      },
      (err) => {
        target.dispose();
        throw err;
      },
    );
  }

  /** `over` draws on top of the sheet (premultiplied, into the bound target of the size it is given). */
  private drawImage(maxSide: number, guides: boolean, bare: boolean, copybook: boolean, over?: (w: number, h: number) => void) {
    if (this.wet.length === 0) return null;
    const gl = this.gl;
    const maxTex = maxTextureSize(gl);
    const scale = Math.min(1, Math.min(maxSide, maxTex) / Math.max(1, this.fineWidth, this.fineHeight));
    const w = Math.max(1, Math.round(this.fineWidth * scale)), h = Math.max(1, Math.round(this.fineHeight * scale));
    const target = this.makeTarget(w, h, this.fmt.rgba8);
    gl.bindFramebuffer(gl.FRAMEBUFFER, target.fbo);
    const savedHover = this.hover;
    this.hover = [0, 0, 0, 0];
    const straightBare = bare && !over;
    this.composite([0, 0, w, h], w, h, false, guides, undefined, bare, copybook, straightBare);
    this.hover = savedHover;
    if (over) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, target.fbo);
      gl.viewport(0, 0, w, h);
      over(w, h);
    }
    return { target, w, h, needsUnpremul: bare && !!over };
  }

  private imageFrom(px: Uint8ClampedArray, w: number, h: number, unpremul: boolean): ImageData {
    // GL rows come bottom first, and the composite put the sheet's top at the bottom row.
    const out = new ImageData(w, h);
    const row = w * 4;
    for (let y = 0; y < h; y++) out.data.set(px.subarray((h - 1 - y) * row, (h - y) * row), y * row);
    if (unpremul) {
      // Premultiplied out of GL, straight in ImageData.
      const d = out.data;
      for (let i = 0; i < d.length; i += 4) {
        const a = d[i + 3];
        if (a > 0 && a < 255) {
          const k = 255 / a;
          d[i] = d[i] * k;
          d[i + 1] = d[i + 1] * k;
          d[i + 2] = d[i + 2] * k;
        }
      }
    }
    return out;
  }

  dispose() {
    this.disposeSheet();
    this.setCopybookImage(null);
    this.setDecorImage(null);
    const gl = this.gl;
    gl.deleteBuffer(this.stampBuffer);
    gl.deleteBuffer(this.tileBuffer);
    gl.deleteBuffer(this.cornerBuffer);
    gl.deleteVertexArray(this.stampVAO);
    gl.deleteVertexArray(this.tileVAO);
    gl.deleteVertexArray(this.emptyVAO);
  }
}
