import { describe, expect, it } from 'vitest';
import { BrushState } from './brush';
import { simulationSize } from './models';
import { STAMP_FLOATS, StrokeEngine, type BrushSample } from './stroke';

const sample = (x: number, y: number, time: number, force = 0.4): BrushSample => ({
  position: [x, y],
  force,
  altitude: 1.1,
  azimuth: [0.6, 0.8],
  time,
  isPencil: true,
});

describe('StrokeEngine', () => {
  it('lays footprints along a stroke and drains the brush', () => {
    const brush = new BrushState();
    brush.load = 0.7;
    const engine = new StrokeEngine(brush);
    engine.begin(sample(100, 100, 0));
    for (let i = 1; i <= 30; i++) engine.move(sample(100 + i * 10, 100, i / 60));
    engine.end();
    const batch = engine.takeStamps();
    expect(batch.contact.count).toBeGreaterThan(30);
    expect(batch.contact.view.length).toBe(batch.contact.count * STAMP_FLOATS);
    expect(batch.max[0]).toBeGreaterThan(350);
    expect(brush.load).toBeLessThan(0.7);
    // Lists are handed over and fresh ones used next.
    expect(engine.takeStamps().contact.count).toBe(0);
  });

  it('uses the ink up as fast as the brush wears, and not at all when locked', () => {
    const left = (wear: number) => {
      const brush = new BrushState();
      brush.load = 0.7;
      brush.wear = wear;
      const engine = new StrokeEngine(brush);
      engine.begin(sample(100, 100, 0));
      for (let i = 1; i <= 30; i++) engine.move(sample(100 + i * 10, 100, i / 60));
      engine.end();
      return brush.load;
    };
    expect(left(0)).toBe(0.7);
    expect(left(0.25)).toBeGreaterThan(left(1));
  });

  it('leaves nothing with a dry brush', () => {
    const brush = new BrushState();
    const engine = new StrokeEngine(brush);
    engine.begin(sample(0, 0, 0));
    engine.move(sample(50, 0, 0.1));
    expect(engine.takeStamps().contact.count).toBe(0);
  });

  it('tapers to a point when lifting in motion with stabiliser on', () => {
    const brush = new BrushState();
    brush.load = 0.8;
    brush.stabilizer = 0.45;
    const engine = new StrokeEngine(brush);
    engine.begin(sample(50, 100, 0, 0.6));
    for (let i = 1; i <= 20; i++) engine.move(sample(50 + i * 12, 100, i / 120, 0.6));
    engine.end();
    const { contact } = engine.takeStamps();
    const midR = contact.data[Math.floor(contact.count / 2) * STAMP_FLOATS + 5];
    const endR = contact.data[(contact.count - 1) * STAMP_FLOATS + 5];
    expect(endR).toBeLessThan(midR * 0.45);
  });

  it('includes wet-edge feather inside reported stamp bounds', () => {
    const brush = new BrushState();
    brush.load = 1.0;
    const engine = new StrokeEngine(brush);
    engine.begin(sample(100, 100, 0, 0.5));
    const batch = engine.takeStamps();
    const rootR = batch.contact.data[5];
    const feather = batch.contact.data[16];
    expect(feather).toBeGreaterThan(2);
    expect(100 - batch.min[0]).toBeGreaterThanOrEqual(rootR + 3 + feather);
  });

  it('does not double-count distance when accelerating out of a 240Hz micro-step drag', () => {
    const brush = new BrushState();
    brush.load = 0.8;
    brush.stabilizer = 0;
    const engine = new StrokeEngine(brush);
    engine.begin(sample(100, 100, 0, 0.5));
    let x = 100;
    let t = 0;
    for (let i = 0; i < 16; i++) {
      x += 0.1;
      t += 1 / 240;
      engine.move(sample(x, 100, t, 0.5));
    }
    x += 2.0;
    t += 1 / 240;
    engine.move(sample(x, 100, t, 0.5));
    const rootMoved = engine.pose!.root[0] - 100;
    const batch = engine.takeStamps();
    const recordedDist = batch.contact.data[(batch.contact.count - 1) * STAMP_FLOATS + 7];
    expect(recordedDist).toBeCloseTo(rootMoved, 2);
  });
});

