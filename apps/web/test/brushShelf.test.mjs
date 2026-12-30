import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createServer } from 'vite';

// Exercise the actual canvas scroll implementation on a virtual display clock.
const vite = await createServer({ server: { middlewareMode: true, hmr: false }, optimizeDeps: { noDiscovery: true } });
const { brushLayout, brushDetail } = await vite.ssrLoadModule('/src/desk/brushLayout.ts');
const { BrushShelf, shelfLayout } = await vite.ssrLoadModule('/src/desk/brushShelf.ts').finally(() => vite.close());

test('the cover and the inner screen respect both host bars and safe areas, including off-centre folds', () => {
  const cover = { x: 0, y: 0, w: 466, h: 678 };
  assert.deepEqual(brushLayout({ ...cover, w: 414 }, { ...cover, w: 430, h: 658 }),
    { preview: { x: 0, y: 0, w: 414, h: 658 } });
  const wide = { x: 0, y: 0, w: 951, h: 669 };
  const narrow = { ...wide, w: 418 };
  assert.deepEqual(brushLayout(narrow, wide, { x: 453, y: 0, w: 44, h: 669 }), { preview: narrow });
  const book = brushLayout({ ...wide, w: 905 }, wide, { x: 453, y: 0, w: 44, h: 669 });
  assert.deepEqual(book.preview, { x: 0, y: 0, w: 453, h: 669 });
  assert.deepEqual(book.controls, { x: 497, y: 0, w: 408, h: 669 });
  const tall = { x: 0, y: 0, w: 669, h: 951 };
  const upright = brushLayout(tall, { ...tall, y: 56, h: 875 }, { x: 0, y: 440, w: 669, h: 36 });
  assert.deepEqual(upright.preview, { x: 0, y: 56, w: 669, h: 380 });
  assert.deepEqual(upright.controls, { x: 0, y: 480, w: 669, h: 451 });
  assert.deepEqual(brushLayout(cover, cover, { x: 406, y: 0, w: 44, h: 678 }),
    { preview: { ...cover, w: 406 } });
});

test('a short landscape window uses a side panel for detail without splitting the shelf', () => {
  const wide = { x: 12, y: 0, w: 896, h: 669 };
  const shelf = brushLayout(wide, wide);
  assert.equal(shelf.controls, undefined);
  const detail = brushDetail(shelf.preview);
  assert.equal(detail.controls.w, wide.w * 0.36);
  assert.equal(detail.controls.x, detail.preview.x + detail.preview.w);
  assert.equal(detail.controls.x + detail.controls.w, wide.x + wide.w);
  assert.equal(brushDetail({ ...wide, h: 820 }).controls, undefined);
});

test('opening and closing the display keeps the last brush in reach', () => {
  const shelf = new BrushShelf();
  shelf.layout(110, 110);
  shelf.layout(70, 0);
  assert.equal(shelf.offset, 70);
  shelf.layout(0, 0);
  assert.equal(shelf.offset, 0);
  shelf.layout(120, 120);
  assert.equal(shelf.offset, 120);
});

test('a narrow shelf cuts into the last brush, and a wide one fits without scrolling', () => {
  for (const [width, height] of [[320, 364], [390, 540], [430, 596]]) {
    const { step, max } = shelfLayout(width, height, 4);
    const last = (width + max) / 2 + 1.5 * step;
    assert.ok(last > width && last - width < height * 0.02);
    assert.ok(last - step + height * 192 / 2048 < width);
    assert.ok(last - max + height * 192 / 2048 < width);
  }
  assert.equal(shelfLayout(920, 525, 4).max, 0);
});

test('fling uses the last two intervals, unrounded device scale and a time-based decay', () => {
  for (const hz of [60, 120, 240]) {
    const shelf = new BrushShelf();
    shelf.layout(8000, 1700);
    shelf.begin(100, 0, 0);
    shelf.move(55, 0, 10);
    shelf.move(45, 3, 20);
    shelf.move(35, 6, 30);
    assert.equal(shelf.end(30, 2), false);
    assert.equal(shelf.offset, 1765);
    const dt = 1000 / hz;
    let expected = shelf.offset;
    for (let i = 1; i <= hz * 3; i++) {
      const speed = 2 * Math.pow(0.96, i * 60 / hz);
      const moving = speed > 0.01;
      if (moving) expected += dt * speed;
      assert.equal(shelf.step(30 + i * dt), moving);
      assert.ok(Math.abs(shelf.offset - expected) < 1e-6);
    }
  }
});

test('either edge gives half the distance and can be taken up again during its return', () => {
  for (const [edge, sign] of [[0, 1], [120, -1]]) {
    const shelf = new BrushShelf();
    shelf.layout(120, edge);
    shelf.begin(120, 10, 0);
    shelf.move(120 + sign * 40, 10, 7);
    assert.equal(shelf.offset, edge - sign * 20);
    assert.equal(shelf.end(7, 1), false);
    shelf.step(7 + 1000 / 60);
    const partial = shelf.offset;
    assert.ok(Math.abs(partial - edge + sign * 18.8351600562) < 1e-6);
    shelf.begin(50, 10, 27);
    shelf.move(50, 10, 28);
    assert.equal(shelf.offset, partial);
    shelf.move(50 + sign * 16, 10, 35);
    assert.equal(shelf.offset, partial - sign * 8);
    shelf.end(41, 1);
    assert.equal(shelf.step(1041), false);
    assert.equal(shelf.offset, edge);
  }
});

test('wheel axes, short taps, axis locking and cancellation', () => {
  const shelf = new BrushShelf();
  shelf.layout(120, 0);
  shelf.wheel(11, 13, false);
  assert.equal(shelf.offset, 24);
  shelf.wheel(17, 13, true);
  assert.equal(shelf.offset, 41);
  shelf.wheel(0, 17, true);
  assert.equal(shelf.offset, 58);
  shelf.begin(0, 0, 0);
  shelf.move(1, 1, 10);
  assert.ok(shelf.end(15, 1));
  shelf.begin(0, 0, 0);
  shelf.move(4, 1, 10);
  assert.ok(!shelf.end(15, 1));
  assert.ok(!shelf.step(20));
  shelf.begin(0, 0, 0);
  shelf.move(6, 1, 10);
  assert.ok(!shelf.end(15, 1));
  const previous = shelf.offset;
  shelf.begin(0, 0, 0);
  shelf.move(0, 9, 10);
  shelf.move(27, 10, 20);
  assert.equal(shelf.offset, previous);
  assert.ok(!shelf.end(20, 1));
  shelf.begin(0, 0, 0);
  shelf.move(11, 0, 10);
  shelf.move(21, 50, 20);
  assert.equal(shelf.offset, previous - 21);
  assert.ok(!shelf.end(22, 1, true));
  assert.ok(!shelf.step(33));
});

test('a tap catches a fast-moving shelf before it can open a brush', () => {
  const shelf = new BrushShelf();
  shelf.layout(800, 0);
  shelf.begin(40, 0, 0);
  shelf.move(10, 0, 10);
  shelf.end(10, 1);
  assert.ok(shelf.step(20));
  const at = shelf.offset;
  shelf.begin(50, 0, 21);
  assert.ok(!shelf.end(22, 1));
  assert.ok(!shelf.step(40));
  assert.equal(shelf.offset, at);
});
