// The brush in the hand, drawn where a mouse points on the sheet: the head of the chosen brush,
// tip up and to the left like a pointer, its tip on the point it writes at. It shows the hair of
// the brush, how much ink it holds and the ink's colour.
//
// Rendered on a WebGL2 curved spine triangle-strip mesh + analytical Gaussian shadow (with automatic
// Canvas 2D fallback if WebGL2 is unavailable), coalesced to requestAnimationFrame while CSS
// translation updates immediately on pointer events.
import type { BrushKind } from '@hanmo/core';
import { brushMetrics, drawBrushHead } from './brushHead';

/** How the brush leans: from the tip, down and to the right, so the tip points up-left. */
const ANGLE = (58 * Math.PI) / 180;
const COS = Math.cos(ANGLE), SIN = Math.sin(ANGLE);
/** Which way the brush runs from its tip up to the hand, on the page. */
export const BRUSH_LEAN: readonly [number, number] = [COS, SIN];
/** Longest the head may be drawn, tip to the end of the handle shown, CSS px. */
const MAX_LENGTH = 300;
/** Size of the head when the sheet's scale is not known, as on the brush rest. */
const PLAIN_SCALE = 0.82;
/**
 * Which way shadows fall on the page: down and a little to the left, away from the light that
 * catches the upper side of the brush, and across the brush rather than along it.
 */
const LIGHT: [number, number] = [-0.35, 0.94];
const SPINE_STEPS = 56;

export interface BrushCursorLook {
  kind: BrushKind;
  ink: [number, number, number];
  load: number;
  maxWidth: number;
}

export interface BrushPose {
  press: number;
  root: { x: number; y: number };
  tip: { x: number; y: number };
  width: number;
}

interface State {
  height: number;
  press: number;
  trailX: number;
  trailY: number;
  width: number;
  spread: number;
  under: number;
}

interface Head {
  key: string;
  shapeKey: string;
  canvas: HTMLCanvasElement;
  w: number;
  h: number;
  tipX: number;
  cy: number;
  tuft: number;
  diameter: number;
  softness: number;
  profile: Float32Array;
}

const SHADOW_SPIRAL_GLSL = (() => {
  const pts: { x: number; y: number; w: number }[] = [];
  let wsum = 0;
  for (let i = 0; i < 24; i++) {
    const fi = i + 0.5;
    const r = Math.sqrt(fi / 24) * 2.5;
    const a = fi * 2.39996;
    const w = Math.exp(-0.5 * r * r);
    pts.push({ x: Math.cos(a) * r, y: Math.sin(a) * r, w });
    wsum += w;
  }
  return `const vec3 SH_SPIRAL[24] = vec3[24](${pts.map((p) => `vec3(${p.x.toFixed(7)}, ${p.y.toFixed(7)}, ${(p.w / wsum).toFixed(7)})`).join(', ')});`;
})();

const STRIP_VS = `#version 300 es
precision highp float;
layout(location = 0) in vec4 aPosUV; // x, y in bent px (y down); u, v in headTex
uniform vec2 uBentPx;
out vec2 vUV;
void main() {
  vUV = aPosUV.zw;
  // Map y=0 (top of bent) to v=0 of bentTex, y=uBentPx.y (bottom) to v=1.
  gl_Position = vec4(aPosUV.x / uBentPx.x * 2.0 - 1.0, aPosUV.y / uBentPx.y * 2.0 - 1.0, 0.0, 1.0);
}`;

const STRIP_FS = `#version 300 es
precision highp float;
in vec2 vUV;
uniform sampler2D uHead;
out vec4 outColor;
void main() {
  outColor = texture(uHead, vUV);
}`;

const COMP_VS = `#version 300 es
void main() {
  vec2 p = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
  gl_Position = vec4(p, 0.0, 1.0);
}`;

