import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createServer } from 'vite';

const vite = await createServer({ server: { middlewareMode: true, hmr: false }, optimizeDeps: { noDiscovery: true } });
const { camera, upright, slerp, stripAngle, toward, turn } = await vite.ssrLoadModule('/src/desk/brushOrbit.ts').finally(() => vite.close());
const dot = (a, b) => a.reduce((sum, v, i) => sum + v * b[i], 0);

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
