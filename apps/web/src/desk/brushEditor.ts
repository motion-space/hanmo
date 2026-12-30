import { BRUSHES, type BrushKind } from '@hanmo/core';
import type { PEvent, UI } from '../gfx/ui';
import { alpha, SANS, SERIF, slider, type C, type Look } from '../gfx/widgets';
import { host } from '../host';
import { clearArea } from '../insets';
import { pickImage } from './panels';
import { reducedMotion } from './paperSwap';
import { type Finish, brushPicture, materials, loadFinish, normalizePhoto, original, saveFinish } from './brushFinish';
import { BrushModel } from './brushModel';
import { BrushShelf, shelfLayout } from './brushShelf';

const dark: C = [0.055, 0.055, 0.055, 1];
const light: C = [0.965, 0.965, 0.965, 1];
const control: C = [0.145, 0.145, 0.145, 1];
const look: Look = { ink: light, deskInk: light, deskShadow: false, night: true };
const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
const tabs = ['材质', '贴图', '视角'];
const camera = () => ({ yaw: -0.18, pitch: 0.52, zoom: 1 });

// A tiny, alpha-weighted colour sample when an image is chosen (or reopened).
// Transparent margins must not darken the tint.
function tone(source: HTMLCanvasElement): number[] | null {
  const sample = document.createElement('canvas');
  const side = sample.width = sample.height = 12;
  const ctx = sample.getContext('2d', { willReadFrequently: true })!;
  ctx.drawImage(source, 0, 0, side, side);
  const px = ctx.getImageData(0, 0, side, side).data;
  let r = 0, g = 0, b = 0, alpha = 0;
  for (let i = 0; i < px.length; i += 4) {
    const a = px[i + 3];
    r += px[i] * a / 255; g += px[i + 1] * a / 255; b += px[i + 2] * a / 255;
    alpha += a;
  }
  return alpha > 0 ? [r / alpha, g / alpha, b / alpha] : null;
}

function action(ui: UI, key: string, x: number, y: number, label: string, run: () => void, w = 44, primary = false) {
  const id = 'handle.' + key, area = { x: x - w / 2, y: y - 22, w, h: 44 };
  const down = ui.pressing(id);
  if (primary || down || ui.hover === id) ui.rect(id + '.bg', area, 22, { fill: alpha(light, primary ? (down ? 0.75 : 1) : down ? 0.16 : 0.08) });
  if (w === 44) ui.icon(id + '.icon', label, 22, x, y, primary ? dark : light);
  else ui.text(id + '.text', label, SANS(14, 500), x, y - 10, light, { align: 'center' });
  ui.region({ id, ...area, cursor: 'pointer', onClick: run });
}

function image(ui: UI, name: string) {
  const key = 'handle.' + name;
  const saved = ui.sprites.getExisting(key);
  if (saved) return saved;
  const source = ui.state(key, () => {
    const state = {
      image: null as ImageBitmap | null,
      closed: false,
      dispose() { this.closed = true; this.image?.close(); },
    };
    void host.asset.bitmap('BrushModels/' + name + '.png').then((img) => {
      if (state.closed) img?.close();
      else { state.image = img; ui.onInvalidate(); }
    }).catch((error) => console.warn('Missing brush picture', error));
    return state;
  });
  return source.image ? ui.sprites.image(key, source.image) : null;
}

/** Browsing only needs stills. The selected item keeps its place while it opens
 * and comes back. One draft and one mesh are alive at most. */
export class BrushEditor {
  private detail?: BrushDetail;
  private returning = false;
  private readonly shelf = new BrushShelf();
  private pointer?: number;

  private closing = false;
  private readonly initial: BrushKind;
  rest?: { x: number; y: number; length: number };
  hasPortrait = false;

  constructor(private kind: BrushKind, private ui: UI, private leave: () => void) {
    this.initial = kind;
  }

  reveal() {
    const goal = this.closing ? 0 : 1;
    const amount = reducedMotion() ? goal : this.ui.spring('handle.reveal', goal, { initial: 0, stiffness: 420, damping: 40 });
    if (!amount && this.closing) { this.leave(); return 0; }
    if (amount < 1) {
      this.hasPortrait = !!(brushPicture(this.initial.id)?.picture || image(this.ui, 'gallery-' + this.initial.id));
    }
    return amount;
  }