const COMP_FS = `#version 300 es
precision highp float;
uniform sampler2D uBent;
uniform vec4 uCanvas;     // canvasW, canvasH (device px), dpr, scale s
uniform vec4 uFrame;      // hot.x, hot.y, tx, ty (all CSS px)
uniform vec4 uBentDim;    // bwCSS, bhCSS, bwPx, 0
uniform vec4 uThrow;      // 1 / (1 + lx*k), ly*k, lx*z0, ly*z0
uniform vec4 uShadow;     // sigmaPx, shadowAlpha, 0, 0
uniform vec4 uSubmerge;   // sink (under), xe, soft, wickLen (all in bent device px)
uniform vec4 uWetInk;     // premul target rgb, maxAlpha; uSubWater in uBentDim.w
out vec4 outColor;

${SHADOW_SPIRAL_GLSL}

const float C_ANG = ${COS.toFixed(8)};
const float S_ANG = ${SIN.toFixed(8)};

vec4 sampleBent(vec2 uv) {
  if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return vec4(0.0);
  vec4 col = texture(uBent, uv);
  float sink = uSubmerge.x;
  if (sink > 0.01 && col.a > 0.0) {
    float bx = uv.x * uBentDim.z;
    float xe = uSubmerge.y, soft = uSubmerge.z, wick = uSubmerge.w;
    bool water = uBentDim.w > 0.5;
    if (bx >= xe - soft && bx <= xe + wick) {
      float wt = 1.0 - clamp((bx - xe) / max(wick, 1e-3), 0.0, 1.0);
      float wa = uWetInk.a * wt;
      col.rgb = col.rgb * (1.0 - wa) + uWetInk.rgb * (wa * col.a);
    }
    if (water && bx <= xe) {
      float ca = 0.22 * sink;
      col.rgb = col.rgb * (1.0 - ca) + vec3(170.0 / 255.0, 205.0 / 255.0, 214.0 / 255.0) * (ca * col.a);
    }
    if (bx <= xe + soft * 0.4) {
      float dt = 1.0 - clamp((bx - (xe - soft)) / max(1.4 * soft, 1e-3), 0.0, 1.0);
      float keep = water ? 0.5 : 0.03;
      col *= 1.0 - (1.0 - keep) * sink * dt;
    }
  }
  return col;
}

vec2 toBrushCSS(vec2 fp) {
  vec2 rel = fp / uCanvas.z - uFrame.xy;
  return vec2(rel.x * C_ANG + rel.y * S_ANG, -rel.x * S_ANG + rel.y * C_ANG) / uCanvas.w;
}

vec2 toShadowUV(vec2 fp) {
  vec2 b = toBrushCSS(fp);
  float sx = (b.x - uThrow.z) * uThrow.x;
  float sy = b.y - uThrow.w - uThrow.y * sx;
  return (vec2(sx, sy) + uFrame.zw) / uBentDim.xy;
}

void main() {
  vec2 fp = vec2(gl_FragCoord.x, uCanvas.y - gl_FragCoord.y);
  vec2 uvB = (toBrushCSS(fp) + uFrame.zw) / uBentDim.xy;
  vec4 fg = sampleBent(uvB);

  vec2 uvS0 = toShadowUV(fp);
  float sigma = uShadow.x;
  vec2 padUV = vec2(sigma * 2.8) / max(uBentDim.xy * uCanvas.z, vec2(1.0));
  vec4 sh = vec4(0.0);
  if (all(greaterThanEqual(uvS0, -padUV)) && all(lessThanEqual(uvS0, vec2(1.0) + padUV))) {
    vec2 duvX = toShadowUV(fp + vec2(1.0, 0.0)) - uvS0;
    vec2 duvY = toShadowUV(fp + vec2(0.0, 1.0)) - uvS0;
    float aSum = 0.0;
    for (int i = 0; i < 24; i++) {
      vec3 sp = SH_SPIRAL[i];
      vec2 off = (duvX * sp.x + duvY * sp.y) * sigma;
      aSum += sampleBent(uvS0 + off).a * sp.z;
    }
    float sa = aSum * uShadow.y;
    sh = vec4(vec3(28.0 / 255.0, 18.0 / 255.0, 10.0 / 255.0) * sa, sa);
  }
  outColor = fg + sh * (1.0 - fg.a);
}`;

class BrushGL {
  private stripProg: WebGLProgram;
  private compProg: WebGLProgram;
  private stripVAO: WebGLVertexArrayObject;
  private emptyVAO: WebGLVertexArrayObject;
  private stripVBO: WebGLBuffer;
  private headTex: WebGLTexture;
  private bentTex: WebGLTexture | null = null;
  private bentFBO: WebGLFramebuffer | null = null;
  private bentW = 0;
  private bentH = 0;
  private uploadedHeadKey = '';
  private verts = new Float32Array((SPINE_STEPS + 3) * 2 * 4);
  private locs = new Map<string, WebGLUniformLocation | null>();

