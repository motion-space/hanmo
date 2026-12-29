// Flat 2D drawing into the default framebuffer: rounded rectangles (fill, gradient, border and a
// soft shadow, from a signed distance) and textured sprites. Everything is in device pixels with y
// running down, premultiplied, and may be turned about its centre. Consecutive rectangles and
// atlas/same-texture sprites coalesce into a single instanced WebGL2 draw call.
import { Program, type GL } from './gl';

const SPIRAL_GLSL = (() => {
  const pts: { x: number; y: number; w: number }[] = [];
  let wsum = 0;
  for (let i = 0; i < 40; i++) {
    const fi = i + 0.5;
    const r = Math.sqrt(fi / 40) * 2.6;
    const a = fi * 2.39996;
    const w = Math.exp(-0.5 * r * r);
    pts.push({ x: Math.cos(a) * r, y: Math.sin(a) * r, w });
    wsum += w;
  }
  return `const vec3 SPIRAL[40] = vec3[40](${pts.map((p) => `vec3(${p.x.toFixed(7)}, ${p.y.toFixed(7)}, ${(p.w / wsum).toFixed(7)})`).join(', ')});`;
})();

const BATCH_VS = /* glsl */ `#version 300 es
precision highp float;
layout(location = 0) in vec2 aCorner;
layout(location = 1) in vec4 aQuad;   // x0, y0, x1, y1 before turning
layout(location = 2) in vec4 aTurn;   // pivot x, y, cos, sin
layout(location = 3) in vec4 aA;      // rect: uBox(cx,cy,hw,hh) | sprite: uDest(x,y,1/w,1/h)
layout(location = 4) in vec4 aB;      // rect: uFill             | sprite: uUV(u0,v0,u1,v1)
layout(location = 5) in vec4 aC;      // rect: uFill2            | sprite: uTint
layout(location = 6) in vec4 aD;      // rect: uStroke           | sprite: uHalf(hw,hh,0,0)
layout(location = 7) in vec4 aE;      // rect: sdx, sdy, sblur, strokeW
layout(location = 8) in vec4 aF;      // rect: uShadowC
layout(location = 9) in vec4 aG;      // x: mode (0 rect, 1 sprite), y: radius, z: opacity, w: blur/soft
uniform vec2 uView;
out vec2 vLocal;
flat out vec4 vA;
flat out vec4 vB;
flat out vec4 vC;
flat out vec4 vD;
flat out vec4 vE;
flat out vec4 vF;
flat out vec4 vG;
void main() {
  vec2 p = mix(aQuad.xy, aQuad.zw, aCorner);
  vLocal = p;
  vA = aA;
  vB = aB;
  vC = aC;
  vD = aD;
  vE = aE;
  vF = aF;
  vG = aG;
  vec2 d = p - aTurn.xy;
  p = aTurn.xy + vec2(d.x * aTurn.z - d.y * aTurn.w, d.x * aTurn.w + d.y * aTurn.z);
  gl_Position = vec4(p.x / uView.x * 2.0 - 1.0, 1.0 - p.y / uView.y * 2.0, 0.0, 1.0);
}`;