  cancel() {
    if (!this.detail) {
      this.closing = true;
      this.ui.onInvalidate();
    }
    else if (!this.detail.saving) {
      this.returning = true;
      this.ui.onInvalidate();
    }
  }

  dispose() {
    this.detail?.dispose();
    this.ui.forget('handle.');
  }

  build(reveal: number) {
    const ui = this.ui, area = clearArea(ui.width, ui.height);
    const cx = area.x + area.w / 2;
    const size = Math.min(0.64 * area.h, Math.max(100, area.h - 136));
    const { step, max } = shelfLayout(area.w, size, BRUSHES.length);
    const position = (kind: BrushKind) => step * (BRUSHES.indexOf(kind) + 0.5 - BRUSHES.length / 2);
    this.shelf.layout(max, this.kind.id === BRUSHES[BRUSHES.length - 1].id ? max : 0);
    if (!this.detail && this.shelf.step(ui.t * 1000)) ui.wantsFrame = true;
    const offset = max / 2 - this.shelf.offset;
    const t = this.detail?.ready && !this.returning ? 1 : 0;
    const spring = reducedMotion() ? t : ui.spring('handle.open', t, { stiffness: 300, damping: 35, initial: 0 });
    const open = this.detail?.pull ?? spring;
    if (this.detail?.pull !== undefined) ui.settle('handle.open', open);
    if (this.returning && !open) {
      this.detail?.dispose();
      this.detail = undefined;
      this.returning = false;
    }
    const shade = dark[0] * (1 - open);
    ui.rect('handle.bg', { x: 0, y: 0, w: ui.width, h: ui.height }, 0, { fill: [shade, shade, shade, reveal] });
    this.detail?.glow(open);
    const bottom = area.y + (area.h + size) / 2 - 24;
    const height = (kind: BrushKind) => size * (kind.id === 'xiaokai' ? 0.82 : kind.id === 'zhongkai' ? 0.92 : kind.id === 'dou' ? 0.79 : 1);
    // Every item and the space between them start the same drag. In particular
    // an initial press interrupts a fling even if the pointer never moves.
    const end = (p: PEvent, cancelled: boolean) => {
      if (p.e.pointerId !== this.pointer) return false;
      this.pointer = undefined;
      const ratio = p.e.pointerType === 'mouse' ? window.devicePixelRatio || 1 : 1;
      return this.shelf.end(p.e.timeStamp, ratio, cancelled);
    };
    const drag = {
      onDown: (p: PEvent) => {
        if (this.pointer !== undefined) return;
        this.pointer = p.e.pointerId;
        this.shelf.begin(p.x, p.y, p.e.timeStamp);
      },
      onMove: (p: PEvent) => {
        if (this.pointer === p.e.pointerId) this.shelf.move(p.x, p.y, p.e.timeStamp);
      },
      onUp: (p: PEvent) => end(p, false),
      onCancel: (p: PEvent) => end(p, true),
      onWheel: (e: WheelEvent) => this.shelf.wheel(e.deltaX, e.deltaY, navigator.platform.startsWith('Mac')),
    };
    if (!this.detail && reveal === 1) ui.region({ id: 'handle.scroll', ...area, cursor: max ? 'grab' : 'default', ...drag });
    let originHeight = height(this.kind);
    if (open < 1) for (const b of BRUSHES) {
      const id = 'handle.item.' + b.id;
      const selected = this.detail && b.id === this.kind.id;
      const x = cx + offset + position(b);
      const version = brushPicture(b.id);
      const sprite = version?.picture ? ui.sprites.image(id + '.' + version.version, version.picture.gallery) : image(ui, 'gallery-' + b.id);
      const hover = ui.spring(id + '.lift', !this.detail && ui.hover === id ? 1 : 0);
      const h = height(b) * (1 + 0.035 * hover), w = h * 192 / 1024;
      if (selected) originHeight = h;
      if (sprite && (!selected || !open)) {
        const start = b.id === this.initial.id && reveal < 1 && this.hasPortrait ? this.rest : undefined;
        if (start) {
          // Pivot at the tip, so the brush leaves the desk from the end the user can see.
          const length = start.length + (h - start.length) * reveal;
          const angle = (reveal - 1) * Math.PI / 2;
          const tx = start.x + (x - start.x) * reveal, ty = start.y + (bottom - h - start.y) * reveal;
          const width = length * 192 / 1024;
          ui.spriteIn(id, sprite, { x: tx - Math.sin(angle) * length / 2 - width / 2,
            y: ty + (Math.cos(angle) - 1) * length / 2, w: width, h: length }, { rotate: angle });
        } else {
          ui.spriteIn(id, sprite, { x: x - w / 2, y: bottom - h, w, h }, { opacity: reveal * (1 - open) });
        }
      }
      ui.text(id + '.name', b.name, SERIF(15, 500), x, bottom + 12, alpha(light, b.id === this.kind.id ? 1 : 0.65 + 0.35 * hover), { align: 'center', opacity: reveal * (1 - open) });
      if (!this.detail && reveal === 1) ui.region({
        id, x: x - step / 2, y: bottom - h - 12, w: step, h: h + 60, cursor: 'pointer',
        ...drag,
        onUp: (p) => {
          if (!end(p, false) || p.moved || this.detail) return;
          this.kind = b;
          this.detail = new BrushDetail(ui, b, () => this.cancel());
        },
      });
    }
    if (this.detail) this.detail.build(open, cx + offset + position(this.kind), bottom, originHeight, this.returning);
    else if (reveal < 1) {
      ui.region({ id: 'handle.enter', x: 0, y: 0, w: ui.width, h: ui.height, onWheel: () => true });
    } else {
      action(ui, 'close', area.x + 34, area.y + 34, 'close', () => this.cancel());
      ui.text('handle.title', '毛笔', SERIF(18, 600), cx, area.y + 22, light, { align: 'center' });
    }
  }
}