  private constructor(private gl: WebGL2RenderingContext) {
    const compile = (type: number, src: string) => {
      const s = gl.createShader(type)!;
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) ?? 'shader');
      return s;
    };
    const link = (vs: string, fs: string) => {
      const p = gl.createProgram()!;
      const v = compile(gl.VERTEX_SHADER, vs), f = compile(gl.FRAGMENT_SHADER, fs);
      gl.attachShader(p, v);
      gl.attachShader(p, f);
      gl.linkProgram(p);
      gl.deleteShader(v);
      gl.deleteShader(f);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p) ?? 'link');
      return p;
    };
    this.stripProg = link(STRIP_VS, STRIP_FS);
    this.compProg = link(COMP_VS, COMP_FS);
    this.stripVAO = gl.createVertexArray()!;
    this.emptyVAO = gl.createVertexArray()!;
    this.stripVBO = gl.createBuffer()!;
    this.headTex = gl.createTexture()!;

    gl.bindVertexArray(this.stripVAO);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.stripVBO);
    gl.bufferData(gl.ARRAY_BUFFER, this.verts.byteLength, gl.STREAM_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 4, gl.FLOAT, false, 16, 0);
    gl.bindVertexArray(null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
  }

  static create(canvas: HTMLCanvasElement): BrushGL | null {
    try {
      const gl = canvas.getContext('webgl2', {
        alpha: true,
        premultipliedAlpha: true,
        antialias: false,
        depth: false,
        stencil: false,
        preserveDrawingBuffer: true,
      });
      if (!gl) return null;
      return new BrushGL(gl);
    } catch {
      return null;
    }
  }

  private loc(prog: WebGLProgram, tag: string, name: string) {
    const key = `${tag}:${name}`;
    if (!this.locs.has(key)) this.locs.set(key, this.gl.getUniformLocation(prog, name));
    return this.locs.get(key)!;
  }

  ensureBent(w: number, h: number) {
    if (this.bentTex && this.bentW === w && this.bentH === h) return;
    const gl = this.gl;
    if (this.bentTex) gl.deleteTexture(this.bentTex);
    if (this.bentFBO) gl.deleteFramebuffer(this.bentFBO);
    this.bentW = w;
    this.bentH = h;
    this.bentTex = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, this.bentTex);
    gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, w, h);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    this.bentFBO = gl.createFramebuffer()!;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.bentFBO);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, this.bentTex, 0);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  }

  render(
    canvas: HTMLCanvasElement,
    head: Head,
    look: BrushCursorLook,
    n: State,
    dpr: number,
    margin: { x: number; y: number },
    hot: { x: number; y: number },
    water: boolean,
    room: number,
    shadowHeight: (height: number, press: number, along: number) => number,
  ): boolean {
    const gl = this.gl;
    if (gl.isContextLost() || !this.bentFBO || !this.bentTex) return false;
    if (this.uploadedHeadKey !== head.key) {
      this.uploadedHeadKey = head.key;
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.headTex);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, head.canvas);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    }

    const cw = head.canvas.width, ch = head.canvas.height;
    const tipX = head.tipX * dpr, cy = head.cy * dpr, tuft = head.tuft * dpr;
    const ox = margin.x * dpr + tipX, oy = margin.y * dpr + cy;
    const tx = n.trailX * dpr, ty = n.trailY * dpr;
    const trail = Math.hypot(tx, ty);
    const lay = Math.min(0.75, trail / tuft);
    const uc = 1 - lay;
    const shorten = n.press * (0.14 + 0.1 * head.softness);
    const ferrule = uc * tuft * (1 - shorten);
    const splay = n.press * (0.22 + 0.4 * head.softness);
    const wide = n.width * dpr * 1.12 * (1 + 0.15 * n.spread);
    const fit = Math.min(1, wide / 1.5);
    const qx = -0.5 * Math.max(0, -tx) - 0.15 * trail;
    const rootX = tipX + tuft;

    const v = this.verts;
    let o = 0;
    const emit = (cx: number, cyPos: number, nx: number, ny: number, uTex: number) => {
      v[o++] = cx - nx * cy;
      v[o++] = cyPos - ny * cy;
      v[o++] = uTex;
      v[o++] = 0;
      v[o++] = cx + nx * (ch - cy);
      v[o++] = cyPos + ny * (ch - cy);
      v[o++] = uTex;
      v[o++] = 1;
    };

    // Straight handle end -> ferrule (u = 0).
    emit(ox + ferrule + (cw - rootX), oy, 0, 1, 1);
    let lastDX = 1, lastDY = 0, lastSY = 1, lastPX = 0, lastPY = 0;
    for (let i = 0; i <= SPINE_STEPS; i++) {
      const u = i / SPINE_STEPS;
      let px: number, py: number, dx: number, dy: number;
      if (u <= uc || lay < 1e-3) {
        const t = uc > 0 ? u / uc : 1;
        px = ferrule * (1 - t);
        py = 0;
        dx = 1;
        dy = 0;
      } else {
        const t = (u - uc) / lay;
        px = 2 * t * (1 - t) * qx + t * t * tx;
        py = t * t * ty;
        dx = -(2 * (1 - t) * qx + 2 * t * (tx - qx));
        dy = -(2 * t * ty);
        const l = Math.hypot(dx, dy);
        if (l < 1e-3) (dx = 1), (dy = 0);
        else (dx /= l), (dy /= l);
      }
      let sy = 1 + splay * Math.pow(u, 1.3) * (1 - 0.35 * u * u);
      if (fit > 0) {
        const colIdx = Math.min(cw - 1, Math.max(0, Math.round(tipX + (1 - u) * tuft)));
        const own = Math.max(0.5, head.profile[colIdx] ?? 0);
        let want: number;
        if (u <= uc || lay < 1e-3) {
          const t = uc > 0 ? u / uc : 1;
          const k = t * t * (3 - 2 * t);
          want = own + (wide - own) * k;
        } else {
          want = wide * (0.06 + 0.94 * Math.pow(1 - (u - uc) / lay, 1.2));
        }
        sy += (Math.min(6, Math.max(0.2, want / own)) - sy) * fit;
      }
      emit(ox + px, oy + py, -dy * sy, dx * sy, (tipX + (1 - u) * tuft) / cw);
      lastDX = dx;
      lastDY = dy;
      lastSY = sy;
      lastPX = px;
      lastPY = py;
    }
    // Tip overhang [0 .. tipX] extending past u = 1.
    emit(ox + lastPX - lastDX * tipX, oy + lastPY - lastDY * tipX, -lastDY * lastSY, lastDX * lastSY, 0);

    // Pass 1: Render curved spine strip into bentFBO.
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.bentFBO);
    gl.viewport(0, 0, this.bentW, this.bentH);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.useProgram(this.stripProg);
    gl.uniform2f(this.loc(this.stripProg, 's', 'uBentPx'), this.bentW, this.bentH);
    gl.uniform1i(this.loc(this.stripProg, 's', 'uHead'), 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.headTex);
    gl.bindVertexArray(this.stripVAO);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.stripVBO);
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, v, 0, o);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, o >> 2);

    // Pass 2: Composite blurred shadow + bent brush onto cursor canvas.
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.disable(gl.BLEND);
    gl.useProgram(this.compProg);
    const s = 1 + 0.04 * n.height;
    const tipCSSX = margin.x + head.tipX, tipCSSY = margin.y + head.cy;
    const bwCSS = this.bentW / dpr, bhCSS = this.bentH / dpr;
    const lx = LIGHT[0] * COS + LIGHT[1] * SIN, ly = -LIGHT[0] * SIN + LIGHT[1] * COS;
    const z0 = shadowHeight(n.height, n.press, 0) / s;
    const k = shadowHeight(n.height, n.press, 1) - shadowHeight(n.height, n.press, 0);

    const sink = n.under;
    const xe = ox + Math.min(tuft * (0.1 + 0.2 * n.press), Math.max(0, room - 3) * dpr) * sink;
    const soft = Math.max(3 * dpr, tuft * 0.08);
    const wickLen = tuft * 0.16;
    const wetR = water ? 20 / 255 : look.ink[0] * 0.9;
    const wetG = water ? 24 / 255 : look.ink[1] * 0.9;
    const wetB = water ? 26 / 255 : look.ink[2] * 0.9;
    const wetA = (water ? 0.28 : 0.6) * sink;

    gl.uniform4f(this.loc(this.compProg, 'c', 'uCanvas'), canvas.width, canvas.height, dpr, s);
    gl.uniform4f(this.loc(this.compProg, 'c', 'uFrame'), hot.x, hot.y, tipCSSX, tipCSSY);
    gl.uniform4f(this.loc(this.compProg, 'c', 'uBentDim'), bwCSS, bhCSS, this.bentW, water ? 1 : 0);
    gl.uniform4f(this.loc(this.compProg, 'c', 'uThrow'), 1 / (1 + lx * k), ly * k, lx * z0, ly * z0);
    gl.uniform4f(this.loc(this.compProg, 'c', 'uShadow'), (0.9 + 3.2 * n.height) * dpr, 0.34 - 0.1 * n.height, 0, 0);
    gl.uniform4f(this.loc(this.compProg, 'c', 'uSubmerge'), sink, xe, soft, wickLen);
    gl.uniform4f(this.loc(this.compProg, 'c', 'uWetInk'), wetR, wetG, wetB, wetA);
    gl.uniform1i(this.loc(this.compProg, 'c', 'uBent'), 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.bentTex);
    gl.bindVertexArray(this.emptyVAO);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.bindVertexArray(null);
    return true;
  }

  dispose() {
    const gl = this.gl;
    if (this.bentTex) gl.deleteTexture(this.bentTex);
    if (this.bentFBO) gl.deleteFramebuffer(this.bentFBO);
    gl.deleteTexture(this.headTex);
    gl.deleteBuffer(this.stripVBO);
    gl.deleteVertexArray(this.stripVAO);
    gl.deleteVertexArray(this.emptyVAO);
    gl.deleteProgram(this.stripProg);
    gl.deleteProgram(this.compProg);
    gl.getExtension('WEBGL_lose_context')?.loseContext();
  }
}

