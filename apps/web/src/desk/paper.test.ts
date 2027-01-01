import { BrushState, InkRecorder, PAPERS, type InkRecording } from '@hanmo/core';
import type { GL } from '@hanmo/render';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { PaperScene } from './paper';

function makePaperMockGL(coverPixels?: (x: number, y: number, w: number, h: number) => Uint8Array) {
  let nextId = 1;
  let lastRect = { x: 0, y: 0, w: 0, h: 0 };
  const stats = { readPixels: 0, readPixelsBytes: 0, compositeCalls: 0 };
  const gl = {
    VERTEX_SHADER: 0x8b31,
    FRAGMENT_SHADER: 0x8b30,
    LINK_STATUS: 0x8b82,
    COMPILE_STATUS: 0x8b81,
    ARRAY_BUFFER: 0x8892,
    DYNAMIC_DRAW: 0x88e8,
    STATIC_DRAW: 0x88e4,
    STREAM_DRAW: 0x88e0,
    STREAM_READ: 0x88e1,
    FLOAT: 0x1406,
    TEXTURE_2D: 0x0de1,
    TEXTURE0: 0x84c0,
    R8: 0x8229,
    RGBA8: 0x8058,
    RGBA16F: 0x881a,
    RG16F: 0x822f,
    R16F: 0x822d,
    RGBA: 0x1908,
    RG: 0x8227,
    RED: 0x1903,
    HALF_FLOAT: 0x140b,
    UNSIGNED_BYTE: 0x1401,
    TEXTURE_MIN_FILTER: 0x2801,
    TEXTURE_MAG_FILTER: 0x2800,
    TEXTURE_WRAP_S: 0x2802,
    TEXTURE_WRAP_T: 0x2803,
    LINEAR: 0x2601,
    NEAREST: 0x2600,
    CLAMP_TO_EDGE: 0x812f,
    FRAMEBUFFER: 0x8d40,
    READ_FRAMEBUFFER: 0x8ca8,
    DRAW_FRAMEBUFFER: 0x8ca9,
    COLOR_ATTACHMENT0: 0x8ce0,
    COLOR_ATTACHMENT1: 0x8ce1,
    FRAMEBUFFER_COMPLETE: 0x8cd5,
    COLOR_BUFFER_BIT: 0x4000,
    PIXEL_PACK_BUFFER: 0x88eb,
    UNPACK_ALIGNMENT: 0x0cf5,
    UNPACK_ROW_LENGTH: 0x0cf2,
    UNPACK_SKIP_PIXELS: 0x0cf4,
    UNPACK_SKIP_ROWS: 0x0cf3,
    SYNC_GPU_COMMANDS_COMPLETE: 0x9117,
    ALREADY_SIGNALED: 0x911a,
    TIMEOUT_EXPIRED: 0x911b,
    WAIT_FAILED: 0x911d,
    MAX_TEXTURE_SIZE: 0x0d33,
    BLEND: 0x0be2,
    SCISSOR_TEST: 0x0c11,
    ZERO: 0,
    ONE: 1,
    ONE_MINUS_SRC_ALPHA: 0x0303,
    FUNC_ADD: 0x8006,
    MAX: 0x8008,
    MIN: 0x8007,
    TRIANGLES: 4,
    TRIANGLE_STRIP: 5,
    isContextLost: () => false,
    getParameter: (p: number) => (p === 0x0d33 ? 4096 : 0),
    createShader: () => ({ id: nextId++ }),
    shaderSource: () => {},
    compileShader: () => {},
    getShaderParameter: () => true,
    deleteShader: () => {},
    createProgram: () => ({ id: nextId++ }),
    attachShader: () => {},
    linkProgram: () => {},
    isProgram: () => true,
    getProgramParameter: () => true,
    deleteProgram: () => {},
    getUniformLocation: (_p: unknown, name: string) => ({ name }),
    useProgram: () => {},
    uniform1i: () => {},
    uniform1f: () => {},
    uniform2f: () => {},
    uniform3f: () => {},
    uniform4f: () => {},
    activeTexture: () => {},
    createVertexArray: () => ({ id: nextId++ }),
    deleteVertexArray: () => {},
    bindVertexArray: () => {},
    enableVertexAttribArray: () => {},
    vertexAttribPointer: () => {},
    vertexAttribDivisor: () => {},
    createBuffer: () => ({ id: nextId++ }),
    deleteBuffer: () => {},
    bindBuffer: () => {},
    bufferData: () => {},
    bufferSubData: () => {},
    createTexture: () => ({ id: nextId++ }),
    deleteTexture: () => {},
    bindTexture: () => {},
    texStorage2D: () => {},
    texParameteri: () => {},
    texSubImage2D: () => {},
    pixelStorei: () => {},
    createFramebuffer: () => ({ id: nextId++ }),
    deleteFramebuffer: () => {},
    bindFramebuffer: () => {},
    framebufferTexture2D: () => {},
    drawBuffers: () => {},
    checkFramebufferStatus: () => 0x8cd5,
    blitFramebuffer: () => {},
    viewport: () => {},
    enable: () => {},
    disable: () => {},
    blendFunc: () => {},
    blendFuncSeparate: () => {},
    blendEquation: () => {},
    blendEquationSeparate: () => {},
    scissor: () => {},
    clearColor: () => {},
    clear: () => {},
    drawArrays: () => {},
    drawArraysInstanced: () => {},
    readPixels: (x: number, y: number, w: number, h: number) => {
      stats.readPixels++;
      stats.readPixelsBytes += w * h * 4;
      lastRect = { x, y, w, h };
    },
    getBufferSubData: (_target: number, _off: number, dst: Uint8Array) => {
      if (coverPixels) dst.set(coverPixels(lastRect.x, lastRect.y, lastRect.w, lastRect.h));
      else dst.fill(0);
    },
    fenceSync: () => ({ id: nextId++ }),
    clientWaitSync: () => 0x911a,
    deleteSync: () => {},
    flush: () => {},
  };
  return { gl: gl as unknown as GL, stats };
}