class BrushDetail {
  private model?: BrushModel;
  private finish = original();
  private photo: HTMLCanvasElement | null = null;
  private tint: number[] | null = null;
  private view = camera();
  private destination?: ReturnType<typeof camera>;
  private tab = 0;
  private reading = true;
  private dirty = false;
  private changed = -Infinity;
  private initial?: { finish: Finish; photo: HTMLCanvasElement | null };
  private placing = false;
  private lastTap?: PEvent;
  ready = false;
  saving = false;
  private closed = false;
  private message = '';
  private preview?: { tex: WebGLTexture; id: number; sig: string };
  private points = new Map<number, PEvent>();
  private edge?: number;
  pull?: number;
  private releasePicker?: () => void;

  constructor(private ui: UI, private kind: BrushKind, private back: () => void) {
    void this.open();
  }

  glow(open: number) {
    const ui = this.ui, { r, g, b } = this.kind.handle;
    const hues = { original: [r, g, b], rosewood: [0.78, 0.32, 0.15], jade: [0.38, 0.79, 0.65],
      lacquer: [0.32, 0.25, 0.17], silver: [0.71, 0.76, 0.82] };
    const color = this.tint ?? hues[this.finish.material];
    const rgb = reducedMotion() ? color : color.map((v, i) => ui.spring('handle.tint.' + i, v, { stiffness: 580, damping: 46 }));
    const shade = (weight: number): C => [rgb[0], rgb[1], rgb[2], weight * open];
    // Join the stops on a device pixel, with no seam between the two gradients.
    const w = ui.width, top = ui.height * 0.24, mid = Math.round(ui.height * 0.55 * ui.gfx.dpr) / ui.gfx.dpr;
    ui.rect('handle.glow.top', { x: 0, y: top, w, h: mid - top }, 0, { fill: shade(0), fill2: shade(0.045) });
    ui.rect('handle.glow.bottom', { x: 0, y: mid, w, h: ui.height - mid }, 0, { fill: shade(0.045), fill2: shade(0.21) });
  }

  private changeFinish() {
    if (!this.model || reducedMotion()) return;
    this.changed = this.ui.t;
    this.model.beginBlend(this.finish);
  }

  private setPhoto(image: HTMLCanvasElement | null) {
    if (this.ready) this.changeFinish();
    const color = image ? tone(image) : null;
    this.model!.photo(image);
    this.photo = image;
    this.tint = color;
    this.preview = undefined;
  }

  private async open() {
    try {
      const model = await BrushModel.open(this.ui.gfx.gl, this.kind.id);
      if (this.closed) { model.dispose(); return; }
      this.model = model;
      const { finish, photo } = await loadFinish(this.kind.id);
      if (this.closed) return;
      if (photo) this.setPhoto(photo);
      this.finish = finish;
      this.initial = { finish: { ...finish }, photo };
    } catch (error) {
      console.warn('Brush not loaded', error);
      this.message = this.model ? '贴图读取失败，请重新选图' : '毛笔未能载入，请重新打开';
    } finally {
      this.ready = !!this.model;
      this.reading = false;
      if (!this.closed) this.ui.onInvalidate();
    }
  }