export class BrushCursor {
  private canvas = document.createElement('canvas');
  private glRenderer: BrushGL | null;
  private ctx: CanvasRenderingContext2D | null = null;
  /** Fallback 2D canvases (only resized/used when WebGL2 context is unavailable). */
  private bent: HTMLCanvasElement | null = null;
  private shade: HTMLCanvasElement | null = null;
  /** Room in `bent` round the head, CSS px. */
  private margin = { x: 0, y: 0 };
  private head: Head | null = null;
  private profiles = new Map<string, Float32Array>();
  /** Where the tip lies in the canvas, CSS px. */
  private hot = { x: 0, y: 0 };
  private size = { w: 0, h: 0 };
  private shown = false;
  private look: BrushCursorLook | null = null;
  private at = { x: 0, y: 0 };
  private now: State = { height: 1, press: 0, trailX: 0, trailY: 0, width: 0, spread: 0, under: 0 };
  private target: State = { height: 1, press: 0, trailX: 0, trailY: 0, width: 0, spread: 0, under: 0 };
  private writing = false;
  private soaking: { tip: { x: number; y: number }; press: number } | null = null;
  private water = false;
  private room = Infinity;
  private drawn = '';
  private raf = 0;
  private paintRaf = 0;
  private lastT = 0;

  constructor(private dpr = devicePixelRatio || 1) {
    this.styleCanvas(this.canvas);
    this.glRenderer = BrushGL.create(this.canvas);
    if (this.glRenderer) {
      this.ctx = null;
      this.canvas.addEventListener('webglcontextlost', this.onContextLost);
    } else {
      this.fallbackTo2D(false);
    }
    document.body.appendChild(this.canvas);
    addEventListener('pointerout', this.onOut);
    addEventListener('blur', this.hide);
  }

  private styleCanvas(c: HTMLCanvasElement) {
    const s = c.style;
    s.position = 'fixed';
    s.left = '0';
    s.top = '0';
    s.pointerEvents = 'none';
    s.zIndex = '10';
    s.display = this.shown ? 'block' : 'none';
    s.willChange = 'transform';
  }

  private onContextLost = (e: Event) => {
    e.preventDefault();
    this.fallbackTo2D(true);
    if (this.shown) this.redraw();
  };

