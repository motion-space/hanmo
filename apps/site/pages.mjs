// Page templates for the website. Each page is rendered once per locale by
// scripts/build-site.mjs; the copy lives in ./locales/*.mjs.

export const ORIGIN = 'https://hanmo.oooo.so';
const GITHUB = 'https://github.com/CatsJuice/hanmo';
const APP_STORE = 'https://apps.apple.com/app/id6842090017';
const HOST_PRIVACY = 'https://www.cloudflare.com/privacypolicy/';
const AIRBUILD = 'https://air.build';
const AIRBUILD_INVITE = 'ES634USG';

export const PAGES = [
  { id: 'home', path: '', render: home },
  { id: 'privacy', path: 'privacy/', render: privacy },
  { id: 'support', path: 'support/', render: support },
];

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const plain = (s) => String(s).replace(/<[^>]*>/g, '');

// ctx: { t, locale, locales, page, base, href(pageId, locale?) }
function head(ctx, { title, description, og }) {
  const { locale, locales, page, base } = ctx;
  const url = (l) => `${ORIGIN}/${l.path}${page.path}`;
  const root = locales[0];
  const alternates = locales
    .map((l) => `  <link rel="alternate" hreflang="${l.lang}" href="${url(l)}">`)
    .concat(`  <link rel="alternate" hreflang="x-default" href="${url(root)}">`)
    .join('\n');
  const ogTags = og
    ? `
  <meta property="og:type" content="website">
  <meta property="og:url" content="${url(locale)}">
  <meta property="og:site_name" content="${esc(ctx.t.siteName)}">
  <meta property="og:locale" content="${locale.og}">
${locales.filter((l) => l !== locale).map((l) => `  <meta property="og:locale:alternate" content="${l.og}">`).join('\n')}
  <meta property="og:title" content="${esc(title)}">
  <meta property="og:description" content="${esc(og.description)}">
  <meta property="og:image" content="${ORIGIN}/og.jpg">
  <meta property="og:image:width" content="1200">
  <meta property="og:image:height" content="630">
  <meta property="og:image:alt" content="${esc(og.imageAlt)}">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="${esc(title)}">
  <meta name="twitter:description" content="${esc(og.description)}">
  <meta name="twitter:image" content="${ORIGIN}/og.jpg">
`
    : '';
  return `<!doctype html>
<html lang="${locale.lang}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${esc(title)}</title>
${description ? `  <meta name="description" content="${esc(description)}">\n` : ''}  <meta name="theme-color" content="#f4f1ea" media="(prefers-color-scheme: light)">
  <meta name="theme-color" content="#1b1c1d" media="(prefers-color-scheme: dark)">
  <link rel="canonical" href="${url(locale)}">
${alternates}
  <script src="${base}lang.js"></script>
${ogTags}
  <link rel="icon" href="${base}favicon.ico" sizes="32x32">
  <link rel="icon" href="${base}img/icon-192.png" type="image/png" sizes="192x192">
  <link rel="apple-touch-icon" href="${base}apple-touch-icon.png">
  <link rel="manifest" href="${base}site.webmanifest">
  <link rel="stylesheet" href="${base}site.css">
</head>`;
}

const GLOBE = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3z"/></svg>';

