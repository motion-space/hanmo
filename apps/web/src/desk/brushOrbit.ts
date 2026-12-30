// Camera coordinates match the Metal renderer: X down, Y right, Z towards
// the viewer. Unit quaternions avoid a dead spot when looking into the tip.
export type Rotation = [number, number, number, number];
export interface View { rotation: Rotation; zoom: number }
export const upright: Rotation = [0, 0, 0, 1];

function unit(x: number, y: number, z: number, w: number): Rotation {
  const n = Math.hypot(x, y, z, w);
  return [x / n, y / n, z / n, w / n];
}

function rotate([x, y, z, w]: Rotation, a: number, b: number, c: number): Rotation {
  const angle = Math.hypot(a, b, c);
  if (!angle) return [x, y, z, w];
  const k = Math.sin(angle / 2) / angle, s = Math.cos(angle / 2);
  return unit(s * x + k * (a * w + b * z - c * y),
    s * y + k * (b * w + c * x - a * z), s * z + k * (c * w + a * y - b * x),
    s * w - k * (a * x + b * y + c * z));
}

export function camera(inclination = 0): View {
  const angle = rotate(rotate(upright, 0.18, 0, 0), 0, 0.52, 0);
  return { rotation: inclination ? rotate(angle, 0, 0, inclination) : angle, zoom: 1 };
}

export const turn = (q: Rotation, dx: number, dy: number, twist = 0) => rotate(q, -dx / 100, dy / 100, -twist);

export function slerp(a: Rotation, b: Rotation, t: number): Rotation {
  if (t <= 0) return a;
  if (t >= 1) return b;
  const dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
  const angle = Math.acos(Math.min(1, Math.abs(dot)));
  const l = angle < 1e-5 ? 1 - t : Math.sin((1 - t) * angle);
  const r = (dot < 0 ? -1 : 1) * (angle < 1e-5 ? t : Math.sin(t * angle));
  return unit(l * a[0] + r * b[0], l * a[1] + r * b[1], l * a[2] + r * b[2], l * a[3] + r * b[3]);
}

// Interpolate angle and magnification over the same real time interval.
// Restart from the displayed pose if the user interrupts the return.
export function toward(start: View, end: View, fraction: number): View {
  if (fraction <= 0) return start;
  if (fraction >= 1) return end;
  const t = fraction ** 3 * (10 + fraction * (6 * fraction - 15));
  return { rotation: slerp(start.rotation, end.rotation, t), zoom: start.zoom * (end.zoom / start.zoom) ** t };
}

export const sideways = ([x, y, z, w]: Rotation) => 2 * (x * y + w * z);

// The two half-lengths project equally about this pivot, even with the
// handle pointed towards the viewer. Keep the nearer end's radius inside
// the available height and width, as in ToolModel.projection.
export function aboveFold(rotation: Rotation, half: number, radius: number, perspective: number, height: number, width: number) {
  const [x, y, z, w] = rotation;
  const down = 1 - 2 * (y * y + z * z), depthAxis = 2 * (x * z - w * y);
  const depth = 2 * half * perspective * depthAxis;
  const shift = half * depth / (1 + Math.hypot(1, depth));
  const near = half - Math.abs(shift);
  const limit = 0.5 * (1 - (near * Math.abs(depthAxis) + radius) * perspective) *
    Math.min(height / (near * Math.abs(down) + radius), width / (near * Math.abs(sideways(rotation)) + radius));
  return { shift, limit };
}

export function stripAngle(q: Rotation) {
  return -Math.atan2(sideways(q), 1 - 2 * (q[1] ** 2 + q[2] ** 2));
}