  /** Replaces a WebGL-bound canvas with a fresh 2D canvas if shader link fails or WebGL context is lost. */
  private fallbackTo2D(inDOM: boolean) {
    this.canvas.removeEventListener('webglcontextlost', this.onContextLost);
    this.glRenderer?.dispose();
    this.glRenderer = null;
    let ctx = this.canvas.getContext('2d');
    if (!ctx) {
      const prev = this.canvas;
      const next = document.createElement('canvas');
      next.width = prev.width;
      next.height = prev.height;
      this.styleCanvas(next);
      next.style.width = prev.style.width;
      next.style.height = prev.style.height;
      next.style.transform = prev.style.transform;
      if (inDOM && prev.parentNode) prev.parentNode.replaceChild(next, prev);
      this.canvas = next;
      ctx = next.getContext('2d');
    }
    this.ctx = ctx;
    if (!this.bent) this.bent = document.createElement('canvas');
    if (!this.shade) this.shade = document.createElement('canvas');
    this.drawn = '';
    if (this.head) this.layOut(this.head);
  }

  dispose() {
    cancelAnimationFrame(this.raf);
    cancelAnimationFrame(this.paintRaf);
    removeEventListener('pointerout', this.onOut);
    removeEventListener('blur', this.hide);
    this.canvas.removeEventListener('webglcontextlost', this.onContextLost);
    this.glRenderer?.dispose();
    this.canvas.remove();
  }

  private onOut = (e: PointerEvent) => {
    if (!e.relatedTarget) this.hide();
  };

  setDpr(dpr: number) {
    if (dpr === this.dpr || !(dpr > 0)) return;
    this.dpr = dpr;
    this.head = null;
    this.profiles.clear();
    this.drawn = '';
    if (this.shown) this.scheduleRedraw();
  }

  /** What brush is in the hand, and how it is loaded. Cheap to call every frame. */
  setLook(look: BrushCursorLook) {
    this.look = look;
    if (this.shown) this.scheduleRedraw();
  }

  setPose(pose: BrushPose | null) {
    const t = this.target;
    if (!pose) {
      if (this.writing) {
        this.writing = false;
        t.press = 0;
        t.trailX = t.trailY = t.width = 0;
        this.animate();
      }
      return;
    }
    this.writing = true;
    const head = this.head;
    t.height = 0;
    t.press = Math.min(1, Math.max(0, pose.press));
    let vx = pose.tip.x - pose.root.x, vy = pose.tip.y - pose.root.y;
    if (head) {
      const l = Math.hypot(vx, vy), most = head.tuft * 0.7;
      if (l > most) (vx *= most / l), (vy *= most / l);
    }
    t.trailX = vx * COS + vy * SIN;
    t.trailY = -vx * SIN + vy * COS;
    t.width = Math.max(0, pose.width);
    this.now.width = t.width;
    this.now.press = t.press;
    this.now.trailX = t.trailX;
    this.now.trailY = t.trailY;
    this.at.x = pose.root.x;
    this.at.y = pose.root.y;
    if (this.shown) {
      this.place();
      this.scheduleRedraw();
    }
    this.animate();
  }

  show(x: number, y: number, pressed: boolean, press = 0) {
    if (!this.writing && !this.soaking) {
      this.at.x = x;
      this.at.y = y;
      this.target.press = pressed ? press : 0;
    }
    this.target.height = pressed ? 0 : 1;
    if (!this.look) return;
    if (!this.shown) {
      this.shown = true;
      this.canvas.style.display = 'block';
      this.now = { ...this.target };
      // Draw immediately on first reveal so hot-spot and size are laid out before showing.
      this.redraw();
    } else {
      this.place();
      this.scheduleRedraw();
    }
    this.animate();
  }

  soak(at: { x: number; y: number } | null, press = 0.6, where: { water: boolean; under: number; room?: number } = { water: false, under: 1 }) {
    const t = this.target;
    if (!at) {
      if (this.soaking) {
        this.soaking = null;
        t.press = 0;
        t.trailX = t.trailY = t.width = t.spread = t.under = 0;
        this.animate();
      }
      return;
    }
    if (!this.soaking) this.soaking = { tip: { x: at.x, y: at.y }, press };
    this.soaking.press = press;
    this.at.x = at.x;
    this.at.y = at.y;
    t.height = 0;
    this.water = where.water;
    this.room = where.room ?? Infinity;
    t.under = Math.min(1, Math.max(0, where.under));
    t.spread = t.under;
    this.stepSoak(0);
    if (this.shown) {
      this.place();
      this.scheduleRedraw();
    }
    this.animate();
  }

  private stepSoak(dt: number) {
    const s = this.soaking, head = this.head;
    if (!s || !head) return;
    const k = 1 - Math.exp(-dt / 0.12);
    s.tip.x += (this.at.x - s.tip.x) * k;
    s.tip.y += (this.at.y - s.tip.y) * k;
    let vx = s.tip.x - this.at.x, vy = s.tip.y - this.at.y;
    const l = Math.hypot(vx, vy), leash = head.tuft * 0.42;
    if (l > leash) {
      vx *= leash / l;
      vy *= leash / l;
      s.tip.x = this.at.x + vx;
      s.tip.y = this.at.y + vy;
    }
    const fold = head.tuft * 0.24 * s.press;
    vx -= COS * fold;
    vy -= SIN * fold;
    const t = this.target;
    t.press = s.press;
    t.trailX = vx * COS + vy * SIN;
    t.trailY = -vx * SIN + vy * COS;
    t.width = head.diameter * (1 + 0.3 * head.softness) * t.under;
  }