describe('StrokeEngine speed while the hand keeps moving', () => {
  it('is not worn down by the frame tick, so a fast stroke is as dry with it as without', () => {
    const dryness = (ticking: boolean) => {
      const brush = new BrushState();
      brush.load = 0.3;
      brush.stabilizer = 0;
      const engine = new StrokeEngine(brush);
      engine.begin(sample(50, 100, 0, 0.6));
      for (let i = 1; i <= 40; i++) {
        engine.move(sample(50 + i * 12, 100, i / 120, 0.6));
        if (ticking) engine.tick(1 / 120, i / 120);
      }
      const { contact } = engine.takeStamps();
      return contact.data[(contact.count - 1) * STAMP_FLOATS + 6];
    };
    expect(dryness(true)).toBeCloseTo(dryness(false), 3);
  });
});

describe('StrokeEngine without a force sensor', () => {
  const touch = (x: number, time: number): BrushSample => ({ position: [x, 100], force: 0, altitude: Math.PI / 2, azimuth: [0, 0], time, isPencil: false });
  const start = () => {
    const brush = new BrushState();
    brush.load = 0.7;
    const engine = new StrokeEngine(brush);
    engine.begin(touch(100, 0));
    return engine;
  };

  it('presses the brush in while it is held still', () => {
    const engine = start();
    let t = 0;
    for (let i = 0; i < 18; i++) engine.tick(1 / 60, (t += 1 / 60));
    const early = engine.pose!;
    for (let i = 0; i < 90; i++) engine.tick(1 / 60, (t += 1 / 60));
    const late = engine.pose!;
    expect(early.press).toBeLessThan(0.75);
    expect(late.press).toBeGreaterThan(0.95);
    expect(late.width).toBeGreaterThan(early.width * 1.3);
  });

  it('keeps the weight through a slow drag and loses it to a fast one', () => {
    const run = (cmPerSecond: number) => {
      const engine = start();
      let t = 0;
      for (let i = 0; i < 120; i++) engine.tick(1 / 60, (t += 1 / 60));
      let x = 100;
      for (let i = 0; i < 60; i++) engine.move(touch((x += (cmPerSecond * engine.pxPerCM) / 120), (t += 1 / 120)));
      return engine.pose!.press;
    };
    expect(run(3)).toBeGreaterThan(0.9);
    expect(run(40)).toBeLessThan(0.45);
  });
});

