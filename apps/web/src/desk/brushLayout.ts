import type { Rect } from '../gfx/compositor';

// The container's own buttons and the browser safe area can occupy the same
// space. Intersect their usable areas, never subtract a system bar twice.
export function brushLayout(clear: Rect, safe: Rect, fold?: Rect) {
  const x = Math.max(clear.x, safe.x), y = Math.max(clear.y, safe.y);
  const right = Math.min(clear.x + clear.w, safe.x + safe.w);
  const bottom = Math.min(clear.y + clear.h, safe.y + safe.h);
  const full = { x, y, w: Math.max(1, right - x), h: Math.max(1, bottom - y) };
  if (!fold || fold.x >= right || fold.y >= bottom || fold.x + fold.w <= x || fold.y + fold.h <= y) {
    return { preview: full };
  }
  const stacked = fold.w > fold.h;
  const middle = stacked ? fold.y + fold.h / 2 : fold.x + fold.w / 2;
  const gap = Math.max(22, (stacked ? fold.h : fold.w) / 2);
  const start = middle - gap, end = middle + gap;
  const first = stacked ? { ...full, h: start - y } : { ...full, w: start - x };
  const second = stacked ? { ...full, y: end, h: bottom - end } : { ...full, x: end, w: right - end };
  if (Math.min(first.w, second.w) < 280 || Math.min(first.h, second.h) < 240) {
    return { preview: first.w * first.h > second.w * second.h ? first : second };
  }
  return { preview: first, controls: second };
}

// Keep a flat shelf continuous. Only its detail needs the full height of
// a short, wide display, as on the native trial and share pages.
export function brushDetail(preview: Rect, controls?: Rect) {
  if (controls || preview.w < 600 || preview.w <= preview.h || preview.h >= 700) return { preview, controls };
  const w = Math.min(400, Math.max(300, preview.w * 0.36));
  return {
    preview: { ...preview, w: preview.w - w },
    controls: { ...preview, x: preview.x + preview.w - w, w },
  };
}

// A fold can appear without a resize. Listen only while the editor is open.
// CSS environment values are sampled on geometry changes, never on turns.
export class BrushWindow {
  private readonly across = matchMedia('(horizontal-viewport-segments: 2)');
  private readonly down = matchMedia('(vertical-viewport-segments: 2)');
  private safe?: Rect;
  private fold?: Rect;

  constructor(private invalidate: () => void) {
    addEventListener('resize', this.changed);
    this.across.addEventListener('change', this.changed);
    this.down.addEventListener('change', this.changed);
  }

  dispose() {
    removeEventListener('resize', this.changed);
    this.across.removeEventListener('change', this.changed);
    this.down.removeEventListener('change', this.changed);
  }

  private changed = () => {
    this.safe = undefined;
    this.invalidate();
  };

  measure(clear: Rect) {
    if (!this.safe) {
      const probe = document.createElement('div');
      probe.style.cssText = 'position:fixed;visibility:hidden;pointer-events:none;width:0;height:0;' +
        'margin:env(safe-area-inset-top,0px) env(safe-area-inset-right,0px) env(safe-area-inset-bottom,0px) env(safe-area-inset-left,0px);' +
        'padding:env(viewport-segment-top 0 1,0px) env(viewport-segment-right 0 0,0px) env(viewport-segment-bottom 0 0,0px) env(viewport-segment-left 1 0,0px)';
      document.body.appendChild(probe);
      const s = getComputedStyle(probe);
      const safeLeft = parseFloat(s.marginLeft) || 0, safeTop = parseFloat(s.marginTop) || 0;
      this.safe = {
        x: safeLeft, y: safeTop,
        w: innerWidth - safeLeft - (parseFloat(s.marginRight) || 0),
        h: innerHeight - safeTop - (parseFloat(s.marginBottom) || 0),
      };
      const x = parseFloat(s.paddingRight), right = parseFloat(s.paddingLeft);
      const y = parseFloat(s.paddingBottom), bottom = parseFloat(s.paddingTop);
      probe.remove();
      this.fold = this.across.matches && x > 0 && right >= x ? { x, y: 0, w: right - x, h: innerHeight }
        : this.down.matches && y > 0 && bottom >= y ? { x: 0, y, w: innerWidth, h: bottom - y } : undefined;
    }
    return brushLayout(clear, this.safe, this.fold);
  }
}