  hide = () => {
    this.soaking = null;
    if (!this.shown) return;
    this.shown = false;
    this.canvas.style.display = 'none';
    cancelAnimationFrame(this.raf);
    cancelAnimationFrame(this.paintRaf);
    this.raf = 0;
    this.paintRaf = 0;
  };

  private place() {
    this.canvas.style.transform = `translate3d(${this.at.x - this.hot.x}px, ${this.at.y - this.hot.y}px, 0)`;
  }

  private scheduleRedraw() {
    if (this.paintRaf || this.raf || !this.shown) return;
    this.paintRaf = requestAnimationFrame(() => {
      this.paintRaf = 0;
      if (this.shown) this.redraw();
    });
  }

  private animate() {
    if (this.raf || !this.shown) return;
    if (this.paintRaf) {
      cancelAnimationFrame(this.paintRaf);
      this.paintRaf = 0;
    }
    this.lastT = performance.now();
    const frame = (t: number) => {
      this.raf = 0;
      const dt = Math.min(0.05, Math.max(0, (t - this.lastT) / 1000));
      this.lastT = t;
      const n = this.now, g = this.target;
      const ease = (tau: number) => 1 - Math.exp(-dt / tau);
      n.height += (g.height - n.height) * ease(g.height < n.height ? 0.045 : 0.09);
      n.press += (g.press - n.press) * ease(0.04);
      const k = ease(0.06);
      n.trailX += (g.trailX - n.trailX) * k;
      n.trailY += (g.trailY - n.trailY) * k;
      n.width += (g.width - n.width) * k;
      n.spread += (g.spread - n.spread) * ease(g.spread > n.spread ? 0.35 : 0.06);
      n.under += (g.under - n.under) * ease(g.under > n.under ? 0.35 : 0.15);
      if (this.soaking) this.stepSoak(dt);
      const soakStill = !this.soaking || Math.hypot(this.at.x - this.soaking.tip.x, this.at.y - this.soaking.tip.y) < 0.05;
      const still =
        soakStill &&
        Math.abs(g.height - n.height) < 0.004 &&
        Math.abs(g.press - n.press) < 0.004 &&
        Math.hypot(g.trailX - n.trailX, g.trailY - n.trailY) < 0.05 &&
        Math.abs(g.width - n.width) < 0.05 &&
        Math.abs(g.spread - n.spread) < 0.004 &&
        Math.abs(g.under - n.under) < 0.004;
      if (still) this.now = { ...g };
      this.redraw();
      if (!still && this.shown) this.raf = requestAnimationFrame(frame);
    };
    this.raf = requestAnimationFrame(frame);
  }

  // MARK: Drawing

  private headFor(look: BrushCursorLook): Head {
    const load = Math.round(Math.min(1, look.load) * 40) / 40;
    const kind = look.kind;
    let scale = look.maxWidth > 0 ? (0.85 * look.maxWidth) / brushMetrics(kind, 1).diameter : PLAIN_SCALE;
    scale = Math.round(Math.min(3.2, Math.max(0.4, scale)) * 50) / 50;
    const full = (s: number) => {
      const m = brushMetrics(kind, s);
      return { m, length: 1.5 + m.length + m.ferrule + 72 * s };
    };
    const natural = full(scale).length;
    if (natural > MAX_LENGTH) scale *= MAX_LENGTH / natural;
    const dpr = this.dpr;
    const shapeKey = `${kind.id}|${scale.toFixed(4)}|${dpr}`;
    const key = `${shapeKey}|${look.ink.map((v) => v.toFixed(3)).join(',')}|${load}`;
    if (this.head?.key === key) return this.head;
    const { m, length } = full(scale);
    const w = Math.ceil(length), h = Math.ceil(m.diameter + 6);
    const cw = Math.ceil(w * dpr), ch = Math.ceil(h * dpr);
    const sameShape = this.head?.shapeKey === shapeKey;
    const canvas = this.head?.canvas ?? document.createElement('canvas');
    if (canvas.width !== cw || canvas.height !== ch) {
      canvas.width = cw;
      canvas.height = ch;
    }
    // Kept on the CPU: the profile below is read back at once, and would wait on a busy GPU.
    const c = canvas.getContext('2d', { willReadFrequently: true })!;
    c.setTransform(1, 0, 0, 1, 0, 0);
    c.clearRect(0, 0, cw, ch);
    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    drawBrushHead(c, kind, w, h, { ink: look.ink, load, scale });
    let profile = this.profiles.get(shapeKey);
    if (!profile) {
      const px = c.getImageData(0, 0, cw, ch).data;
      profile = new Float32Array(cw);
      for (let x = 0; x < cw; x++) {
        let n = 0;
        for (let y = 0; y < ch; y++) n += px[(y * cw + x) * 4 + 3] / 255;
        profile[x] = n;
      }
      if (this.profiles.size > 32) this.profiles.clear();
      this.profiles.set(shapeKey, profile);
    }
    const handleFrom = 1.5 + m.length + m.ferrule;
    const fade = c.createLinearGradient(handleFrom + 36 * scale, 0, w, 0);
    fade.addColorStop(0, 'rgb(0 0 0 / 0)');
    fade.addColorStop(1, 'rgb(0 0 0 / 1)');
    c.globalCompositeOperation = 'destination-out';
    c.fillStyle = fade;
    c.fillRect(handleFrom, 0, w - handleFrom, h);
    c.globalCompositeOperation = 'source-over';
    this.head = { key, shapeKey, canvas, w, h, tipX: 1.5, cy: h / 2, tuft: m.length, diameter: m.diameter, softness: kind.softness, profile };
    if (!sameShape) this.layOut(this.head);
    else this.drawn = '';
    return this.head;
  }