  dispose() {
    this.closed = true;
    this.releasePicker?.();
    this.model?.dispose();
    this.points.clear();
  }

  private async replace(file: File) {
    if (this.closed || this.reading || this.saving) return;
    this.reading = true;
    this.message = '';
    this.ui.onInvalidate();
    try {
      const image = await normalizePhoto(file);
      if (this.closed) return;
      this.setPhoto(image);
      this.dirty = true;
      this.placing = false;
      this.finish = { ...original(), material: this.finish.material };
    } catch {
      this.message = '这张图片读不出来，换一张试试。';
    } finally {
      this.reading = false;
      if (!this.closed) this.ui.onInvalidate();
    }
  }

  private async save() {
    if (!this.model || this.saving || this.reading || this.closed) return;
    // A glance, including a failed read, must not overwrite the previous record.
    if (!this.dirty) { this.back(); return; }
    this.saving = true;
    this.message = '';
    this.points.clear();
    try {
      const picture = this.photo || this.finish.material !== 'original' ? this.model.picture(this.finish) : null;
      await saveFinish(this.kind.id, this.finish, this.photo, picture);
      this.dirty = false;
      this.saving = false;
      if (!this.closed) this.back();
    } catch {
      this.message = '没能保存，请检查设备的存储空间';
      this.saving = false;
      if (!this.closed) this.ui.onInvalidate();
    }
  }

  // Inspection never changes the saved finish. A second finger always zooms the
  // camera around its own centre; texture scale and offsets live in the photo tab.
  private move(p: PEvent, lower: number) {
    const prev = this.points.get(p.e.pointerId);
    if (!prev) return;
    this.points.set(p.e.pointerId, p);
    const other = [...this.points.values()].find((q) => q !== p);
    if (other) {
      this.lastTap = undefined;
      const distance = (a: PEvent) => Math.hypot(a.x - other.x, a.y - other.y);
      this.view.zoom = clamp(this.view.zoom * distance(p) / Math.max(1, distance(prev)), lower, 2);
    } else {
      const yaw = this.view.yaw + (p.x - prev.x) / 84;
      this.view.yaw = Math.atan2(Math.sin(yaw), Math.cos(yaw));
      this.view.pitch = clamp(this.view.pitch + (p.y - prev.y) / 125, -Math.PI / 2, Math.PI / 2);
    }
  }

  private changeView(lower: number) {
    this.aim((this.destination ?? this.view).zoom <= lower ? camera() : { yaw: 0, pitch: 0, zoom: lower });
  }

  private aim(goal: ReturnType<typeof camera>) {
    if (reducedMotion()) { this.view = goal; return; }
    this.destination = goal;
    for (const axis of ['zoom', 'pitch', 'yaw'] as const) {
      this.ui.settle('handle.camera.' + axis, this.view[axis]);
    }
  }

  private stepCamera() {
    const goal = this.destination;
    if (!goal) return;
    let moving = false;
    for (const axis of ['zoom', 'pitch', 'yaw'] as const) {
      const key = 'handle.camera.' + axis;
      const target = goal[axis];
      const now = this.ui.spring(key, target, {initial: this.view[axis], stiffness: 490, damping: 43});
      this.view[axis] = now;
      if (now !== target) moving = true;
    }
    if (!moving) this.destination = undefined;
  }