// AirBuild's mark, flat. airbuild.js swaps it for a small acrylic one where WebGL is to be had.
const AIRBUILD_MARK = '<svg viewBox="0 0 360 360" aria-hidden="true"><path d="M125.999 0C144.901 0 154.352 0.000560582 161.572 3.67905C167.922 6.91477 173.085 12.0777 176.321 18.4282C179.999 25.6477 180 35.0988 180 54.0005V78.3795C180 78.5841 180.166 78.75 180.37 78.75C180.557 78.75 180.715 78.6096 180.739 78.4242C186.419 34.1861 224.217 0 270 0C319.706 0 360 40.2944 360 90C360 135.656 326.004 173.369 281.945 179.212C281.55 179.264 281.25 179.6 281.25 179.999C281.25 180.398 281.55 180.735 281.945 180.787C326.004 186.63 360 224.344 360 270C360 319.706 319.706 360 270 360C224.344 360 186.629 326.004 180.787 281.944C180.735 281.549 180.399 281.25 180 281.25C179.601 281.25 179.265 281.549 179.213 281.944C173.371 326.004 135.656 360 90 360C40.2944 360 0 319.706 0 270C0 224.217 34.1861 186.419 78.4242 180.739C78.6096 180.715 78.75 180.557 78.75 180.37C78.75 180.166 78.5841 180 78.3795 180H54.0005C35.0988 180 25.6477 179.999 18.4282 176.321C12.0777 173.085 6.91477 167.922 3.67905 161.572C0.000560582 154.352 0 144.901 0 125.999V54.0005C0 35.0988 0.000560582 25.6477 3.67905 18.4282C6.91477 12.0777 12.0777 6.91477 18.4282 3.67905C25.6477 0.000560582 35.0988 0 54.0005 0H125.999ZM157.5 112.5C141.749 112.5 133.872 112.5 127.856 115.565C122.564 118.262 118.262 122.564 115.565 127.856C112.5 133.872 112.5 141.749 112.5 157.5V202.5C112.5 218.251 112.5 226.128 115.565 232.144C118.262 237.436 122.564 241.738 127.856 244.435C133.872 247.5 141.749 247.5 157.5 247.5H202.5C218.251 247.5 226.128 247.5 232.144 244.435C237.436 241.738 241.738 237.436 244.435 232.144C247.5 226.128 247.5 218.251 247.5 202.5V157.5C247.5 141.749 247.5 133.872 244.435 127.856C241.738 122.564 237.436 118.262 232.144 115.565C226.128 112.5 218.251 112.5 202.5 112.5H157.5Z"/></svg>';

// The App Store's mark, in one color, for the download button.
const APP_STORE_MARK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8.8086 14.9194l6.1107-11.0368c.0837-.1513.1682-.302.2437-.4584.0685-.142.1267-.2854.1646-.4403.0803-.3259.0588-.6656-.066-.9767-.1238-.3095-.3417-.5678-.6201-.7355a1.4175 1.4175 0 0 0-.921-.1924c-.3207.043-.6135.1935-.8443.4288-.1094.1118-.1996.2361-.2832.369-.092.1463-.175.2979-.259.4492l-.3864.6979-.3865-.6979c-.0837-.1515-.1667-.303-.2587-.4492-.0837-.1329-.1739-.2572-.2835-.369-.2305-.2353-.5233-.3857-.844-.429a1.4181 1.4181 0 0 0-.921.1926c-.2784.1677-.4964.426-.6203.7355-.1246.311-.1461.6508-.066.9767.038.155.0962.2984.1648.4403.0753.1564.1598.307.2437.4584l1.248 2.2543-4.8625 8.7825H2.0295c-.1676 0-.3351-.0007-.5026.0092-.1522.009-.3004.0284-.448.0714-.3108.0906-.5822.2798-.7783.548-.195.2665-.3006.5929-.3006.9279 0 .3352.1057.6612.3006.9277.196.2683.4675.4575.7782.548.1477.043.296.0623.4481.0715.1675.01.335.009.5026.009h13.0974c.0171-.0357.059-.1294.1-.2697.415-1.4151-.6156-2.843-2.0347-2.843zM3.113 18.5418l-.7922 1.5008c-.0818.1553-.1644.31-.2384.4705-.067.1458-.124.293-.1611.452-.0785.3346-.0576.6834.0645 1.0029.1212.3175.3346.583.607.7549.2727.172.5891.2416.9013.1975.3139-.044.6005-.1986.8263-.4402.1072-.1148.1954-.2424.2772-.3787.0902-.1503.1714-.3059.2535-.4612L6 19.4636c-.0896-.149-.9473-1.4704-2.887-.9218m20.5861-3.0056a1.4707 1.4707 0 0 0-.779-.5407c-.1476-.0425-.2961-.0616-.4483-.0705-.1678-.0099-.3352-.0091-.503-.0091H18.648l-4.3891-7.817c-.6655.7005-.9632 1.485-1.0773 2.1976-.1655 1.0333.0367 2.0934.546 3.0004l5.2741 9.3933c.084.1494.167.299.2591.4435.0837.131.1739.2537.2836.364.231.2323.5238.3809.8449.4232.3192.0424.643-.0244.9217-.1899.2784-.1653.4968-.4204.621-.7257.1246-.3072.146-.6425.0658-.9641-.0381-.1529-.0962-.2945-.165-.4346-.0753-.1543-.1598-.303-.2438-.4524l-1.216-2.1662h1.596c.1677 0 .3351.0009.5029-.009.1522-.009.3007-.028.4483-.0705a1.4707 1.4707 0 0 0 .779-.5407A1.5386 1.5386 0 0 0 24 16.452a1.539 1.539 0 0 0-.3009-.9158Z"/></svg>';