function makeRecording(width: number, height: number, opts: { fromBlank?: boolean; withClear?: boolean } = {}): InkRecording {
  const rec = new InkRecorder();
  const brush = new BrushState();
  brush.load = 0.85;
  rec.reset(width, height, null, true);
  rec.beginStroke(brush, PAPERS[0], 0.3, 0.42, {
    position: [width * 0.25, height * 0.3],
    force: 0.6,
    altitude: 1.2,
    azimuth: [0.3, 0.4],
    time: 0,
    isPencil: true,
  });
  rec.add({ position: [width * 0.5, height * 0.3], force: 0.6, altitude: 1.2, azimuth: [0.3, 0.4], time: 0.15, isPencil: true });
  rec.add({ position: [width * 0.75, height * 0.3], force: 0.6, altitude: 1.2, azimuth: [0.3, 0.4], time: 0.3, isPencil: true });
  rec.finish();
  const out = rec.recording;
  if (opts.withClear) {
    out.ops.push({ kind: 'clear', at: out.ops[0].at + 0.6 });
  }
  if (opts.fromBlank === false) out.fromBlank = false;
  return out;
}

describe('PaperScene replay snow lifecycle', () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('enables snow during replay, avoids opening full-sheet composite redraws, freezes on pause, and resets on restart', () => {
    let fakeNow = 1000;
    vi.spyOn(performance, 'now').mockImplementation(() => fakeNow);
    const tick = (ms = 16.6667) => {
      fakeNow += ms;
    };
    let hasInk = false;
    const { gl, stats } = makePaperMockGL((x, y, w, h) => {
      const out = new Uint8Array(w * h * 4);
      if (!hasInk) return out;
      for (let r = 0; r < h; r++) {
        for (let c = 0; c < w; c++) {
          const gy = y + r, gx = x + c;
          if (gy >= 180 && gy < 200 && gx >= 80 && gx < 300) out[(r * w + c) * 4] = 220;
        }
      }
      return out;
    });

    const scene = new PaperScene(gl, new BrushState());
    scene.dpr = 2;
    scene.setArea({ x: 0, y: 64, w: 900, h: 700 });
    scene.setSnow(0.442, 0);
    scene.layOut(46, 64, null);

    // Track PaperRenderer.composite full-sheet vs incremental calls
    let fullComposites = 0;
    const origComposite = scene.renderer.composite.bind(scene.renderer);
    scene.renderer.composite = (...args) => {
      stats.compositeCalls++;
      const scissors = args[5];
      if (!scissors || (scissors.length === 1 && scissors[0].x0 === 0 && scissors[0].y0 === 0 && scissors[0].x1 === args[1] && scissors[0].y1 === args[2])) {
        fullComposites++;
      }
      origComposite(...args);
    };

    const rec = makeRecording(scene.renderer.width, scene.renderer.height);
    scene.play(rec);
    expect(scene.replaying).toBe(true);
    expect(scene.active).toBe(true);
    expect(scene.snowFill).toBe(0);
    // Blank replay start performs 0 readPixels!
    expect(stats.readPixels).toBe(0);

    // Opening frames while snow opacity ramps 0 -> 1 before any snow settles:
    // ONLY frame 0 does a full-sheet composite; subsequent frames must NOT set full=true!
    let fullCount = 0;
    for (let f = 0; f < 10; f++) {
      tick();
      const res = scene.step();
      if (res.full) fullCount++;
      scene.draw({ x0: 0, y0: 0, x1: 1800, y1: 1600 }, 1800, 1600, 2);
    }
    expect(fullCount).toBe(1);
    expect(fullComposites).toBe(1);

    // Pause mid-playback -> scene.active becomes false immediately (0 idle redraws)
    scene.setPaused(true);
    expect(scene.active).toBe(false);

    // Resume playback -> active again, paint ink, finish replay, snow settles and stays alive
    scene.setPaused(false);
    expect(scene.active).toBe(true);
    hasInk = true;
    scene.playbackSpeed = 4;
    for (let f = 0; f < 120; f++) {
      tick();
      scene.step();
      scene.draw({ x0: 0, y0: 0, x1: 1800, y1: 1600 }, 1800, 1600, 2);
    }
    expect(scene.playhead).toBeCloseTo(scene.playLength, 5);
    expect(scene.active).toBe(true); // Keeps gently snowing after replay ends!
    expect(scene.snowFill!).toBeGreaterThan(0);

    // Restart -> snow resets cleanly back to 0 without full-sheet readPixels
    hasInk = false;
    const readsBeforeRestart = stats.readPixels;
    scene.restart();
    expect(scene.snowFill).toBe(0);
    expect(stats.readPixels).toBe(readsBeforeRestart);
    scene.dispose();
  });

  it('triggers GPU ink readback when recording.fromBlank is false and handles empty recordings safely', () => {
    let fakeNow = 2000;
    vi.spyOn(performance, 'now').mockImplementation(() => fakeNow);
    const tick = (ms = 16.6667) => {
      fakeNow += ms;
    };
    const { gl, stats } = makePaperMockGL();
    const scene = new PaperScene(gl, new BrushState());
    scene.setArea({ x: 0, y: 0, w: 800, h: 600 });
    scene.setSnow(0.4, 0);
    scene.layOut(30, 40, null);

    // Non-blank recording forces GPU inkCover readback rather than blank fast-start
    const nonBlank = makeRecording(scene.renderer.width, scene.renderer.height, { fromBlank: false });
    scene.play(nonBlank);
    tick();
    scene.step();
    expect(stats.readPixels).toBe(1);

    // Empty recording (0 ops) plays cleanly with no NaN or exceptions
    const empty: InkRecording = { version: 1, width: scene.renderer.width, height: scene.renderer.height, fromBlank: true, ops: [] };
    scene.play(empty);
    for (let i = 0; i < 10; i++) {
      tick();
      scene.step();
    }
    expect(Number.isFinite(scene.snowFill!)).toBe(true);

    // Recording containing a clear op notifies snow.inkChanged() on the whole sheet
    const withClear = makeRecording(scene.renderer.width, scene.renderer.height, { withClear: true });
    scene.play(withClear);
    scene.playbackSpeed = 8;
    const readsBeforeClear = stats.readPixels;
    for (let i = 0; i < 40; i++) {
      tick();
      scene.step();
    }
    expect(stats.readPixels).toBeGreaterThan(readsBeforeClear);
    scene.dispose();
  });

  it('preserves settled snow when setSnow is called on an already-laid-out sheet before non-blank layOut (resetSample flow)', () => {
    const { gl } = makePaperMockGL();
    const scene = new PaperScene(gl, new BrushState());
    scene.dpr = 2;
    scene.setArea({ x: 0, y: 0, w: 900, h: 700 });
    scene.layOut(46, 64, null);
    expect(scene.renderer.width).toBeGreaterThan(0);

    // DeskScreen.resetSample() calls setSnow(size, 0.8) while renderer.width > 0, then non-blank layOut(w, h, ink)
    scene.setSnow(0.442, 0.8);
    const ink = new Uint16Array(scene.renderer.width * scene.renderer.height * 4);
    scene.layOut(46, 64, ink);
    expect(scene.snowFill).toBeCloseTo(0.8, 5);
    scene.dispose();
  });

  it('resets keptHasSnow after local erase removes the last snow so subsequent shown changes do not force full redraws', () => {
    let fakeNow = 3000;
    vi.spyOn(performance, 'now').mockImplementation(() => fakeNow);
    const tick = (ms = 16.6667) => {
      fakeNow += ms;
    };
    let hasInk = true;
    const { gl } = makePaperMockGL((x, y, w, h) => {
      const out = new Uint8Array(w * h * 4);
      if (!hasInk) return out;
      for (let r = 0; r < h; r++) {
        for (let c = 0; c < w; c++) {
          const gy = y + r, gx = x + c;
          if (gy >= 120 && gy < 135 && gx >= 80 && gx < 160) out[(r * w + c) * 4] = 220;
        }
      }
      return out;
    });

    const scene = new PaperScene(gl, new BrushState());
    scene.dpr = 2;
    scene.setArea({ x: 0, y: 0, w: 900, h: 700 });
    scene.setSnow(0.442, 0.6);
    const ink = new Uint16Array(1); // dummy non-null ignored if mismatched, so create matching buffer after layOut
    scene.layOut(46, 64, null);
    const fullInk = new Uint16Array(scene.renderer.width * scene.renderer.height * 4);
    scene.setSnow(0.442, 0.6);
    scene.layOut(46, 64, fullInk);
    void ink;

    // Collect initial ink + settle snow + draw kept FBO so keptHasSnow becomes true
    for (let i = 0; i < 6; i++) {
      tick(50);
      scene.step();
      scene.draw({ x0: 0, y0: 0, x1: 1800, y1: 1400 }, 1800, 1400, 2);
    }
    const snow = (scene as unknown as { snow: { hasSnow: boolean; on: boolean; inkChanged(b?: unknown): void } }).snow;
    expect(snow.hasSnow).toBe(true);

    // Local ink erase removes the last snow (incremental draw: fullKept === false)
    hasInk = false;
    snow.inkChanged({ x0: 0, y0: 0, x1: scene.renderer.width, y1: scene.renderer.height });
    for (let i = 0; i < 6; i++) {
      tick(50);
      scene.step();
      scene.draw({ x0: 0, y0: 0, x1: 1800, y1: 1400 }, 1800, 1400, 2);
    }
    expect(snow.hasSnow).toBe(false);

    // Now fade snow.shown down -> must NOT trigger full = true!
    snow.on = false;
    let fullAfterErase = 0;
    for (let i = 0; i < 10; i++) {
      tick(50);
      const res = scene.step();
      if (res.full) fullAfterErase++;
      scene.draw({ x0: 0, y0: 0, x1: 1800, y1: 1400 }, 1800, 1400, 2);
    }
    expect(fullAfterErase).toBe(0);
    scene.dispose();
  });
});

