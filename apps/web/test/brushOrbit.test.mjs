import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { createServer } from 'vite';

const vite = await createServer({ server: { middlewareMode: true, hmr: false }, optimizeDeps: { noDiscovery: true } });
const { aboveFold, camera, upright, slerp, stripAngle, toward, turn } = await vite.ssrLoadModule('/src/desk/brushOrbit.ts').finally(() => vite.close());
const dot = (a, b) => a.reduce((sum, v, i) => sum + v * b[i], 0);

test('the projected point and cap stay centred above the fold through a reset and free rotation', () => {
  for (const name of ['xiaokai', 'zhongkai', 'dakai', 'dou']) {
    const mesh = readFileSync(new URL('../../../design/desk-tools/BrushModels/' + name + '.brush', import.meta.url));
    const length = mesh.readFloatLE(12), tip = mesh.readFloatLE(32), radius = mesh.readFloatLE(36);
    const half = (length - tip) / 2;
    for (const [w, h] of [[669, 453], [560, 307], [396, 372]]) {
      const width = (w - 32) / h, height = (h - 76) / h;
      const home = camera(Math.atan2(width, height)).rotation;
      assert.ok(Math.abs(stripAngle(home) + Math.atan2(width, height)) < 1e-8);
      for (let i = 0; i <= 120; i++) {
        const t = i / 120;
        const q = i <= 60 ? slerp(upright, home, t * 2) : turn(home, i * 17, i * 29, i * 0.13);
        const [x, y, z, w] = q;
        const perspective = Math.min(1, t * 2) * 0.72 / length;
        const { shift, limit } = aboveFold(q, half, radius, perspective, height, width);
        const project = d => limit * d / (1 - 2 * (x * z - w * y) * d * perspective);
        const cap = project(half - shift), point = project(-half - shift);
        assert.ok(Math.abs(point + cap) < 1e-7);
        assert.ok(cap > 0 && Math.abs((1 - 2 * (y * y + z * z)) * cap) < height / 2);
        assert.ok(Math.abs(2 * (x * y + w * z) * cap) < width / 2);
      }
    }
  }
});

test('turn through the tip, roll on screen and continue past a full revolution', () => {
  const inverted = turn(upright, 0, Math.PI * 100);
  assert.ok(Math.abs(Math.abs(stripAngle(inverted)) - Math.PI) < 1e-8);
  const horizontal = turn(upright, 0, 0, Math.PI / 2);
  assert.ok(Math.abs(stripAngle(horizontal) - Math.PI / 2) < 1e-8);
  assert.ok(Math.abs(dot(turn(inverted, 0, Math.PI * 100), upright)) > 1 - 1e-8);
  assert.ok(Math.abs(dot(slerp(horizontal, horizontal.map(v => -v), 0.5), horizontal)) > 1 - 1e-8);
});

test('reset follows the short arc, takes the same time and can be interrupted', () => {
  let q = upright;
  for (let i = 0; i < 400; i++) q = turn(q, 10, 4, 0.02);
  const start = { rotation: q, zoom: 0.51 }, home = camera();
  for (const hz of [60, 120, 240]) {
    let last = start;
    for (let n = 1; n <= Math.ceil(0.42 * hz); n++) {
      const view = toward(start, home, n / (0.42 * hz));
      assert.ok(Math.abs(Math.hypot(...view.rotation) - 1) < 1e-8);
      assert.ok(Math.abs(dot(view.rotation, last.rotation)) > 0.99);
      assert.ok(view.zoom >= last.zoom && view.zoom <= 1);
      last = view;
    }
    assert.deepEqual(last, home);
  }
  const middle = toward(start, home, 0.49);
  assert.deepEqual(toward(middle, home, 0), middle);
  assert.ok(Math.abs(dot(turn(middle.rotation, 0, 1), middle.rotation)) > 0.9999);
});
