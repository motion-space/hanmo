// HMB2 from design/desk-tools/brush_models.py. Reuse the desk's one WebGL context,
// exactly one indexed draw per change; the compositor keeps the resulting texture.
import { formats, maxTextureSize, Program, Target, type GL } from '@hanmo/render';
import finishShader from '../../../ios/Hanmo/Shaders/BrushFinish.h?raw';
import { host } from '../host';
import { materials, type Finish } from './brushFinish';
import { aboveFold, sideways, upright, type Rotation, type View } from './brushOrbit';

const vertex = `#version 300 es
#define BRUSH_VERTEX
#define float3 vec3
#define float4 vec4
${finishShader}
layout(location=0) in vec4 position;
layout(location=1) in vec4 normal;
layout(location=2) in vec2 texCoord;
uniform vec4 frame;
uniform vec4 turn;
uniform vec4 rotation;
uniform vec2 paneEdge;
out float edge;
centroid out vec3 n;
centroid out vec2 uv;
out float along;
flat out int part;
void main() {
  vec3 p = position.xyz / vec3(80, 1600, 1600);
  vec3 eye = turnTool(vec3(p.x - frame.z, p.yz), rotation);
  edge = dot(eye.xy, paneEdge);
  vec2 at = mat2(turn.x, -turn.y, turn.y, turn.x) * eye.yx;
  float w = 1.0 - eye.z * frame.w;
  // Texture row zero is the top. WebGL's clip depth runs from -w to w.
  gl_Position = vec4(at * frame.xy, -eye.z / 1024.0, w);
  n = turnTool(normal.xyz, rotation);
  uv = texCoord;
  along = (p.x - turn.z) * turn.w;
  part = int(position.w);
}`;

const fragment = `#version 300 es
precision highp float;
precision highp int;
#define float2 vec2
#define float3 vec3
#define float4 vec4
${finishShader}
centroid in vec3 n;
centroid in vec2 uv;
in float along;
in float edge;
flat in int part;
uniform int material;
uniform vec4 pattern;
uniform sampler2D picture;
uniform sampler2D previous;
uniform vec4 previousPattern;
uniform int previousMaterial;
uniform float blend;
uniform sampler2D atlas;
out vec4 color;
void main() {
  bool printed = pattern.w > 0.0;
  if (printed && (part == 5 || part == 6)) discard;
  vec2 local = part == 1 ? vec2(uv.x, along) : uv;
  vec4 photo = vec4(0);
  if (part == 1 && printed) photo = texture(picture, wrapPhoto(local, pattern));
  vec3 base = texture(atlas, brushAtlas(part, uv)).rgb;
  vec3 normal = normalize(n);
  vec3 result = brushFinish(part, normal, local, base, material, photo);
  if (blend < 1.0 && (part == 1 || part >= 5)) {
    vec4 from = vec4(0);
    if (part == 1 && previousPattern.w > 0.0) from = texture(previous, wrapPhoto(local, previousPattern));
    result = mix(brushFinish(part, normal, local, base, previousMaterial, from), result, blend);
  }
  color = studioColor(result, edge * gl_FragCoord.w);
}`;

export interface Camera extends View {
  roll: number;
  stripScale: number;
  availableWidth: number;
  usable: number;
  shelf?: { height: number; progress: number; goal: Rotation };
  bottom?: number;
  right?: number;
}

// Resolve the narrow strip only, not the full desk. Use a sample count supported
// by *both* attachments. The fallback still shares the same depth-tested draw.
interface Surface {
  target: Target;
  fbo: WebGLFramebuffer;
  color: WebGLRenderbuffer | null;
  depth: WebGLRenderbuffer;
}