// Two sheets, for copying, and the tick that takes their place once it is done.
const COPY = '<svg class="sheets" viewBox="0 0 16 16" aria-hidden="true"><rect x="5.5" y="5.5" width="8" height="8" rx="2"/><path d="M10.5 3.2v-.2a1.5 1.5 0 0 0-1.5-1.5H4A2.5 2.5 0 0 0 1.5 4v5A1.5 1.5 0 0 0 3 10.5h.2"/></svg><svg class="tick" viewBox="0 0 16 16" aria-hidden="true"><path d="M3.5 8.5l3 3 6-7"/></svg>';

function langMenu(ctx, cls = '') {
  const { locale, locales, page } = ctx;
  const items = locales
    .map((l) => {
      const cur = l === locale ? ' aria-current="page"' : '';
      return `<li><a href="${ctx.href(page.id, l)}" hreflang="${l.lang}" lang="${l.lang}" data-lang="${l.code}"${cur}>${l.name}</a></li>`;
    })
    .join('');
  return `<details class="lang${cls ? ` ${cls}` : ''}"><summary aria-label="${esc(ctx.t.language)}">${GLOBE}<span>${locale.name}</span></summary><ul>${items}</ul></details>`;
}

function footer(ctx, links) {
  return `    <footer>
      <span>© 2026 Cats Juice</span>
      <span class="sp"></span>
${links.map(([id, label]) => `      <a href="${ctx.href(id)}">${label}</a>`).join('\n')}
    </footer>`;
}

function innerHeader(ctx) {
  const { t, base } = ctx;
  return `  <header class="wrap head">
    <a class="bar" href="${ctx.href('home')}"><img src="${base}img/icon-192.png" alt="">${t.brand}</a>
    ${langMenu(ctx)}
  </header>`;
}

function home(ctx) {
  const { t, base } = ctx;
  const h = t.home;
  return `${head(ctx, { title: h.title, description: h.description, og: { description: h.ogDescription, imageAlt: h.ogImageAlt } })}
<body>
  ${langMenu(ctx, 'top')}
  <main class="wrap">
    <section class="hero">
      <span class="built-with-wrap">
        <a class="built-with" href="${AIRBUILD}" target="_blank" rel="noopener">${AIRBUILD_MARK}<span>${h.builtWith}</span></a>
        <span class="invite"><span class="invite-card">${h.invite} <code class="invite-code">${AIRBUILD_INVITE}</code><button type="button" class="invite-copy" aria-label="${esc(h.copyInvite)}" data-copied="${esc(h.copied)}">${COPY}</button></span></span>
      </span>
      <img class="icon" src="${base}img/icon-192.png" alt="" width="96" height="96">
      <h1${ctx.locale.cjkTitle ? '' : ' lang="zh-CN"'}>翰墨</h1>
      <p class="en">Hanmo</p>
      <p class="lede">${h.lede}</p>
      <div class="actions">
        <a class="btn primary" href="${APP_STORE}">${APP_STORE_MARK}${h.download}</a>
        <a class="btn quiet" href="${base}app/">${h.write}</a>
      </div>
      <p class="note">${h.note}</p>
    </section>
  </main>

  <figure class="stage">
    <div class="ipad">
      <span class="cam" aria-hidden="true"></span>
      <div class="screen">
        <picture>
          <source srcset="${base}img/gallery-dark.webp" media="(prefers-color-scheme: dark)">
          <img src="${base}img/gallery-light.webp" alt="${esc(h.galleryAlt)}" width="2360" height="1640" loading="eager" decoding="async">
        </picture>
        <div class="status" aria-hidden="true">
          <span>9:41</span><span class="date">${h.date}</span>
          <span class="sp"></span>
          <svg viewBox="0 0 18 12"><rect x="0" y="8" width="3" height="4" rx=".7"/><rect x="5" y="5.5" width="3" height="6.5" rx=".7"/><rect x="10" y="3" width="3" height="9" rx=".7"/><rect x="15" y="0" width="3" height="12" rx=".7"/></svg>
          <svg viewBox="0 0 16 12"><path d="M1.2 4.4a9.8 9.8 0 0 1 13.6 0M3.8 7a6.1 6.1 0 0 1 8.4 0" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"/><circle cx="8" cy="10" r="1.6"/></svg>
          <span class="batt"><i></i></span>
        </div>
      </div>
    </div>
  </figure>

  <main class="wrap">
    <ul class="points">
${h.points.map(([b, text]) => `      <li><b>${b}</b>${text}</li>`).join('\n')}
    </ul>

${footer(ctx, [['privacy', t.privacy], ['support', t.support]])}
  </main>
${liveApp(`${base}app/?embed`, t.siteName)}
  <script type="module" src="${base}airbuild.js"></script>
</body>
</html>
`;
}