  private layOut(head: Head) {
    const dpr = this.dpr;
    this.margin = { x: Math.ceil(head.tuft * 0.75) + 4, y: Math.ceil(head.tuft * 0.75 + head.h * 0.5) };
    const bw = head.w + this.margin.x, bh = head.h + this.margin.y * 2;
    const bwPx = Math.max(1, Math.ceil(bw * dpr)), bhPx = Math.max(1, Math.ceil(bh * dpr));
    if (this.glRenderer) {
      this.glRenderer.ensureBent(bwPx, bhPx);
    } else if (this.bent && this.shade) {
      this.bent.width = bwPx;
      this.bent.height = bhPx;
      this.shade.width = bwPx;
      this.shade.height = bhPx;
    }
    const tx = this.margin.x + head.tipX, ty = this.margin.y + head.cy;
    const pts: [number, number][] = [];
    for (const [x, y] of [
      [0, 0],
      [bw, 0],
      [0, bh],
      [bw, bh],
    ]) {
      const lx = (x - tx) * 1.05, ly = (y - ty) * 1.05;
      const p: [number, number] = [lx * COS - ly * SIN, lx * SIN + ly * COS];
      pts.push(p);
      const z = this.shadowHeight(1, 0, lx);
      pts.push([p[0] + LIGHT[0] * z, p[1] + LIGHT[1] * z]);
    }
    const pad = 10;
    const minX = Math.min(...pts.map((p) => p[0])) - pad, maxX = Math.max(...pts.map((p) => p[0])) + pad;
    const minY = Math.min(...pts.map((p) => p[1])) - pad, maxY = Math.max(...pts.map((p) => p[1])) + pad;
    this.hot = { x: Math.round(-minX), y: Math.round(-minY) };
    this.size = { w: Math.ceil(maxX - minX), h: Math.ceil(maxY - minY) };
    const c = this.canvas;
    c.width = Math.ceil(this.size.w * dpr);
    c.height = Math.ceil(this.size.h * dpr);
    c.style.width = `${this.size.w}px`;
    c.style.height = `${this.size.h}px`;
    this.drawn = '';
  }

  private shadowHeight = (height: number, press: number, along: number) => {
    return 0.4 + 8.5 * height + Math.max(0, along) * (0.14 + 0.09 * height - 0.03 * press);
  };

  private redraw() {
    if (!this.look) return;
    const head = this.headFor(this.look);
    const n = this.now;
    const q = (v: number) => Math.round(v * 200) / 200;
    const key = `${head.key}|${q(n.height)}|${q(n.press)}|${q(n.trailX / 10)}|${q(n.trailY / 10)}|${q(n.width / 10)}|${q(n.spread)}|${q(n.under)}|${this.water ? 1 : 0}|${Math.round(Math.min(999, this.room))}`;
    if (key === this.drawn) {
      if (this.shown) this.place();
      return;
    }
    this.drawn = key;

    if (this.glRenderer) {
      if (this.glRenderer.render(this.canvas, head, this.look, n, this.dpr, this.margin, this.hot, this.water, this.room, this.shadowHeight)) {
        if (this.shown) this.place();
        return;
      }
      this.fallbackTo2D(true);
    }

    const ctx = this.ctx;
    if (!ctx || !this.bent || !this.shade) return;
    this.bend2D(head, n);

    const dpr = this.dpr;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, this.canvas.width, this.canvas.height);
    const s = 1 + 0.04 * n.height;
    const tx = this.margin.x + head.tipX, ty = this.margin.y + head.cy;
    const base = () => {
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.translate(this.hot.x, this.hot.y);
      ctx.rotate(ANGLE);
      ctx.scale(s, s);
    };
    const bw = this.bent.width / dpr, bh = this.bent.height / dpr;
    const lx = LIGHT[0] * COS + LIGHT[1] * SIN, ly = -LIGHT[0] * SIN + LIGHT[1] * COS;
    const z0 = this.shadowHeight(n.height, n.press, 0) / s;
    const k = this.shadowHeight(n.height, n.press, 1) - this.shadowHeight(n.height, n.press, 0);
    base();
    ctx.transform(1 + lx * k, ly * k, 0, 1, lx * z0, ly * z0);
    ctx.filter = `blur(${(0.9 + 3.2 * n.height) * dpr}px)`;
    ctx.globalAlpha = 0.34 - 0.1 * n.height;
    ctx.drawImage(this.shade, -tx, -ty, bw, bh);
    ctx.filter = 'none';
    ctx.globalAlpha = 1;

