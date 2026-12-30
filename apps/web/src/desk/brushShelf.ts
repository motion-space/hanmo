// Fit the row without changing the art. When it overflows, put the centre of
// the last brush just beyond the edge so the barrel, not just padding, is cut.
export function shelfLayout(width: number, height: number, count: number) {
  const gutter = Math.min(64, Math.max(24, width * 0.125));
  const natural = Math.max(72, height * 192 / 1024 + Math.min(36, Math.max(8, width * 0.032)));
  if (count <= 1 || natural * count + gutter * 2 <= width) return { step: natural, max: 0 };
  const step = Math.max(52, (width - gutter + height * 0.008) / (count - 0.5));
  return { step, max: step * count + gutter * 2 - width };
}

// The shelf is a free horizontal scroll, with no item snap. Because the desk is
// one canvas, native scrolling can't supply touch momentum here. Positions are in
// CSS pixels and velocities in pixels per millisecond, including at the edges.
export class BrushShelf {
  offset = 0;
  private max = -1;
  private velocity = 0;
  private drag?: { x: number; y: number; origin: number; caught: boolean; axis?: 'x' | 'y'; moved: boolean };
  private samples: { x: number; time: number }[] = [];
  private lastTime = 0;

  private limit(x: number) { return Math.max(0, Math.min(this.max, x)); }

  layout(max: number, initial: number) {
    if (max === this.max) return;
    const offset = this.max > 0 ? this.offset * max / this.max : initial;
    this.max = max;
    this.velocity = 0;
    this.drag = undefined;
    this.offset = this.limit(offset);
  }

  begin(x: number, y: number, time: number) {
    // Undo the half-distance rubber band before taking hold of a moving edge.
    const origin = 2 * this.offset - this.limit(this.offset);
    const caught = Math.abs(this.velocity) > 1;
    this.velocity = 0;
    this.drag = { x, y, origin, caught, moved: false };
    this.samples = [{ x, time }];
  }

  move(x: number, y: number, time: number) {
    const d = this.drag;
    if (!d) return;
    const dx = d.x - x, dy = d.y - y;
    if (Math.abs(dx) > 5 || Math.abs(dy) > 5) d.moved = true;
    if (!d.axis) {
      if (Math.abs(dx) > 10) d.axis = 'x';
      else if (Math.abs(dy) > 5) d.axis = 'y';
    }
    if (d.axis === 'y') return;
    const raw = d.origin + dx;
    this.offset = (this.limit(raw) + raw) / 2;
    this.samples.push({ x, time });
    if (this.samples.length > 3) this.samples.shift();
  }

  /** Ends a press. A cancelled gesture or a drag can never open a brush. */
  end(time: number, ratio: number, cancel = false) {
    const d = this.drag;
    if (!d) return false;
    this.drag = undefined;
    this.lastTime = time;
    if (cancel || d.axis === 'y') return false;
    const a = this.samples[0], b = this.samples[this.samples.length - 1];
    if (d.moved && time > a.time && this.offset === this.limit(this.offset)) {
      const v = (a.x - b.x) / (time - a.time);
      this.velocity = Math.max(-50, Math.min(50, v)) * ratio;
    }
    return !d.caught && !d.moved && Math.abs(d.x - b.x) < 2;
  }

  wheel(dx: number, dy: number, mac: boolean) {
    this.velocity = 0;
    // A Mac trackpad already supplies momentum. A mouse with only a vertical
    // wheel can still traverse the row. Give the outer edge the same resistance.
    const delta = mac && dx !== 0 ? dx : dx + dy;
    const next = this.offset + delta;
    this.offset = (this.limit(next) + next) / 2;
  }

  /** Advance once using the app's animation clock. True requests another frame. */
  step(time: number) {
    if (this.drag) return false;
    const dt = Math.max(0, time - this.lastTime);
    this.lastTime = time;
    const edge = this.limit(this.offset);
    if (this.offset !== edge) {
      // Exact solution of x'' + 50 x' + 550 x = 0. No integration drift at 120Hz.
      const d = this.offset - edge, v = this.velocity * 1000;
      const a = -25 + Math.sqrt(75), b = -25 - Math.sqrt(75);
      const p = (v - b * d) / (a - b);
      const u = p * Math.exp(a * dt / 1000), w = (d - p) * Math.exp(b * dt / 1000);
      this.offset = edge + u + w;
      this.velocity = (u * a + w * b) / 1000;
      if (Math.abs(u + w) > 0.01 || Math.abs(this.velocity) > 0.0001) return true;
      this.offset = edge;
      this.velocity = 0;
    }
    this.velocity *= Math.pow(0.96, dt * 60 / 1000);
    if (Math.abs(this.velocity) <= 0.01) return false;
    const next = this.offset + this.velocity * dt;
    this.offset = (this.limit(next) + next) / 2;
    if (next !== this.offset) this.velocity *= 0.5;
    return true;
  }
}