const BATCH_FS = /* glsl */ `#version 300 es
precision highp float;
in vec2 vLocal;
flat in vec4 vA;
flat in vec4 vB;
flat in vec4 vC;
flat in vec4 vD;
flat in vec4 vE;
flat in vec4 vF;
flat in vec4 vG;
uniform sampler2D uTex;
out vec4 outColor;

${SPIRAL_GLSL}

float sdBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec4 tapSprite(vec2 f, vec4 uv) {
  return all(greaterThanEqual(f, vec2(0.0))) && all(lessThanEqual(f, vec2(1.0))) ? texture(uTex, mix(uv.xy, uv.zw, f)) : vec4(0.0);
}

void main() {
  if (vG.x < 0.5) {
    vec2 p = vLocal - vA.xy;
    float r = min(vG.y, min(vA.z, vA.w));
    float d = sdBox(p, vA.zw, r);
    float uSoft = vG.w;
    float cover = uSoft > 0.0 ? 1.0 / (1.0 + exp(1.702 * d / uSoft)) : clamp(0.5 - d, 0.0, 1.0);
    vec4 res = vec4(0.0);
    if (vF.a > 0.0) {
      float ds = sdBox(p - vE.xy, vA.zw, r);
      float s = max(vE.z, 0.5);
      float a = vF.a / (1.0 + exp(1.702 * ds / s));
      res = vec4(vF.rgb * a, a);
      if (vB.a <= 0.0 && vC.a <= 0.0) res *= 1.0 - cover;
    }
    if (cover > 0.0) {
      float k = clamp((p.y + vA.w) / max(2.0 * vA.w, 1e-4), 0.0, 1.0);
      vec4 fill = mix(vB, vC, k);
      vec4 c = vec4(fill.rgb * fill.a, fill.a);
      float strokeW = vE.w;
      if (strokeW > 0.0) {
        float inner = uSoft > 0.0 ? 1.0 / (1.0 + exp(1.702 * (d + strokeW) / uSoft)) : clamp(0.5 - (d + strokeW), 0.0, 1.0);
        float line = 1.0 - inner;
        vec4 sc = vec4(vD.rgb * vD.a, vD.a);
        c = sc * line + c * (1.0 - sc.a * line);
      }
      c *= cover;
      res = c + res * (1.0 - c.a);
    }
    outColor = res * vG.z;
    return;
  }

  vec2 f = (vLocal - vA.xy) * vA.zw;
  float uBlur = vG.w;
  vec4 c;
  if (uBlur > 0.0) {
    vec4 acc = vec4(0.0);
    vec2 scale = uBlur * vA.zw;
    for (int i = 0; i < 40; i++) {
      vec3 sp = SPIRAL[i];
      acc += tapSprite(f + sp.xy * scale, vB) * sp.z;
    }
    c = acc * vC;
  } else {
    c = texture(uTex, mix(vB.xy, vB.zw, f)) * vC;
  }
  float uRadius = vG.y;
  if (uRadius > 0.0) {
    vec2 uHalf = vD.xy;
    float r = min(uRadius, min(uHalf.x, uHalf.y));
    vec2 p = (f - 0.5) * 2.0 * uHalf;
    vec2 q = abs(p) - uHalf + r;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    c *= uBlur > 0.0 ? 1.0 / (1.0 + exp(1.702 * d / uBlur)) : clamp(0.5 - d, 0.0, 1.0);
  }
  outColor = c;
}`;

export interface RectStyle {
  fill?: [number, number, number, number];
  /** A vertical gradient: `fill` at the top, this at the bottom. */
  fill2?: [number, number, number, number];
  stroke?: [number, number, number, number];
  strokeWidth?: number;
  shadow?: { dx: number; dy: number; blur: number; color: [number, number, number, number] };
  opacity?: number;
  /** Radians about the centre. */
  rotate?: number;
  /** Softens the edges like a Gaussian blur of this sigma, px. */
  blur?: number;
}

export interface SpriteStyle {
  /** Premultiplied multiplier: white at full strength shows the texture as it is. */
  tint?: [number, number, number, number];
  opacity?: number;
  rotate?: number;
  uv?: [number, number, number, number];
  radius?: number;
  /** A Gaussian blur of this sigma, px: the sprite spreads past its rectangle by 2.6 sigma. */
  blur?: number;
}

const NONE = [0, 0, 0, 0] as const;
const FLOATS_PER_INSTANCE = 36; // 9 × vec4
const MAX_BATCH = 512;

export class Painter {
  private program: Program;
  private vao: WebGLVertexArrayObject;
  private cornerBuffer: WebGLBuffer;
  private instanceBuffer: WebGLBuffer;
  private data = new Float32Array(MAX_BATCH * FLOATS_PER_INSTANCE);
  private count = 0;
  private batchTex: WebGLTexture | null = null;
  private fallbackTex: WebGLTexture;
  viewW = 1;
  viewH = 1;
  /** True while nothing outside `Painter` has touched the GL context since our last flush. */
  private live = false;
  private liveTex: WebGLTexture | null = null;
  private liveW = 0;
  private liveH = 0;