  build(open: number, x: number, bottom: number, h: number, returning: boolean) {
    const ui = this.ui;
    const W = ui.width, H = ui.height, area = clearArea(W, H);
    const cx = area.x + area.w / 2, top = area.y + 34, cy = area.y + area.h - 40;
    const busy = this.reading || this.saving || !this.model;
    const usable = Math.max(0.12, (area.h - 196) / H);
    const lower = this.model?.minimum(usable) ?? 0.2;
    if (returning && this.dirty && this.initial && this.model) {
      if (this.initial.photo !== this.photo) this.setPhoto(this.initial.photo);
      else this.changeFinish();
      this.finish = this.initial.finish;
      this.dirty = false;
    }
    if (this.model && open > 0 && W > 0 && H > 0) {
      if (!returning) this.stepCamera();
      this.view.zoom = clamp(this.view.zoom, lower, 2);
      const width = Math.min(W, Math.ceil(H * 0.27));
      const pixels = Math.max(1, Math.round(width * ui.gfx.dpr)), lines = Math.max(1, Math.round(H * ui.gfx.dpr));
      const pose = {
        ...this.view, usable, shelf: { height: h / H, progress: open },
        center: ((bottom - h / 2) * (1 - open) + (area.y + area.h / 2 - 38) * open) / H,
      };
      const f = this.finish;
      const t = reducedMotion() ? 1 : clamp((ui.t - this.changed) / 0.19, 0, 1);
      const blend = t * t * (3 - 2 * t);
      if (blend < 1) ui.wantsFrame = true;
      const sig = [pixels, lines, blend, usable, pose.center, open, h, this.view.zoom, this.view.yaw, this.view.pitch, f.zoom, f.shift, f.material].join('|');
      if (this.preview?.sig !== sig) {
        try {
          const tex = this.model.draw(f, pose, pixels, lines, blend);
          this.preview = { tex, id: ui.gfx.retexture(tex), sig };
        } catch (error) {
          console.warn('Brush renderer unavailable', error);
          this.model.dispose();
          this.model = undefined;
          this.message = '毛笔未能显示，请重新打开';
          this.ui.onInvalidate();
          return;
        }
      }
      const rect = { x: x + (cx - x) * open - width / 2, y: 0, w: width, h: H };
      ui.op({ kind: 'texture', key: 'handle.mesh', rect, tex: this.preview.tex, texID: this.preview.id, style: {} });
      const end = (p: PEvent, cancelled = false) => {
        this.points.delete(p.e.pointerId);
        if (p.e.pointerId !== this.edge) return;
        const goBack = !cancelled && (this.pull ?? 1) < 0.55;
        this.edge = undefined;
        this.pull = undefined;
        if (goBack) this.back();
      };
      if (!busy && !returning) ui.region({
        id: 'handle.rotate', x: 0, y: 0, w: W, h: H, cursor: this.points.size ? 'grabbing' : 'grab',
        onDown: (p) => {
          this.destination = undefined;
          if (this.points.size || this.edge !== undefined) {
            this.edge = undefined;
            this.pull = undefined;
          } else if (!reducedMotion() && p.e.pointerType === 'touch' && p.x < 24) {
            this.edge = p.e.pointerId;
          }
          if (this.points.size < 2) this.points.set(p.e.pointerId, p);
        },
        onMove: (p) => {
          if (this.edge === p.e.pointerId) {
            this.pull = clamp(1 - (p.x - p.startX) / Math.max(1, Math.min(W * 0.72, 360)), 0.001, 1);
            this.points.set(p.e.pointerId, p);
          } else this.move(p, lower);
        },
        onUp: end, onCancel: (p) => end(p, true),
        onClick: (p) => {
          const prev = this.lastTap;
          if (prev && p.e.timeStamp - prev.e.timeStamp <= 300 && Math.hypot(p.x - prev.x, p.y - prev.y) < 18) {
            this.changeView(lower);
            this.lastTap = undefined;
          } else this.lastTap = p;
        },
        onWheel: (e) => { this.destination = undefined; this.view.zoom = clamp(this.view.zoom * Math.exp(-e.deltaY * 0.002), lower, 2); },
      });
    }
    // The model never fades. The controls have their own shorter entrance.
    ui.pushFx({ opacity: this.ready ? clamp(open * 1.5 - 0.35, 0, 1) : 1 });
    ui.text('handle.name', this.kind.name, SERIF(18, 600), cx, top - 12, light, { align: 'center' });
    if (!this.saving) action(ui, 'cancel', area.x + 34, top, 'back', this.back);
    if (this.message || busy) {
      const text = this.message || (this.saving ? '正在保存…' : '正在读取…');
      const w = Math.min(area.w - 16, ui.sprites.measure(text, SANS(14)).width + 32);
      ui.rect('handle.note.bg', { x: cx - w / 2, y: cy - 132, w, h: 36 }, 18, { fill: control });
      ui.text('handle.note', text, SANS(14), cx, cy - 124, light, { align: 'center', maxWidth: w - 16 });
    }
    if (!busy) {
      action(ui, 'save', area.x + area.w - 34, top, 'check', () => void this.save(), 44, true);
      this.tools(cx, cy + (1 - open) * 30, Math.min(312, area.w - 24), lower);
    }
    ui.popFx();
    if (returning || (this.ready && open < 0.35)) ui.region({ id: 'handle.transition', ...area });
  }