// The iPad holds a picture of the gallery; once the page has loaded and the browser is idle, the
// real web app loads behind it (app/?embed, laid out at iPad size and scaled to fit) and takes its
// place when it has drawn its first screen. Without WebGL2, or on a data saver, the picture stays.
function liveApp(src, title) {
  return `  <script>
    (() => {
      const screen = document.querySelector('.screen');
      const net = navigator.connection;
      if (!screen || !window.WebGL2RenderingContext || (net && (net.saveData || /2g/.test(net.effectiveType)))) return;
      const W = 1180, H = 820;
      let frame;
      const fit = () => {
        frame.style.transform = \`scale(\${screen.clientWidth / W})\`;
        // The app sizes its canvas by how large it is shown.
        frame.contentWindow?.dispatchEvent(new Event('resize'));
      };
      const boot = () => {
        if (frame) return;
        frame = document.createElement('iframe');
        frame.src = ${JSON.stringify(src)};
        frame.title = ${JSON.stringify(title)};
        frame.width = W;
        frame.height = H;
        frame.addEventListener('load', fit);
        screen.insertBefore(frame, screen.querySelector('.status'));
        fit();
        new ResizeObserver(fit).observe(screen);
      };
      addEventListener('message', (e) => {
        if (!frame || e.source !== frame.contentWindow) return;
        if (e.data?.type === 'hanmo:ready') screen.classList.add('live');
        // The desk and playback go full screen, under no status bar.
        else if (e.data?.type === 'hanmo:screen') screen.classList.toggle('bare', e.data.name !== 'gallery');
      });
      const idle = window.requestIdleCallback || ((f) => setTimeout(f, 300));
      const start = () => idle(boot, { timeout: 3000 });
      if (document.readyState === 'complete') start();
      else addEventListener('load', start, { once: true });
      // Reaching for it boots it straight away.
      screen.addEventListener('pointerenter', boot, { once: true });
    })();
  </script>`;
}

function privacy(ctx) {
  const { t } = ctx;
  const p = t.privacyPage;
  const fill = (s) => s.replace('{host}', HOST_PRIVACY).replace('{support}', ctx.href('support'));
  const list = (items) => `    <ul>\n${items.map((li) => `      <li>${li}</li>`).join('\n')}\n    </ul>`;
  return `${head(ctx, { title: `${t.privacy} — ${t.siteName}`, description: plain(p.intro) })}
<body>
${innerHeader(ctx)}
  <main class="wrap doc">
    <h1>${t.privacy}</h1>
    <p class="meta">${p.effective}</p>

    <p>${p.intro}</p>

    <h2>${p.noCollectTitle}</h2>
${list(p.noCollect)}

    <h2>${p.storageTitle}</h2>
${list(p.storage)}

    <h2>${p.purchaseTitle}</h2>
${list(p.purchase)}

    <h2>${p.hostingTitle}</h2>
    <p>${fill(p.hosting)}</p>

    <h2>${p.childrenTitle}</h2>
    <p>${p.children}</p>

    <h2>${p.changesTitle}</h2>
    <p>${fill(p.changes)}</p>

${footer(ctx, [['home', t.home.nav], ['support', t.support]])}
  </main>
</body>
</html>
`;
}

function support(ctx) {
  const { t } = ctx;
  const s = t.supportPage;
  return `${head(ctx, { title: `${t.support} — ${t.siteName}`, description: `${plain(s.meta)} — ${plain(s.intro)}` })}
<body>
${innerHeader(ctx)}
  <main class="wrap doc">
    <h1>${t.support}</h1>
    <p class="meta">${s.meta}</p>

    <p>${s.intro}</p>
    <p><a class="btn primary" href="${GITHUB}/issues/new">${s.button}</a></p>
    <p>${s.tip}</p>

    <h2>${s.faqTitle}</h2>

${s.faq.map(([q, a]) => `    <p><b>${q}</b><br>${a}</p>`).join('\n\n')}

${footer(ctx, [['home', t.home.nav], ['privacy', t.privacy]])}
  </main>
</body>
</html>
`;
}