  constructor(readonly gl: GL) {
    this.program = new Program(gl, BATCH_VS, BATCH_FS);
    this.vao = gl.createVertexArray()!;
    this.cornerBuffer = gl.createBuffer()!;
    this.instanceBuffer = gl.createBuffer()!;
    this.fallbackTex = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, this.fallbackTex);
    gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, 1, 1);

    gl.bindVertexArray(this.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.cornerBuffer);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);

    gl.bindBuffer(gl.ARRAY_BUFFER, this.instanceBuffer);
    gl.bufferData(gl.ARRAY_BUFFER, this.data.byteLength, gl.STREAM_DRAW);
    const stride = FLOATS_PER_INSTANCE * 4;
    for (let i = 0; i < 9; i++) {
      const loc = i + 1;
      gl.enableVertexAttribArray(loc);
      gl.vertexAttribPointer(loc, 4, gl.FLOAT, false, stride, i * 16);
      gl.vertexAttribDivisor(loc, 1);
    }
    gl.bindVertexArray(null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
  }

  /** Flushes any queued rectangles and sprites to the default framebuffer immediately. */
  flush() {
    if (this.count === 0) return;
    const gl = this.gl;
    if (!this.live || this.liveW !== this.viewW || this.liveH !== this.viewH) {
      if (!this.live) {
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.bindVertexArray(this.vao);
        gl.enable(gl.BLEND);
        gl.blendEquation(gl.FUNC_ADD);
        gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
        this.program.use().i1('uTex', 0);
      }
      gl.viewport(0, 0, this.viewW, this.viewH);
      this.program.f2('uView', this.viewW, this.viewH);
      this.live = true;
      this.liveW = this.viewW;
      this.liveH = this.viewH;
    }
    const tex = this.batchTex ?? this.fallbackTex;
    if (this.liveTex !== tex) {
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, tex);
      this.liveTex = tex;
    }
    gl.bindBuffer(gl.ARRAY_BUFFER, this.instanceBuffer);
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, this.data, 0, this.count * FLOATS_PER_INSTANCE);
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, this.count);
    this.count = 0;
    this.batchTex = null;
  }

  /**
   * Something else has used (or is about to use) the context: flush any pending work first if we
   * still own the context, and mark cached GL bindings stale.
   */
  interrupted() {
    if (this.count > 0 && this.live) this.flush();
    else {
      this.count = 0;
      this.batchTex = null;
    }
    this.live = false;
    this.liveTex = null;
  }

  /** The area a rectangle draws on, shadow included, before turning. */
  static rectReach(x: number, y: number, w: number, h: number, s: RectStyle) {
    let pad = 1.5 + (s.blur ?? 0) * 3;
    if (s.shadow && s.shadow.color[3] > 0) pad = Math.max(pad, s.shadow.blur * 3 + Math.max(Math.abs(s.shadow.dx), Math.abs(s.shadow.dy)) + 1);
    return { x0: x - pad, y0: y - pad, x1: x + w + pad, y1: y + h + pad };
  }

  fillRect(x: number, y: number, w: number, h: number, radius: number, s: RectStyle) {
    if (this.count >= MAX_BATCH) this.flush();
    const q = Painter.rectReach(x, y, w, h, s);
    const cx = x + w / 2, cy = y + h / 2;
    const rot = s.rotate ?? 0;
    const fill = s.fill ?? NONE, fill2 = s.fill2 ?? fill, stroke = s.stroke ?? NONE, sc = s.shadow?.color ?? NONE;
    const sdx = s.shadow?.dx ?? 0, sdy = s.shadow?.dy ?? 0;
    const cs = rot ? Math.cos(-rot) : 1, sn = rot ? Math.sin(-rot) : 0;

    const d = this.data;
    const o = this.count * FLOATS_PER_INSTANCE;
    d[o] = q.x0; d[o + 1] = q.y0; d[o + 2] = q.x1; d[o + 3] = q.y1;
    if (rot) {
      d[o + 4] = cx; d[o + 5] = cy; d[o + 6] = cs; d[o + 7] = -sn;
    } else {
      d[o + 4] = 0; d[o + 5] = 0; d[o + 6] = 1; d[o + 7] = 0;
    }
    d[o + 8] = cx; d[o + 9] = cy; d[o + 10] = w / 2; d[o + 11] = h / 2;
    d[o + 12] = fill[0]; d[o + 13] = fill[1]; d[o + 14] = fill[2]; d[o + 15] = fill[3];
    d[o + 16] = fill2[0]; d[o + 17] = fill2[1]; d[o + 18] = fill2[2]; d[o + 19] = fill2[3];
    d[o + 20] = stroke[0]; d[o + 21] = stroke[1]; d[o + 22] = stroke[2]; d[o + 23] = stroke[3];
    d[o + 24] = sdx * cs - sdy * sn;
    d[o + 25] = sdx * sn + sdy * cs;
    d[o + 26] = s.shadow?.blur ?? 0;
    d[o + 27] = s.stroke ? s.strokeWidth ?? 1 : 0;
    d[o + 28] = sc[0]; d[o + 29] = sc[1]; d[o + 30] = sc[2]; d[o + 31] = sc[3];
    d[o + 32] = 0;
    d[o + 33] = radius;
    d[o + 34] = s.opacity ?? 1;
    d[o + 35] = s.blur ?? 0;
    this.count++;
  }

  drawSprite(tex: WebGLTexture, x: number, y: number, w: number, h: number, s: SpriteStyle = {}) {
    if ((this.batchTex !== null && this.batchTex !== tex) || this.count >= MAX_BATCH) {
      this.flush();
    }
    this.batchTex = tex;
    const cx = x + w / 2, cy = y + h / 2;
    const blur = s.blur ?? 0;
    const e = blur > 0 ? Math.ceil(blur * 2.6) + 1 : 0;
    const rot = s.rotate ?? 0;
    const op = s.opacity ?? 1;
    const t = s.tint, uv = s.uv;

    const d = this.data;
    const o = this.count * FLOATS_PER_INSTANCE;
    d[o] = x - e; d[o + 1] = y - e; d[o + 2] = x + w + e; d[o + 3] = y + h + e;
    if (rot) {
      d[o + 4] = cx; d[o + 5] = cy; d[o + 6] = Math.cos(rot); d[o + 7] = Math.sin(rot);
    } else {
      d[o + 4] = 0; d[o + 5] = 0; d[o + 6] = 1; d[o + 7] = 0;
    }
    d[o + 8] = x; d[o + 9] = y; d[o + 10] = 1 / Math.max(w, 1e-4); d[o + 11] = 1 / Math.max(h, 1e-4);
    if (uv) {
      d[o + 12] = uv[0]; d[o + 13] = uv[1]; d[o + 14] = uv[2]; d[o + 15] = uv[3];
    } else {
      d[o + 12] = 0; d[o + 13] = 0; d[o + 14] = 1; d[o + 15] = 1;
    }
    if (t) {
      d[o + 16] = t[0] * op; d[o + 17] = t[1] * op; d[o + 18] = t[2] * op; d[o + 19] = t[3] * op;
    } else {
      d[o + 16] = op; d[o + 17] = op; d[o + 18] = op; d[o + 19] = op;
    }
    d[o + 20] = w / 2; d[o + 21] = h / 2; d[o + 22] = 0; d[o + 23] = 0;
    d[o + 24] = 0; d[o + 25] = 0; d[o + 26] = 0; d[o + 27] = 0;
    d[o + 28] = 0; d[o + 29] = 0; d[o + 30] = 0; d[o + 31] = 0;
    d[o + 32] = 1;
    d[o + 33] = s.radius ?? 0;
    d[o + 34] = 0;
    d[o + 35] = blur;
    this.count++;
  }

  dispose() {
    this.count = 0;
    this.batchTex = null;
    this.gl.deleteTexture(this.fallbackTex);
    this.gl.deleteBuffer(this.cornerBuffer);
    this.gl.deleteBuffer(this.instanceBuffer);
    this.gl.deleteVertexArray(this.vao);
  }
}
