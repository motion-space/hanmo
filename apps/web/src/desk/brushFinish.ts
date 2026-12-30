import { BRUSHES } from '@hanmo/core';
import { host } from '../host';

// This order is the material index in BrushFinish.h. Persist the name, not the index.
export const materials = ['original', 'rosewood', 'jade', 'lacquer', 'silver'] as const;
export interface Finish {
  material: typeof materials[number];
  zoom: number;
  shift: number;
}

export const original = (): Finish => ({ material: 'original', zoom: 1, shift: 0 });

interface Crop { y: number; width: number; height: number }
interface Picture { gallery: ImageBitmap; strip: HTMLCanvasElement }
const key = (id: string) => 'brush-finish-v1-' + id;
const pictures = new Map<string, { version: number; picture: Picture | null }>();
export const brushPicture = (id: string) => pictures.get(id);

async function bitmap(blob: Blob) {
  const url = URL.createObjectURL(blob);
  try {
    return await host.bitmapFromURL(url);
  } finally {
    URL.revokeObjectURL(url);
  }
}

// Flatten orientation, downsample once and drop EXIF before storing the picture.
export async function normalizePhoto(blob: Blob) {
  const image = await bitmap(blob);
  try {
    const ratio = Math.min(1, 1536 / Math.max(image.width, image.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(image.width * ratio));
    canvas.height = Math.max(1, Math.round(image.height * ratio));
    canvas.getContext('2d')!.drawImage(image, 0, 0, canvas.width, canvas.height);
    return canvas;
  } finally {
    image.close();
  }
}

const png = (canvas: HTMLCanvasElement) =>
  new Promise<Blob>((resolve, reject) => canvas.toBlob((blob) => blob ? resolve(blob) : reject(new Error('Image encoding failed')), 'image/png'));

function validate(finish: Finish, crop: Crop) {
  if (!materials.includes(finish.material) || ![finish.zoom, finish.shift].every(Number.isFinite)
    || finish.zoom < 0.5 || finish.zoom > 4 || Math.abs(finish.shift) > 1
    || ![crop.width, crop.height, crop.y].every(Number.isFinite)
    || !(crop.width > 0 && crop.width <= 192 && crop.y >= 0 && crop.height > 0 && crop.y + crop.height <= 1024)) {
    throw new Error('Invalid finish');
  }
}

// One durable record per brush. The desk only opens the recipe and the 192×1024 still,
// never the user's source texture. Offsets let IndexedDB return Blob slices directly.
async function record(id: string) {
  const blob = await host.db.getBlob(key(id));
  if (!blob) return null;
  if (blob.size < 8) throw new Error('Invalid finish');
  const [n, m] = new Uint32Array(await new Response(blob.slice(0, 8)).arrayBuffer());
  if (!n || !m || n > 1024 || 8 + n + m > blob.size) throw new Error('Invalid finish');
  const { finish, crop }: { finish: Finish; crop: Crop } = await new Response(blob.slice(8, 8 + n)).json();
  validate(finish, crop);
  return {
    finish, crop,
    gallery: blob.slice(8 + n, 8 + n + m, 'image/png'),
    photo: blob.slice(8 + n + m, blob.size, 'image/png'),
  };
}

async function picture(blob: Blob, crop: Crop): Promise<Picture> {
  const gallery = await bitmap(blob);
  try {
    const strip = document.createElement('canvas');
    strip.width = Math.ceil(crop.height);
    strip.height = Math.ceil(crop.width);
    const ctx = strip.getContext('2d')!;
    ctx.translate(0, strip.height);
    ctx.rotate(-Math.PI / 2);
    ctx.drawImage(gallery, (gallery.width - crop.width) / 2, crop.y, crop.width, crop.height, 0, 0, strip.height, strip.width);
    return { gallery, strip };
  } catch (e) {
    gallery.close();
    throw e;
  }
}

export async function loadFinish(id: string) {
  const r = await record(id);
  if (!r) return { finish: original(), photo: null };
  return { finish: r.finish, photo: r.photo.size ? await normalizePhoto(r.photo) : null };
}

// The shelf, cursor and desk should agree on the first frame after a reload.
// A save racing a cold read always owns the newer preview.
export async function loadBrushPictures() {
  await Promise.all(BRUSHES.map(async ({ id }) => {
    if (pictures.has(id)) return;
    try {
      const r = await record(id);
      const saved = r && await picture(r.gallery, r.crop);
      if (pictures.has(id)) { saved?.gallery.close(); return; }
      pictures.set(id, { version: saved ? 1 : 0, picture: saved });
    } catch (error) {
      console.warn('Brush picture not loaded', error);
    }
  }));
}

export async function saveFinish(id: string, finish: Finish, photo: HTMLCanvasElement | null, shot: (Crop & { canvas: HTMLCanvasElement }) | null) {
  let saved: Picture | null = null;
  if (shot) {
    const { canvas, ...crop } = shot;
    validate(finish, crop);
    const recipe = new TextEncoder().encode(JSON.stringify({ finish, crop }));
    const preview = await png(canvas);
    const data = new Blob([new Uint32Array([recipe.length, preview.size]), recipe, preview, ...(photo ? [await png(photo)] : [])]);
    saved = await picture(preview, crop);
    try {
      await host.db.putBlob(key(id), data);
    } catch (error) {
      saved.gallery.close();
      throw error;
    }
  } else {
    await host.db.deleteBlobs([key(id)]);
  }
  const old = pictures.get(id);
  old?.picture?.gallery.close();
  pictures.set(id, { version: (old?.version ?? 0) + 1, picture: saved });
}