  private tools(cx: number, cy: number, width: number, lower: number) {
    const ui = this.ui, row = cy - 60, x = cx - width / 2;
    ui.region({ id: 'handle.controls', x, y: row - 26, w: width, h: 108, onWheel: () => true });
    ui.rect('handle.tabs', { x, y: cy - 26, w: width, h: 52 }, 26, { fill: control });
    const step = (width - 8) / tabs.length;
    const at = reducedMotion() ? this.tab : ui.spring('handle.active', this.tab, { stiffness: 640, damping: 46 });
    ui.rect('handle.focus', { x: x + 4 + at * step, y: cy - 22, w: step, h: 44 }, 22, { fill: alpha(light, 0.16) });
    tabs.forEach((name, i) => {
      const id = 'handle.tab.' + i, left = x + 4 + step * i;
      ui.text(id, name, SANS(15, i === this.tab ? 600 : 400), left + step / 2, cy - 10,
        alpha(light, i === this.tab || ui.hover === id ? 1 : 0.62), { align: 'center' });
      ui.region({ id, x: left, y: cy - 22, w: step, h: 44, cursor: 'pointer', onClick: () => { this.tab = i; } });
    });
    const f = this.finish;
    const bar = this.tab === 0 ? 252 : width;
    ui.rect('handle.bar', { x: cx - bar / 2, y: row - 26, w: bar, h: 52 }, 26, { fill: control, stroke: alpha(light, 0.09), strokeWidth: 0.5 });
    if (this.tab === 0) {
      materials.forEach((material, i) => {
        const id = 'handle.color.' + i, here = cx + (i - 2) * 48;
        const swatch = image(ui, 'swatch-' + (material === 'original' ? this.kind.id : material));
        if (material === f.material) ui.rect(id + '.selected', { x: here - 19, y: row - 19, w: 38, h: 38 }, 19, { stroke: light, strokeWidth: 1.5 });
        const r = ui.pressing(id) ? 13 : ui.hover === id ? 16 : 15;
        if (swatch) ui.spriteIn(id, swatch, { x: here - r, y: row - r, w: 2 * r, h: 2 * r }, { radius: r });
        ui.region({ id, x: here - 22, y: row - 22, w: 44, h: 44, cursor: 'pointer', onClick: () => {
          if (material !== f.material) { this.changeFinish(); this.dirty = true; f.material = material; this.message = ''; }
        } });
      });
    } else if (this.tab === 1) {
      const pick = () => {
        this.points.clear();
        this.releasePicker = pickImage((file) => void this.replace(file));
      };
      if (!this.photo) {
        action(ui, 'photo', cx, row, '选择图片', pick, width);
        return;
      }
      action(ui, 'photo', x + 23, row, 'copybook', pick);
      action(ui, 'remove', x + width - 23, row, 'trash', () => {
        this.setPhoto(null);
        this.dirty = true;
        this.finish = { ...original(), material: f.material };
        this.message = '';
      });
      const placing = this.placing;
      action(ui, 'offset', x + 73, row, placing ? '位置' : '大小', () => { this.placing = !placing; }, 56);
      // Give each control its own capture. A second finger can switch modes
      // while the first is still dragging, or before the next display frame.
      slider(ui, placing ? 'handle.shift' : 'handle.size', { x: x + 106, y: row - 14, w: width - 156, left: '', right: '', look,
        min: placing ? -1 : 0.5, max: placing ? 1 : 4, value: placing ? f.shift : f.zoom,
        onChange: (v) => {
          if (placing !== this.placing) return;
          if (placing) f.shift = v; else f.zoom = v;
          this.dirty = true;
        } });
    } else {
      action(ui, 'whole', x + 36, row, Math.round(this.view.zoom * 100) + '%', () => this.changeView(lower), 56);
      slider(ui, 'handle.zoom', { x: x + 70, y: row - 14, w: width - 132, left: '', right: '', look,
        min: lower, max: 2, value: this.view.zoom, onChange: (v) => { this.destination = undefined; this.view.zoom = v; } });
      action(ui, 'reset', x + width - 30, row, 'restore', () => this.aim(camera()));
    }
  }
}