describe('StrokeEngine with a pen that has no force sensor', () => {
  /** A pen whose force never changes: written by speed and lingering, as a finger is, but it still leans. */
  const pen = (x: number, time: number, altitude: number, azimuth: [number, number] = [0.6, 0.8]): BrushSample => ({
    position: [x, 100], force: 1, altitude, azimuth, time, isPencil: false,
  });
  const held = (altitude: number, seconds: number) => {
    const brush = new BrushState();
    brush.load = 0.7;
    const engine = new StrokeEngine(brush);
    engine.begin(pen(100, 0, altitude));
    let t = 0;
    for (let i = 0; i < seconds * 60; i++) engine.tick(1 / 60, (t += 1 / 60));
    return engine.pose!;
  };

  it('presses in by lingering, whatever force it reports', () => {
    expect(held(1.3, 0.3).press).toBeLessThan(0.75);
    expect(held(1.3, 1.8).press).toBeGreaterThan(0.95);
  });

  it('still widens when laid over', () => {
    expect(held(0.3, 1.8).width).toBeGreaterThan(held(1.3, 1.8).width * 1.3);
  });

  it('ramps entry water on touch-down instead of flooding frame 0', () => {
    const brush = new BrushState();
    brush.load = 0.8;
    const engine = new StrokeEngine(brush);
    engine.begin(pen(100, 0, 1.2));
    const firstWater = engine.takeStamps().contact.data[11];
    let t = 0;
    for (let i = 0; i < 20; i++) engine.tick(1 / 60, (t += 1 / 60));
    const later = engine.takeStamps().contact;
    const laterWater = later.data[(later.count - 1) * STAMP_FLOATS + 11];
    expect(firstWater).toBeLessThan(laterWater * 0.5);
  });

  it('catches up stabilizer lag on lift without leaving a gap', () => {
    const brush = new BrushState();
    brush.load = 0.7;
    brush.stabilizer = 0.9;
    const engine = new StrokeEngine(brush);
    engine.begin(pen(100, 0, 1.2));
    let t = 0;
    let x = 100;
    for (let i = 0; i < 30; i++) engine.move(pen((x += 6), (t += 1 / 120), 1.2));
    const beforeEndX = engine.pose!.root[0];
    expect(x - beforeEndX).toBeGreaterThan(15);
    engine.end();
    const { contact } = engine.takeStamps();
    let maxX = -Infinity;
    for (let i = 0; i < contact.count; i++) maxX = Math.max(maxX, contact.data[i * STAMP_FLOATS + 2]);
    expect(maxX).toBeGreaterThanOrEqual(x - 2);
  });

  it('does not snap to finger lean when held briefly upright mid-stroke', () => {
    const brush = new BrushState();
    brush.load = 0.7;
    const engine = new StrokeEngine(brush);
    engine.begin(pen(100, 0, 1.2, [0.6, 0.8]));
    let t = 0;
    for (let i = 0; i < 20; i++) engine.move(pen(100 + i * 2, (t += 1 / 120), 1.2, [0.6, 0.8]));
    // Briefly upright: azimuth drops to zero while pausing.
    for (let i = 0; i < 30; i++) engine.move(pen(140, (t += 1 / 120), Math.PI / 2, [0, 0]));
    const penTipY = engine.pose!.tip[1];

    const fingerBrush = new BrushState();
    fingerBrush.load = 0.7;
    const fingerEngine = new StrokeEngine(fingerBrush);
    fingerEngine.begin(pen(100, 0, Math.PI / 2, [0, 0]));
    t = 0;
    for (let i = 0; i < 20; i++) fingerEngine.move(pen(100 + i * 2, (t += 1 / 120), Math.PI / 2, [0, 0]));
    for (let i = 0; i < 30; i++) fingerEngine.move(pen(140, (t += 1 / 120), Math.PI / 2, [0, 0]));
    const fingerTipY = fingerEngine.pose!.tip[1];

    // Finger drifts upward-left (tip.y < 100); upright pen stays on the stroke line (tip.y == 100).
    expect(fingerTipY).toBeLessThan(95);
    expect(Math.abs(penTipY - 100)).toBeLessThan(1);
  });
});

describe('StrokeEngine lifting off without a force sensor', () => {
  const touch = (x: number, time: number): BrushSample => ({ position: [x, 100], force: 0, altitude: Math.PI / 2, azimuth: [0, 0], time, isPencil: false });
  /** Writes a line to the right at 15 cm/s, waits `hold` seconds, lifts, and returns the widths laid along it. */
  const widths = (hold: number) => {
    const brush = new BrushState();
    brush.load = 0.7;
    const engine = new StrokeEngine(brush);
    engine.begin(touch(100, 0));
    let t = 0;
    let x = 100;
    for (let i = 0; i < 60; i++) engine.move(touch((x += (15 * engine.pxPerCM) / 120), (t += 1 / 120)));
    for (let held = 0; held < hold; held += 1 / 60) engine.tick(1 / 60, (t += 1 / 60));
    engine.end();
    const { contact } = engine.takeStamps();
    const out: { x: number; w: number }[] = [];
    for (let i = 0; i < contact.count; i++) out.push({ x: contact.data[i * STAMP_FLOATS + 2], w: contact.data[i * STAMP_FLOATS + 5] * 2 });
    return out.sort((a, b) => a.x - b.x);
  };
  const body = (w: { w: number }[]) => w[Math.floor(w.length / 2)].w;

  it('begins at a point', () => {
    const w = widths(0);
    expect(w[0].w).toBeLessThan(body(w) * 0.3);
  });

  it('thins to a point when the brush leaves in motion', () => {
    const w = widths(0);
    expect(w[w.length - 1].w).toBeLessThan(body(w) * 0.2);
    // …and ends where the hand left.
    expect(w[w.length - 1].x).toBeGreaterThan(100 + 0.5 * 15 * 36 - 3);
  });

  it('leaves a full end when the hand stops first', () => {
    const w = widths(0.4);
    expect(w[w.length - 1].w).toBeGreaterThan(body(w) * 0.9);
  });
});