    base();
    ctx.drawImage(this.bent, -tx, -ty, bw, bh);
    if (this.shown) this.place();
  }

  private bend2D(head: Head, n: State) {
    if (!this.bent || !this.shade) return;
    const dpr = this.dpr;
    const c = this.bent.getContext('2d')!;
    c.setTransform(1, 0, 0, 1, 0, 0);
    c.clearRect(0, 0, this.bent.width, this.bent.height);
    const src = head.canvas;
    const H = src.height;
    const tipX = head.tipX * dpr, cy = head.cy * dpr, tuft = head.tuft * dpr;
    const ox = this.margin.x * dpr + tipX, oy = this.margin.y * dpr + cy;
    const tx = n.trailX * dpr, ty = n.trailY * dpr;
    const trail = Math.hypot(tx, ty);
    const lay = Math.min(0.75, trail / tuft);
    const uc = 1 - lay;
    const shorten = n.press * (0.14 + 0.1 * head.softness);
    const ferrule = uc * tuft * (1 - shorten);
    const splay = n.press * (0.22 + 0.4 * head.softness);
    const wide = n.width * dpr * 1.12 * (1 + 0.15 * n.spread);
    const fit = Math.min(1, wide / 1.5);
    const qx = -0.5 * Math.max(0, -tx) - 0.15 * trail;

    const root = Math.ceil(tipX + tuft);
    c.setTransform(1, 0, 0, 1, ox + ferrule + (root - tipX - tuft), oy);
    c.drawImage(src, root, 0, src.width - root, H, 0, -cy, src.width - root, H);
    for (let x = root - 1; x >= Math.floor(tipX); x--) {
      const u = Math.min(1, Math.max(0, 1 - (x + 0.5 - tipX) / tuft));
      let px: number, py: number, dx: number, dy: number, perU: number;
      if (u <= uc || lay < 1e-3) {
        const t = uc > 0 ? u / uc : 1;
        px = ferrule * (1 - t);
        py = 0;
        dx = 1;
        dy = 0;
        perU = ferrule / Math.max(1e-3, uc);
      } else {
        const t = (u - uc) / lay;
        px = 2 * t * (1 - t) * qx + t * t * tx;
        py = t * t * ty;
        dx = -(2 * (1 - t) * qx + 2 * t * (tx - qx));
        dy = -(2 * t * ty);
        const l = Math.hypot(dx, dy);
        perU = l / lay;
        if (l < 1e-3) (dx = 1), (dy = 0);
        else (dx /= l), (dy /= l);
      }
      const len = Math.max(0.05, perU / tuft);
      let sy = 1 + splay * Math.pow(u, 1.3) * (1 - 0.35 * u * u);
      if (fit > 0) {
        const own = Math.max(0.5, head.profile[x] ?? 0);
        let want: number;
        if (u <= uc || lay < 1e-3) {
          const t = uc > 0 ? u / uc : 1;
          const k = t * t * (3 - 2 * t);
          want = own + (wide - own) * k;
        } else {
          want = wide * (0.06 + 0.94 * Math.pow(1 - (u - uc) / lay, 1.2));
        }
        sy += (Math.min(6, Math.max(0.2, want / own)) - sy) * fit;
      }
      c.setTransform(dx * len, dy * len, -dy * sy, dx * sy, ox + px, oy + py);
      const over = 0.4 / len;
      c.drawImage(src, x, 0, 1, H, -0.5 - over / 2, -cy, 1 + over, H);
    }
    c.setTransform(1, 0, 0, 1, 0, 0);
    if (n.under > 0.01) this.submerge2D(c, head, n, ox);
    const sc = this.shade.getContext('2d')!;
    sc.setTransform(1, 0, 0, 1, 0, 0);
    sc.globalCompositeOperation = 'copy';
    sc.drawImage(this.bent, 0, 0);
    sc.globalCompositeOperation = 'source-in';
    sc.fillStyle = 'rgb(28 18 10)';
    sc.fillRect(0, 0, this.shade.width, this.shade.height);
    sc.globalCompositeOperation = 'source-over';
  }

  private submerge2D(c: CanvasRenderingContext2D, head: Head, n: State, ox: number) {
    if (!this.bent) return;
    const dpr = this.dpr;
    const look = this.look!;
    const tuft = head.tuft * dpr;
    const H = this.bent.height;
    const xe = ox + Math.min(tuft * (0.1 + 0.2 * n.press), Math.max(0, this.room - 3) * dpr) * n.under;
    const soft = Math.max(3 * dpr, tuft * 0.08);
    const keep = this.water ? 0.5 : 0.03;
    const sink = n.under;
    const ink = (a: number) => `rgb(${look.ink.map((v) => Math.round(v * 255 * 0.9)).join(' ')} / ${a})`;

    let g = c.createLinearGradient(xe, 0, xe + tuft * 0.16, 0);
    g.addColorStop(0, this.water ? `rgb(20 24 26 / ${0.28 * sink})` : ink(0.6 * sink));
    g.addColorStop(1, 'rgb(0 0 0 / 0)');
    c.globalCompositeOperation = 'source-atop';
    c.fillStyle = g;
    c.fillRect(xe - soft, 0, tuft * 0.16 + soft, H);
    if (this.water) {
      c.fillStyle = `rgb(170 205 214 / ${0.22 * sink})`;
      c.fillRect(0, 0, xe, H);
    }
    g = c.createLinearGradient(xe - soft, 0, xe + soft * 0.4, 0);
    g.addColorStop(0, `rgb(0 0 0 / ${(1 - keep) * sink})`);
    g.addColorStop(1, 'rgb(0 0 0 / 0)');
    c.globalCompositeOperation = 'destination-out';
    c.fillStyle = g;
    c.fillRect(0, 0, xe + soft * 0.4, H);
    c.globalCompositeOperation = 'source-over';
  }
}