describe('PaperScene & PaperRenderer long-session stability', () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('commits finished stroke before export to avoid temporary fine Target allocation and preserves undo', async () => {
    let texturesCreated = 0;
    let texturesDeleted = 0;
    let buffersCreated = 0;
    let buffersDeleted = 0;
    const { gl } = makePaperMockGL();
    const raw = gl as unknown as Record<string, (...args: unknown[]) => unknown>;
    const origCreateTex = raw.createTexture;
    const origDeleteTex = raw.deleteTexture;
    const origCreateBuf = raw.createBuffer;
    const origDeleteBuf = raw.deleteBuffer;
    raw.createTexture = () => {
      texturesCreated++;
      return origCreateTex();
    };
    raw.deleteTexture = (t: unknown) => {
      texturesDeleted++;
      return origDeleteTex(t);
    };
    raw.createBuffer = () => {
      buffersCreated++;
      return origCreateBuf();
    };
    raw.deleteBuffer = (b: unknown) => {
      buffersDeleted++;
      return origDeleteBuf(b);
    };

    const brush = new BrushState();
    brush.load = 0.8;
    const scene = new PaperScene(gl, brush);
    scene.dpr = 1;
    scene.setArea({ x: 0, y: 0, w: 800, h: 600 });
    scene.layOut(30, 30, null);
    // Stub thumbnail() since Node test env has no DOM canvas.toBlob.
    scene.thumbnail = () => Promise.resolve(null);

    // Draw and finish a stroke so stepOpen is true with fineBox populated.
    const down = { pointerId: 1, pointerType: 'pen', clientX: 200, clientY: 200, pressure: 0.6, timeStamp: 1000 } as PointerEvent;
    const move = { pointerId: 1, pointerType: 'pen', clientX: 260, clientY: 240, pressure: 0.6, timeStamp: 1020 } as PointerEvent;
    const up = { pointerId: 1, pointerType: 'pen', clientX: 280, clientY: 250, pressure: 0.5, timeStamp: 1040 } as PointerEvent;
    scene.onDown({ x: 200, y: 200, startX: 200, startY: 200, e: down, moved: false });
    scene.onMove({ x: 260, y: 240, startX: 200, startY: 200, e: move, moved: true });
    scene.onUp({ x: 280, y: 250, startX: 200, startY: 200, e: up, moved: true });
    scene.step();

    expect(scene.writing).toBe(false);
    expect(scene.canUndo).toBe(true);

    // Export commits the finished step (creating 3 undo entry targets: wet, dry, finePatch)
    // and then reads `fine` directly without allocating an extra `temp` Target!
    const texBeforeExport = texturesCreated;
    const bufBeforeExport = buffersCreated;
    const exp = await scene.export();
    expect(exp).not.toBeNull();
    // 3 textures for the committed UndoEntry (wet, dry, finePatch); 0 extra temp Target for fineData!
    expect(texturesCreated - texBeforeExport).toBe(3);
    // PBOs created during export (ink + fine) are all deleted.
    expect(buffersCreated - bufBeforeExport).toBe(2);
    expect(buffersDeleted).toBeGreaterThanOrEqual(2);
    // Fine buffer has valid HMF1 header and exact byte length.
    const hdr = new Int32Array(exp!.fine, 0, 7);
    expect(hdr[0]).toBe(0x31464d48);
    expect(exp!.fine.byteLength).toBe(28 + hdr[5] * hdr[6] * 8);

    // Undo still works seamlessly after export committed the step.
    expect(scene.canUndo).toBe(true);
    scene.undo();
    expect(scene.canUndo).toBe(false);
    expect(scene.canRedo).toBe(true);

    scene.dispose();
    expect(texturesDeleted).toBe(texturesCreated);
  });

  it('disposes temporary GPU targets and PBOs if readback throws', async () => {
    let texturesCreated = 0;
    let texturesDeleted = 0;
    let buffersCreated = 0;
    let buffersDeleted = 0;
    const { gl } = makePaperMockGL();
    const raw = gl as unknown as Record<string, (...args: unknown[]) => unknown>;
    const origCreateTex = raw.createTexture;
    const origDeleteTex = raw.deleteTexture;
    const origCreateBuf = raw.createBuffer;
    const origDeleteBuf = raw.deleteBuffer;
    raw.createTexture = () => {
      texturesCreated++;
      return origCreateTex();
    };
    raw.deleteTexture = (t: unknown) => {
      texturesDeleted++;
      return origDeleteTex(t);
    };
    raw.createBuffer = () => {
      buffersCreated++;
      return origCreateBuf();
    };
    raw.deleteBuffer = (b: unknown) => {
      buffersDeleted++;
      return origDeleteBuf(b);
    };
    raw.getBufferSubData = () => {
      throw new Error('simulated GPU readback error');
    };

    const brush = new BrushState();
    brush.load = 0.8;
    const scene = new PaperScene(gl, brush);
    scene.dpr = 1;
    scene.setArea({ x: 0, y: 0, w: 800, h: 600 });
    scene.layOut(30, 30, null);

    // Open a stroke and leave it mid-stroke so fineData() takes the `temp` Target path.
    const down = { pointerId: 1, pointerType: 'pen', clientX: 200, clientY: 200, pressure: 0.6, timeStamp: 1000 } as PointerEvent;
    const move = { pointerId: 1, pointerType: 'pen', clientX: 260, clientY: 240, pressure: 0.6, timeStamp: 1020 } as PointerEvent;
    scene.onDown({ x: 200, y: 200, startX: 200, startY: 200, e: down, moved: false });
    scene.onMove({ x: 260, y: 240, startX: 200, startY: 200, e: move, moved: true });
    scene.step();

    await expect(scene.renderer.fineData()).rejects.toThrow('simulated GPU readback error');
    await expect(scene.renderer.imageLater(400)).rejects.toThrow('simulated GPU readback error');

    scene.dispose();
    expect(texturesDeleted).toBe(texturesCreated);
    expect(buffersDeleted).toBe(buffersCreated);
  });
});