export class BrushModel {
  private readonly program: Program;
  private readonly vertices: WebGLBuffer;
  private readonly indices: WebGLBuffer;
  private readonly vao: WebGLVertexArrayObject;
  private readonly atlas: WebGLTexture;
  private readonly count: number;
  private readonly length: number;
  private readonly lip: number;
  private readonly start: number;
  private readonly end: number;
  private readonly radius: number;
  private readonly tip: number;
  private readonly collar: number;
  private texture: WebGLTexture | null = null;
  private aspect = 0;
  private before?: { finish: Finish; texture: WebGLTexture | null; aspect: number };
  private surface?: Surface;
  private readonly samples: number[];
  private readonly limit: number;

  static async open(gl: GL, id: string) {
    const [mesh, atlas] = await Promise.all([
      host.asset.blob(`BrushModels/${id}.brush`),
      host.asset.bitmap(`BrushModels/${id}.jpg`),
    ]);
    if (!atlas) throw new Error('Missing material');
    try {
      return new BrushModel(gl, await new Response(mesh).arrayBuffer(), atlas);
    } finally {
      atlas.close();
    }
  }

  private constructor(private gl: GL, data: ArrayBuffer, atlas: ImageBitmap) {
    const [magic, vertices, count] = new Uint32Array(data, 0, 3);
    const offset = 48 + 16 * vertices;
    [this.length, this.lip, this.start, this.radius, this.end, this.tip, this.collar] = new Float32Array(data, 12, 7);
    if (magic !== 0x32424d48 || !vertices || vertices > 65535 || !count || count % 3 || offset + 2 * count !== data.byteLength
      || !(this.length > this.end && this.end > this.start && this.start > this.lip && this.lip > this.tip && this.tip > 0 && this.radius > 0 && this.collar > 0)) {
      throw new Error('Invalid brush');
    }
    this.program = new Program(gl, vertex, fragment);
    const support = (format: number): Int32Array => gl.getInternalformatParameter(gl.RENDERBUFFER, format, gl.SAMPLES) ?? [];
    const color = support(gl.RGBA8), depth = support(gl.DEPTH_COMPONENT24);
    this.samples = [4, 2].filter((n) => color.includes(n) && depth.includes(n));
    this.limit = Math.min(maxTextureSize(gl), gl.getParameter(gl.MAX_RENDERBUFFER_SIZE));
    this.count = count;
    this.atlas = this.upload(atlas, gl.CLAMP_TO_EDGE);
    this.vao = gl.createVertexArray()!;
    this.vertices = gl.createBuffer()!;
    this.indices = gl.createBuffer()!;
    gl.bindVertexArray(this.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.vertices);
    gl.bufferData(gl.ARRAY_BUFFER, new Uint8Array(data, 48, vertices * 16), gl.STATIC_DRAW);
    gl.vertexAttribPointer(0, 4, gl.SHORT, false, 16, 0);
    gl.vertexAttribPointer(1, 4, gl.BYTE, true, 16, 8);
    gl.vertexAttribPointer(2, 2, gl.HALF_FLOAT, false, 16, 12);
    for (let i = 0; i < 3; i++) gl.enableVertexAttribArray(i);
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.indices);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(data, offset), gl.STATIC_DRAW);
    gl.bindVertexArray(null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
  }

  private upload(image: HTMLCanvasElement | ImageBitmap, wrap: number) {
    const gl = this.gl;
    const tex = gl.createTexture();
    if (!tex) throw new Error('No brush texture');
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, wrap);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, wrap);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
    try {
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
      gl.generateMipmap(gl.TEXTURE_2D);
      return tex;
    } catch (e) {
      gl.deleteTexture(tex);
      throw e;
    } finally {
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    }
  }

  private endBlend() {
    if (this.before && this.before.texture !== this.texture) this.gl.deleteTexture(this.before.texture);
    this.before = undefined;
  }

  beginBlend(from: Finish) {
    this.endBlend();
    this.before = { finish: { ...from }, texture: this.texture, aspect: this.aspect };
  }

  photo(image: HTMLCanvasElement | null) {
    const next = image ? this.upload(image, this.gl.MIRRORED_REPEAT) : null;
    if (this.before?.texture !== this.texture) this.gl.deleteTexture(this.texture);
    this.texture = next;
    this.aspect = image ? image.width / image.height : 0;
  }

  // 100% is a close view of the actual tuft. At the lower stop a brush at
  // broadside fits between the controls, with its point and cap clear of both.
  private scale(usable: number) {
    return Math.min(1, usable / 0.78) * 0.315 / (this.lip - this.tip);
  }

  minimum(usable: number) {
    const fit = usable / (this.scale(usable) * (this.length - this.tip + 2 * this.collar));
    return Math.max(0.01, Math.min(0.99, Math.floor(100 * fit) / 100));
  }

  private createSurface(width: number, height: number): Surface {
    const gl = this.gl;
    const target = new Target(gl, width, height, formats(gl).rgba8);
    for (const n of [...this.samples, 0]) {
      const fbo = n ? gl.createFramebuffer() : target.fbo;
      const color = n ? gl.createRenderbuffer() : null;
      const depth = gl.createRenderbuffer();
      if (fbo && depth && (color || !n)) {
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        if (color) {
          gl.bindRenderbuffer(gl.RENDERBUFFER, color);
          gl.renderbufferStorageMultisample(gl.RENDERBUFFER, n, gl.RGBA8, width, height);
          gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, color);
        }
        gl.bindRenderbuffer(gl.RENDERBUFFER, depth);
        if (n) gl.renderbufferStorageMultisample(gl.RENDERBUFFER, n, gl.DEPTH_COMPONENT24, width, height);
        else gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, width, height);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, depth);
        gl.bindRenderbuffer(gl.RENDERBUFFER, null);
        const complete = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        if (complete) return { target, fbo, color, depth };
      }
      if (n) gl.deleteFramebuffer(fbo);
      gl.deleteRenderbuffer(color);
      gl.deleteRenderbuffer(depth);
    }
    target.dispose();
    throw new Error('Brush framebuffer unavailable');
  }

  private release(surface?: Surface) {
    if (!surface) return;
    if (surface.color) this.gl.deleteFramebuffer(surface.fbo);
    this.gl.deleteRenderbuffer(surface.color);
    this.gl.deleteRenderbuffer(surface.depth);
    surface.target.dispose();
  }

  private render(f: Finish, camera: Camera, surface: Surface, blend = 1) {
    const gl = this.gl, { target } = surface;
    const lo = this.minimum(camera.usable);
    const zoom = Math.max(lo, Math.min(2, camera.zoom));
    const close = Math.min(1, (zoom - lo) / (1 - lo));
    const travel = camera.shelf?.progress ?? 1;
    // A single depth target survives the entire move. Project the selected
    // item's exact shelf size and camera, then move its centre to the ferrule.
    const start = (1 - travel) * (camera.shelf?.height ?? 0) * this.scale(0.99) * this.minimum(0.99);
    const span = Math.min(1, Math.abs(sideways(camera.rotation)) + 0.12);
    const fit = Math.min(1, camera.availableWidth / (camera.usable * span));
    const middle = (this.length + this.tip) / 2;
    const perspective = close * 0.72 / this.length;
    let scale = this.scale(camera.usable) * zoom * (fit + (1 - fit) * close);
    let shift = (this.lip - middle) * close;
    if (camera.bottom) {
      const bounds = aboveFold(camera.shelf?.goal ?? camera.rotation, (this.length - this.tip) / 2,
        this.collar, perspective, camera.usable, camera.availableWidth);
      shift = bounds.shift;
      scale = Math.min(scale, bounds.limit * Math.max(1, zoom));
    }
    const end = travel * scale, projected = start + end;
    const pivot = middle + shift * end / projected;
    const pixels = target.height * camera.stripScale * projected;
    gl.bindFramebuffer(gl.FRAMEBUFFER, surface.fbo);
    gl.disable(gl.SCISSOR_TEST);
    gl.clearColor(0, 0, 0, 0);
    gl.viewport(0, 0, target.width, target.height);
    gl.disable(gl.BLEND);
    gl.enable(gl.DEPTH_TEST);
    gl.depthMask(true);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.bindVertexArray(this.vao);
    const old = this.before;
    this.program.use().f4('frame', [2 * pixels / target.width, 2 * pixels / target.height, pivot, travel * perspective])
      .f2('paneEdge', camera.bottom ? projected / camera.bottom : 0, camera.right ? projected / camera.right : 0)
      .f4('turn', [Math.cos(camera.roll), Math.sin(camera.roll), this.start, 1 / (2 * Math.PI * this.radius)])
      .f4('rotation', camera.rotation)
      .f4('pattern', [f.zoom, f.shift, this.aspect, +!!this.texture]).i1('material', materials.indexOf(f.material))
      .f1('blend', old ? blend : 1).i1('previousMaterial', materials.indexOf(old?.finish.material ?? 'original'))
      .f4('previousPattern', old ? [old.finish.zoom, old.finish.shift, old.aspect, +!!old.texture] : [1, 0, 1, 0])
      .tex('previous', 2, old?.texture ?? this.atlas)
      .tex('picture', 0, this.texture ?? this.atlas).tex('atlas', 1, this.atlas);
    gl.drawElements(gl.TRIANGLES, this.count, gl.UNSIGNED_SHORT, 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindVertexArray(null);
    gl.disable(gl.DEPTH_TEST);
    if (surface.color) {
      const { width: w, height: h } = target;
      gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, target.fbo);
      gl.blitFramebuffer(0, 0, w, h, 0, 0, w, h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
      gl.invalidateFramebuffer(gl.READ_FRAMEBUFFER, [gl.COLOR_ATTACHMENT0, gl.DEPTH_ATTACHMENT]);
    }
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight);
    return target.tex;
  }

  draw(f: Finish, camera: Camera, width: number, height: number, blend = 1) {
    if (blend >= 1) this.endBlend();
    const k = Math.min(1, this.limit / Math.max(width, height));
    const w = Math.max(1, Math.round(width * k)), h = Math.max(1, Math.round(height * k));
    if (this.surface?.target.width !== w || this.surface.target.height !== h) {
      this.release(this.surface);
      this.surface = undefined;
      this.surface = this.createSurface(w, h);
    }
    return this.render(f, camera, this.surface, blend);
  }

  /** One readback on commit. The cursor and tray take a crop of the gallery picture. */
  picture(f: Finish) {
    const gl = this.gl;
    const w = 192, h = 1024, zoom = this.minimum(0.99);
    const surface = this.createSurface(w, h);
    const pixels = new ImageData(w, h);
    try {
      this.render(f, { rotation: upright, roll: 0, stripScale: 1, availableWidth: 2, usable: 0.99, zoom }, surface);
      gl.bindFramebuffer(gl.FRAMEBUFFER, surface.target.fbo);
      gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(pixels.data.buffer));
      if (gl.isContextLost()) throw new Error('Context lost');
    } finally {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      this.release(surface);
    }
    // MSAA boundary pixels are premultiplied; Canvas ImageData is straight RGBA.
    const bytes = pixels.data;
    for (let i = 3; i < bytes.length; i += 4) {
      if (!bytes[i] || bytes[i] === 255) continue;
      const k = 255 / bytes[i];
      bytes[i - 3] *= k; bytes[i - 2] *= k; bytes[i - 1] *= k;
    }
    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    canvas.getContext('2d')!.putImageData(pixels, 0, 0);
    const scale = h * this.scale(0.99) * zoom;
    const y = h / 2 + (this.start - (this.length + this.tip) / 2) * scale;
    return { canvas, y, width: 2 * this.radius * scale, height: (this.end - this.start) * scale };
  }

  dispose() {
    this.endBlend();
    const gl = this.gl;
    this.release(this.surface);
    gl.deleteVertexArray(this.vao);
    gl.deleteTexture(this.texture);
    gl.deleteTexture(this.atlas);
    gl.deleteBuffer(this.vertices);
    gl.deleteBuffer(this.indices);
  }
}