describe('hair tracks', () => {
  /** The footprints of a stroke along `path`, as the shader reads their hairs. */
  const tracks = (path: (i: number) => [number, number], over: Partial<BrushSample> = {}, steps = 60) => {
    const brush = new BrushState();
    brush.load = 0.12;
    brush.stabilizer = 0;
    const engine = new StrokeEngine(brush);
    const at = (i: number) => ({ ...sample(...path(i), i / 240, 0.5), ...over });
    engine.begin(at(0), 0.5);
    for (let i = 1; i <= steps; i++) engine.move(at(i));
    const { contact } = engine.takeStamps();
    return Array.from({ length: contact.count }, (_, i) => {
      const s = contact.data.subarray(i * STAMP_FLOATS, (i + 1) * STAMP_FLOATS);
      return { root: [s[2], s[3]], tuft: Math.atan2(s[3] - s[1], s[2] - s[0]), width: 2 * s[5], dir: [s[14], s[15]], bend: s[19] };
    });
  };
  const right = (i: number): [number, number] => [100 + i * 3, 100];

  it.each([1.3, 0.95, 0.85, 0.5])('run straight along a straight stroke, held at %s rad', (altitude) => {
    const t = tracks(right, { altitude, azimuth: [0, 1] }).slice(1);
    for (const s of t) {
      expect(s.dir[0]).toBeGreaterThan(0.9999);
      expect(Math.abs(s.bend)).toBeLessThan(1e-5);
    }
    // Laid over, the tuft does lie across the stroke.
    if (altitude === 0.5) expect(t.some((s) => Math.abs(s.tuft) > 0.7)).toBe(true);
  });

  it('run straight under a finger too', () => {
    for (const s of tracks(right, { isPencil: false, azimuth: [0, 0] }).slice(1)) expect(s.dir[0]).toBeGreaterThan(0.9999);
  });

  it('are arcs about the centre of a round stroke, the same for every footprint', () => {
    const R = 120;
    const round = (i: number): [number, number] => [300 + R * Math.cos(i * 0.025), 300 + R * Math.sin(i * 0.025)];
    // Once the circle is under way: each footprint's tracks turn about the same place.
    const t = tracks(round, { altitude: 0.85 }, 200);
    for (const s of t.slice(Math.floor(t.length / 2))) {
      expect(s.root[0] - s.dir[1] / s.bend).toBeCloseTo(300, -0.5);
      expect(s.root[1] + s.dir[0] / s.bend).toBeCloseTo(300, -0.5);
    }
  });

  it('start afresh when the brush doubles back', () => {
    const back = (i: number): [number, number] => [i < 60 ? 100 + i * 3 : 280 - (i - 60) * 3, 100];
    for (const s of tracks(back, {}, 120).slice(1)) {
      expect(Math.abs(s.dir[0])).toBeGreaterThan(0.99);
      expect(Number.isFinite(s.bend)).toBe(true);
    }
  });
});

describe('BrushState', () => {
  it('dips up to full and scrapes back to the floor', () => {
    const b = new BrushState();
    for (let i = 0; i < 100; i++) b.dip(1 / 60, 0.5);
    expect(b.load).toBeCloseTo(1);
    for (let i = 0; i < 50; i++) b.scrape(0.2, 0.5);
    expect(b.load).toBeGreaterThanOrEqual(0.45);
    expect(b.load).toBeLessThan(0.5);
  });
});

describe('simulationSize', () => {
  it('matches the iPad budget by default', () => {
    expect(simulationSize(46, 34)).toEqual({ width: 1840, height: 1360, pxPerCM: 40 });
  });
});
