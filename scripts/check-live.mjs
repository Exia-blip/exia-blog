#!/usr/bin/env node
/**
 * 线上体检：一次把「能用」层面的硬指标全过一遍。
 *
 * 和 perf-vitals.mjs 分工不同：那个测浏览器里的 LCP/CLS/INP，
 * 这个只用 fetch 打 HTTP，验证那些用户不会报障、但一旦坏了很难察觉的东西：
 *   时区显示、字符编码、404 语义与缓存、HEAD 与 GET 的 ETag 一致性、
 *   缩略图缓存策略、阻塞脚本。
 *
 * 用法：
 *   node scripts/check-live.mjs                       # 默认读 wrangler.jsonc 的 SITE_ORIGIN
 *   node scripts/check-live.mjs https://shturl.cc     # 换域名
 */
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { SITE_ORIGIN } from './site-origin.mjs';
import { themeCssTag } from '../src/settings.js';

/* 默认主题跟着配置走：纸韵没有独立 CSS，其余皮肤有一份直出 link。
   判据里不许写死某个 id —— 换主题那天，写死的判据就是假红或假绿。 */
const DEFAULT_THEME = (readFileSync(new URL('../wrangler.jsonc', import.meta.url), 'utf8')
  .match(/"SITE_THEME"\s*:\s*"([a-z0-9-]+)"/) || [])[1] || 'paper';

/* 目标地址只有一个真源：wrangler.jsonc 的 SITE_ORIGIN（见 scripts/site-origin.mjs）。
   以前这里写死 miu.sryze.cc，2026-11-29 换主域那天就得回来改第二处 ——
   而「换域名只改一行」这句承诺只有在脚本也跟着走时才成立。 */
const ORIGIN = (process.argv[2] || process.env.LIVE_ORIGIN || SITE_ORIGIN).replace(/\/$/, '');

let pass = 0;
let fail = 0;
const failed = [];
const ok = (name, cond, extra = '') => {
  if (cond) {
    pass++;
    console.log(`  ok   ${name}${extra ? '  ' + extra : ''}`);
  } else {
    fail++;
    failed.push(name);
    console.log(`  FAIL ${name}${extra ? '  ' + extra : ''}`);
  }
};

/* 首页带一个 cache-buster：边缘缓存 s-maxage 300，
   刚部署完直接打正式 URL 会拿到上一版 HTML，然后得到一堆「明明是刚修过的」FAIL。
   这个参数不改变页面内容（列表接口忽略未知 query），只让缓存 key 变掉。 */
const BUST = `/cb=${Date.now()}`;

const get = async (path, opts = {}) => {
  const url = ORIGIN + (path === '/' ? `/?${BUST.slice(1)}` : path);
  const res = await fetch(url, { redirect: 'manual', ...opts });
  const body = opts.head ? '' : await res.text();
  return { res, body, h: res.headers };
};

/* 动态 HTML 必须带 cache-buster。原来只有首页带 BUST：刚部署完 /series、
   /archive、文章页还可能命中上一版的边缘缓存，体检等于在测旧代码 ——
   新增断言会假红，旧断言会假绿。静态资源（CSS/JS/图片）不能加，
   否则测的就不是用户实际走的那条缓存路径了。 */
const bustUrl = (path) => {
  const i = path.indexOf('?');
  const base = i < 0 ? path : path.slice(0, i);
  const q = i < 0 ? '' : path.slice(i + 1) + '&';
  return `${base}?${q}cb=${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
};
const page = (path, opts = {}) => get(bustUrl(path), opts);

console.log(`\n${ORIGIN}\n`);

/* ---------- 1. 域名与可达性 ---------- */
{
  let res;
  try {
    res = await fetch(ORIGIN + '/', { redirect: 'manual' });
  } catch (e) {
    console.log(`  FAIL 域名不可达：${e.message}`);
    process.exit(1);
  }
  ok('首页可达', res.status === 200 || res.status === 304, `HTTP ${res.status}`);
}

/* ---------- 2. 字符编码 ---------- */
{
  const { res, body, h } = await get('/');
  const ct = h.get('content-type') || '';
  /* text/html 的 charset 有两条路：HTTP 头，或者文档里的 <meta charset>。
     Cloudflare 会把 `text/html; charset=utf-8` 规范化成 `text/html`
     （HTML 规范就是这么定的：text/html 的编码由 BOM 和 meta 决定，
     头里的 charset 参数本来就被废弃了）。所以这里要求的是「至少有一条」。 */
  ok('编码声明存在（头或 meta）', /charset=utf-8/i.test(ct) || /<meta\s+charset=["']?utf-8/i.test(body), ct);
  ok('HTML 有 <meta charset>', /<meta\s+charset=["']?utf-8/i.test(body));
  ok('没有替换字符 U+FFFD', !body.includes('\uFFFD'));
  ok('中文正常（首页 >200 字）', (body.match(/[\u4e00-\u9fff]/g) || []).length > 200);
  const latin = (body.match(/[ÃÂ][\u0080-\u00BF]/g) || []).length;
  ok('没有 latin1 二次解码痕迹', latin === 0, latin ? `${latin} 处` : '');
}

/* ---------- 3. 404 ---------- */
{
  const p = `/__check_${Date.now()}`;
  const { res, body, h } = await get(p);
  ok('未知路径回 404（不是 200）', res.status === 404, `HTTP ${res.status}`);
  ok('404 是自定义页', /<title>404/.test(body));
  ok('404 不让收录（meta）', /<meta\s+name=["']robots["'][^>]*noindex/i.test(body));
  ok('404 不让收录（头）', /noindex/i.test(h.get('x-robots-tag') || ''));
  ok('404 页带返回入口', /回到首页/.test(body) || /href="\/"/.test(body));
  /* 404 也是读者会落到的页面，键盘用户同样需要跳过导航。
     这两条连同下面的「无内联 style」守住上一轮把 404 从内联壳迁出的改动。 */
  ok('404 有跳到正文链接', /class="skip-link"[^>]*href="#main"/.test(body));
  ok('404 有 main 落点', /<main\b[^>]*id="main"/.test(body));
  ok('404 样式已外链（无内联 style）', !/<style\b/.test(body));
  const cc = h.get('cache-control') || '';
  ok('404 缓存不超过 1 分钟', !/s-maxage=(\d{3,})/.test(cc), cc);
  // 文章 slug 不存在
  const p404 = await get('/p/__nope__');
  ok('/p/不存在 回 404', p404.res.status === 404, `HTTP ${p404.res.status}`);
}

/* ---------- 4. 时区（显示层）---------- */
{
  // 从 sitemap 拿一篇真文章
  const { body: sm } = await page('/sitemap.xml');
  const locs = [...sm.matchAll(/<loc>[^<]*\/p\/([^<]+)<\/loc>/g)].map((m) => m[1]);
  ok('sitemap 有文章', locs.length > 0, `${locs.length} 篇`);
  if (locs.length) {
    const { body } = await page(`/p/${locs[0]}`);
    const m = body.match(/class="sep-dot">(\d{4}-\d{2}-\d{2})</);
    const d = m ? m[1] : '';
    ok('文章页有发布日期', /^\d{4}-\d{2}-\d{2}$/.test(d), d);
    // 机器读的时间必须是带时区的 ISO；给人看的必须是北京日期
    const ld = body.match(/"datePublished":"([^"]+)"/);
    if (ld) ok('JSON-LD datePublished 是带时区 ISO', /(Z|[+-]\d{2}:\d{2})$/.test(ld[1]), ld[1]);
    const meta = body.match(/article:published_time" content="([^"]+)"/);
    if (meta) ok('og published_time 带时区', /(Z|[+-]\d{2}:\d{2})$/.test(meta[1]), meta[1]);
  }
}

/* ---------- 5. HEAD 与 GET 的 ETag 必须一致 ---------- */
{
  for (const path of ['/', '/archive']) {
    // GET 与 HEAD 必须打同一个 URL，否则比的是两个缓存键
    const url = bustUrl(path);
    const g = await get(url);
    const { h: hh } = await get(url, { head: true });
    const ge = g.h.get('etag');
    const he = hh.get('etag');
    ok(`HEAD 与 GET 的 ETag 一致 ${path}`, ge && ge === he, `${ge} vs ${he}`);
  }
}

/* ---------- 6. 304 协商 ---------- */
{
  const first = await get('/');
  const etag = first.h.get('etag');
  if (etag) {
    const again = await get('/', { headers: { 'if-none-match': etag } });
    /* 部署后 s-maxage=300 窗口内两次 GET 可能撞到不同版本的副本，ETag 不匹配就
       回整页 200，连带让下面两条一起红。把期望/实得 ETag 打出来，当场就能区分
       「副本漂移的时序假红」和「etagHit / maybe304 的真回归」。 */
    const gotEtag = again.h.get('etag') || '无';
    const diag = again.res.status === 304
      ? 'HTTP 304'
      : `HTTP ${again.res.status} / 期望 ${etag} / 实得 ${gotEtag}`;
    ok('带 If-None-Match 回 304', again.res.status === 304, diag);
    ok('304 没有 body', again.body === '');
    ok('304 不带新 nonce 的 CSP', !/nonce-/.test(again.h.get('content-security-policy') || ''));

    /* 漂移探测：部署后 s-maxage=300 窗口内，第 6 节的两次 GET 也可能落不同副本，
       各自算出的 ETag 不同。304 响应常被 CF 剥掉 ETag，所以再取一次无协商 GET
       独立比对：只认「ETag 集合是否唯一」，不依赖 304 是否带 ETag。 */
    const seen = new Set([etag]);
    if (again.res.status !== 304 && gotEtag !== '无') seen.add(gotEtag);
    const probe = await get('/');
    seen.add(probe.h.get('etag') || '无');
    ok('第 6 节 GET 无 ETag 漂移', seen.size === 1, [...seen].join(' / '));
  } else {
    ok('首页有 ETag', false);
  }
}

/* ---------- 7. 图片链路 ---------- */
{
  const { body } = await get('/');
  const imgs = [...body.matchAll(/<img[^>]*>/g)].map((m) => m[0]);
  ok('列表图有 width/height', imgs.length > 0 && imgs.every((t) => /width="\d+"/.test(t) && /height="\d+"/.test(t)), `${imgs.length} 张`);
  /* 预设封面（/thumbs/*.webp）本来就只有一份，没什么可协商的；要验的是
     作者自己传的图有没有 avif/webp 候选。原来这条直接扫首页，等于赌「首页
     恰好有一篇带配图的文章」—— 那篇被设成 hidden 或者掉到第二页，就是一条假红。
     改成先问接口有没有 /img/ 封面，有才验。 */
  const list = await (await fetch(ORIGIN + '/api/posts?page=1&size=50')).json();
  /* [P-097] 别拿首页当夹具：接口给的是全库前 50 篇，首页只渲染第 1 页 10 篇。
     本地库里唯一一篇自带封面的文章排第 12，首页没有 <picture> 是页面划分的结果，
     不是协商标记丢了。直接打那篇文章的页面，测「有自带图的文章」这个命题本身。 */
  const own = (list.posts || []).find((p) => /^\/img\//.test(p.cover || ''));
  if (own) {
    const ownBody = (await page('/p/' + own.slug)).body;
    ok('自有封面走 avif/webp 协商', /<picture><source type="image\/avif"/.test(ownBody), own.slug);
  } else {
    ok('自有封面走 avif/webp 协商', true, '当前列表里没有 /img/ 封面的公开文章，跳过');
  }

  // 缩略图缓存必须与「带版本号」对齐：带了 v 就该 immutable
  const thumb = (body.match(/["'](\/(?:thumbs|illustrations)\/[^"']+)["']/) || [])[1];
  if (thumb) {
    const { h } = await get(thumb);
    const cc = h.get('cache-control') || '';
    ok('缩略图带版本号', /\?v=/.test(thumb), thumb);
    ok('缩略图一年强缓存', /immutable/.test(cc), cc);
    ok('缩略图 MIME 正确', /image\//.test(h.get('content-type') || ''), h.get('content-type'));
  }
  // 原图与变体：必须从「自带封面的那篇文章」取地址。
  // 从首页正文里随便 grep 一个 /img/ 会抓到页头头像（本地实测抓到的是 brand-avatar），
  // 拿头像去问 avif 变体，得到的当然是回退的原图 —— 判据测错了对象。
  if (own) {
    const cover = own.cover.split('?')[0];
    const orig = await get(cover);
    ok('原图可达', orig.res.status === 200, `${orig.res.status} ${orig.h.get('content-type')}`);
    ok('原图 immutable', /immutable/.test(orig.h.get('cache-control') || ''));
    const av = await get(cover + '.avif');
    ok('avif 变体可用', av.res.status === 200 && /avif/.test(av.h.get('content-type') || ''), av.h.get('content-type'));
  } else {
    ok('原图可达', true, '没有自带封面，跳过');
    ok('原图 immutable', true, '没有自带封面，跳过');
    ok('avif 变体可用', true, '没有自带封面，跳过');
  }
}

/* ---------- 8. 阻塞资源 ---------- */
{
  const { body } = await get('/');
  /* 整标签匹配。只匹配到 src= 为止的话，"defer" 在 src 后面，
     每条都会被判成阻塞脚本 —— 这个错误我第一版就犯过。 */
  const scripts = [...body.matchAll(/<script\b[^>]*>/g)]
    .map((m) => m[0])
    .filter((t) => /\bsrc=["']/.test(t))
    .map((t) => ({ tag: t, src: (t.match(/src=["']([^"']+)/) || [])[1] }));
  const blocking = scripts.filter((s) => !/\b(defer\b|\basync\b)/.test(s.tag) && !/type=["']module["']/.test(s.tag));
  ok('没有 parser-blocking 外链脚本', blocking.length === 0, blocking.map((b) => b.src).join(', '));
  /* document.write 在解析期插入样式或脚本，解析器必须停下等它执行完 ——
     它比普通阻塞脚本更糟：连后面的 HTML 都排不出来。主题样式表已经改成
     服务端直出，这条断言防它被改回去。 */
  ok('页面里没有 document.write', !/document\.write\s*\(/.test(body));
  ok('所有外链脚本都带版本号', scripts.every((s) => /\?v=/.test(s.src)), scripts.map((s) => s.src).join(', '));

  /* 只认真正会发起子资源请求的标签：<script src>、<link rel=stylesheet/preload>、
     <img/iframe/video src>。原来扫所有 (src|href) 外链，把页脚 GitHub 这种 <a href>
     导航链接也算成子资源 —— 点才跳转、首屏不下载，不该让「无第三方子资源」误报。 */
  const subRes = [
    ...[...body.matchAll(/<script\b[^>]*\bsrc=["'](https?:\/\/[^"']+)/gi)].map((m) => m[1]),
    ...[...body.matchAll(/<link\b[^>]*\brel=["'](?:stylesheet|preload|preconnect|modulepreload)["'][^>]*\bhref=["'](https?:\/\/[^"']+)/gi)].map((m) => m[1]),
    ...[...body.matchAll(/<(?:img|iframe|video|source)\b[^>]*\bsrc=["'](https?:\/\/[^"']+)/gi)].map((m) => m[1]),
  ];
  const third = subRes.map((u) => new URL(u).host).filter((h) => !ORIGIN.includes(h));
  ok('首屏没有第三方子资源', third.length === 0, [...new Set(third)].join(', '));
}

/* ---------- 8.5 模板里不能漏出注释 ----------
 * 在 return `…` 的模板字符串中间写 /* 说明 *\/ ，JS 不会报错，它会老老实实
 * 把那段当成文本节点输出到页面上 —— 语法检查、类型检查、单元测试全部通过，
 * 只有打开页面才看得见。剥掉 <style>/<script> 再看，才不会误伤真正的 CSS 注释。 */
{
  const pages = ['/', '/archive', '/p/post-brfy5'];
  const leaked = [];
  for (const path of pages) {
    const { body } = await page(path);
    const text = body
      .replace(/<style[\s\S]*?<\/style>/gi, '')
      .replace(/<script[\s\S]*?<\/script>/gi, '')
      .replace(/<!--[\s\S]*?-->/g, '');
    const m = text.match(/\/\*[\s\S]{0,80}?\*\//g);
    if (m) leaked.push(`${path}: ${m[0].slice(0, 50).replace(/\s+/g, ' ')}`);
  }
  ok(`页面正文里没有漏出的注释（抽 ${pages.length} 页）`, leaked.length === 0, leaked.join(' | '));
}

/* ---------- 9. 图片出口：类型必须落在白名单里 ----------
 * /img/ 的 content-type 来自 R2 元数据，而元数据在上传时由客户端写入 —— 它是一份
 * 声明，不是事实。一旦某一环把它写成 text/html，同源导航就能执行其中的脚本。
 * 这里验的不是「图片能不能显示」，而是「出口有没有把不可信类型降级掉」。 */
{
  const home = (await get('/')).body;
  /* 首页头几篇不一定有正文配图，往下翻几篇再定样本 */
  const slugs = [...new Set([...home.matchAll(/href="(\/p\/[^"]+)"/g)].map((m) => m[1]))].slice(0, 5);
  let imgs = [];
  for (const p of slugs) {
    const art = (await page(p)).body;
    imgs = [...new Set([...art.matchAll(/<img[^>]+src="(\/img\/[^"]+)"/g)].map((m) => m[1]))].slice(0, 8);
    if (imgs.length) break;
  }
  if (imgs.length) {
    const ALLOWED = /^image\/(png|jpeg|webp|avif|gif|svg\+xml)$/;
    const bad = [];
    for (const src of imgs) {
      const r = await fetch(ORIGIN + src);
      const ct = (r.headers.get('content-type') || '').split(';')[0];
      if (!ALLOWED.test(ct)) bad.push(`${src} -> ${ct || '(空)'}`);
      const rj = r.headers.get('x-img-rejected');
      if (rj) bad.push(`${src} 被降级(${rj})`);
      if (ct === 'image/svg+xml' && !/sandbox/.test(r.headers.get('content-security-policy') || '')) {
        bad.push(`${src} 是 svg 却没有沙箱`);
      }
    }
    ok(`图片类型全在白名单（抽 ${imgs.length} 张）`, bad.length === 0, bad.join('; '));
  } else {
    console.log('  --   跳过后端图片检查：最近 5 篇文章都没有 /img/ 配图');
  }
}

/* ---------- 9.6 资源提示与多档图片 ----------
 * 这两块都是「改坏了也不报错、只是白做」的类型：
 *   - Link: rel=preload 没了，页面照样能开，只是 103 永远不触发，CSS 晚几百毫秒才开下载
 *   - srcset 里的档位地址不存在，浏览器会选中它然后靠 serveImage 回退到全尺寸，
 *     页面不裂，但用户多下了几百 KB —— 从外面完全看不出来
 */
{
  /* 样本要覆盖全部公开文章，不能只翻首页 —— 有正文图的往往是最早那几篇，
     首页按时间倒序排在最后，翻不到就永远「跳过」，这条检查等于没写。 */
  let slugs = [];
  try {
    const list = await (await fetch(`${ORIGIN}/api/posts?size=50`)).json();
    slugs = (list.posts || []).map((x) => `/p/${encodeURIComponent(x.slug)}`);
  } catch {}
  if (!slugs.length) {
    const home = (await get('/')).body;
    slugs = [...new Set([...home.matchAll(/href="(\/p\/[^"]+)"/g)].map((m) => m[1]))];
  }
  ok('能取到文章样本（多档图片检查需要）', slugs.length > 0, `${slugs.length} 篇`);

  let linkHeader = '';
  let multi = null;
  for (const p of slugs) {
    const r = await get(`${p}?b=${Date.now()}${Math.random().toString(36).slice(2, 6)}`);
    const lh = r.h.get('link') || '';
    const m = [...new Set([...r.body.matchAll(/srcset="(\/img\/[^"]+?\.w\d{3,4}\.(?:avif|webp)) \d+w/g)].map((x) => x[1]))];
    /* 只认纯 CSS 那份 link 头就错了：首图 preload 只在带图的文章上出现，
       取到第一篇没图文章的头，会把「有多档 preload」误报成失败。 */
    if (m.length && !multi) {
      multi = { path: p, urls: m };
      linkHeader = lh;
    }
    if (!linkHeader) linkHeader = lh;
    if (linkHeader && multi) break;
  }

  /* 公开文章里目前一张多档图都没有 —— 那批测试图所在的文章一篇是 hidden、
     一篇是私密。hidden 那篇仍可直连访问，拿它当固定夹具；
     哪天它被删了，这里会退回「跳过」而不是误报失败。
     必须在断言之前探：首图 preload 只出现在带图的文章上。 */
  if (!multi) {
    const probe = await get(`/p/post-brfy5?b=${Date.now()}`);
    const m = [...new Set([...probe.body.matchAll(/srcset="(\/img\/[^"]+?\.w\d{3,4}\.(?:avif|webp)) \d+w/g)].map((x) => x[1]))];
    if (m.length) {
      multi = { path: '/p/post-brfy5', urls: m };
      linkHeader = probe.h.get('link') || linkHeader;
    }
  }

  /* 103 的触发条件就是响应里这个头。没有它，Cloudflare 那边开不开 Early Hints 都一样 */
  ok(
    '文章页带 Link 预加载头（103 的触发条件）',
    /rel=preload/.test(linkHeader) && /style\.css/.test(linkHeader),
    linkHeader.slice(0, 90) || '(没有 link 头)'
  );
  /* 首图的 preload 必须带 imagesrcset：只写死一个 URL 的话，手机会白下 1200 那张，
     高 DPR 桌面会拿到 480 的糊图 —— 页面看着没问题，LCP 反而更差。 */
  ok(
    '首图 preload 带 imagesrcset/imagesizes 多档',
    /rel=preload; as=image/.test(linkHeader) && /imagesrcset="[^"]+ \d+w/.test(linkHeader) && /imagesizes="[^"]+"/.test(linkHeader),
    linkHeader.slice(0, 200)
  );
  /* 页面源码里不该出现 githubusercontent：可见 <img> 早就代理了，
     漏的两次在 __SITE__.avatar 和 JSON-LD 的 author.image —— 都是看不见的地方。 */
  const gh = [...(await get(`/?b=${Date.now()}`)).body.matchAll(/https:\/\/avatars\.githubusercontent\.com\/[^"\\ <]+/g)];
  ok('页面源码无 githubusercontent 外链（含 __SITE__ 与 JSON-LD）', gh.length === 0, gh.slice(0, 2).join(' | '));

  if (!multi) {
    console.log('  --   当前公开文章里没有带宽度档的正文图，跳过 srcset 实物校验');
  } else {
    ok(`正文图有多档 srcset（${multi.path}）`, multi.urls.length >= 2);
    /* 抽两个档位真发一次请求：地址写错、档位没产出，都会在这里露出来 */
    const probes = multi.urls.slice(0, 2);
    const bad = [];
    for (const u of probes) {
      const r = await fetch(ORIGIN + u);
      const ct = (r.headers.get('content-type') || '').split(';')[0];
      const want = /\.avif$/.test(u) ? 'image/avif' : 'image/webp';
      /* 回退是允许的（老图没重转过），但至少要落到图片类型上而不是 404/HTML */
      if (!/^image\//.test(ct)) bad.push(`${u} -> ${ct || '(空)'}`);
      else if (ct !== want && !r.headers.get('x-img-fallback')) bad.push(`${u} -> ${ct}（既不是 ${want} 也没标回退）`);
    }
    ok('srcset 里的档位地址能取到图片', bad.length === 0, bad.join('; '));
  }
}

/* ---------- 相关推荐 ---------- */
{
  // 固定夹具：worker-cron-friend-check 有 4 标签、非系列，相关推荐与上下篇应共存；
  // post-brfy5 无标签无栏目，整块不该渲染（空壳占版面是回归）。
  const withTags = await page('/p/worker-cron-friend-check');
  const cards = [...withTags.body.matchAll(/class="rel"[^>]*>/g)].map((_, i) => i);
  ok('有标签文章渲染相关推荐区块', withTags.body.includes('class="post-related"'));
  ok('相关推荐最多 3 张卡', cards.length > 0 && cards.length <= 3, `实际 ${cards.length} 张`);
  const relHrefs = [...withTags.body.matchAll(/class="rel"[^>]*href="(\/p\/[^"]+)"/g)].map((m) => m[1]);
  ok('相关推荐链接格式正确', relHrefs.length === cards.length && relHrefs.every((u) => /^\/p\/[^/]+$/.test(u)));
  ok('相关推荐不含当前文章', !relHrefs.includes('/p/worker-cron-friend-check'));
  // 赋值顺序回归：worker-render-549-to-96 是 log 栏目，与本篇 4 个标签全中；
  // 若 post.tags 没在 rankRelated 之前赋值，共同标签数恒为 0，跨栏目这篇进不来，
  // 前三会退化成纯 tools 栏目文章。这条只有排序真按标签交集走才会过。
  ok('跨栏目同标签文章排第一（标签交集真生效）',
    relHrefs[0] === '/p/worker-render-549-to-96', `实际第一张 ${relHrefs[0]}`);
  const noTags = await page('/p/post-brfy5');
  ok('无标签无栏目文章不渲染相关推荐', !noTags.body.includes('class="post-related"'));
}

/* ---------- 系列页：手搓壳的四项线上守门 ----------
 * test-seo-series.mjs 在源码层锁住了这些约束；这里验的是线上真的吐出来了 ——
 * 静态断言过、Worker 里换个返回值，只有线上体检能抓到。
 * 这页以前 OG/Twitter 整块缺失、CSS/JS 裸引用、还带一段内联 style。 */
{
  const idx = await page('/series');
  /* 默认主题直出后，系列页也有 ${DEFAULT_THEME}.css 这条 link。
     只验 style.css + boot.js 时，主题 CSS 漏戳版本号的假绿没人抓。 */
  const stamped = (b) =>
    /href="\/style\.css\?v=[^"]+"/.test(b) &&
    /src="\/boot\.js\?v=[^"]+"/.test(b) &&
    (themeCssTag(DEFAULT_THEME) === '' || b.includes(themeCssTag(DEFAULT_THEME)));

  ok('系列页有 OG 标题与站点名',
    /<meta property="og:title" content="[^"]+"/.test(idx.body) &&
    /<meta property="og:site_name" content="[^"]+"/.test(idx.body));
  ok('系列页有 Twitter 富卡片',
    /<meta name="twitter:card" content="summary_large_image"/.test(idx.body) &&
    /<meta name="twitter:image" content="[^"]+"/.test(idx.body));
  ok('系列页 OG 图走同源 1200×630 默认卡',
    idx.body.includes(`content="${ORIGIN}/og-default.jpg"`) &&
    /og:image:width" content="1200"/.test(idx.body) &&
    /og:image:height" content="630"/.test(idx.body));
  ok('系列总览资源带部署版本戳', stamped(idx.body));
  ok('系列总览样式已外链（无内联 style）', !/<style\b/.test(idx.body));
  ok('系列总览有 skip-link 与 main 落点',
    /class="skip-link"[^>]*href="#main"/.test(idx.body) && /<main\b[^>]*id="main"/.test(idx.body));

  // 两处 seriesShell 调用，总览过了不代表详情也过了
  const href = (idx.body.match(/href="(\/series\/[^"]+)"/) || [])[1];
  if (href) {
    const detail = await page(href.replace(/&amp;/g, '&'));
    ok('系列详情资源带部署版本戳', stamped(detail.body));
    ok('系列详情样式已外链（无内联 style）', !/<style\b/.test(detail.body));
  } else {
    ok('能取到系列详情样本', false);
  }
}

/* ---------- RSS 封面 enclosure ---------- */
{
  const rss = await get('/rss.xml?cb=' + Date.now());
  const enc = [...rss.body.matchAll(/<enclosure url="([^"]+)" length="(\d+)" type="([^"]+)"\/>/g)];
  ok('RSS item 带封面 enclosure', enc.length > 0, `${enc.length} 个`);
  ok('enclosure URL 同源绝对地址', enc.length > 0 && enc.every((m) => m[1].startsWith(ORIGIN + '/')));
  ok('enclosure type 是合法图片 MIME', enc.length > 0 && enc.every((m) => /^image\/(png|webp|jpeg|avif|gif)$/.test(m[3])));
  ok('enclosure 不破坏原有 item 字段', rss.body.includes('<content:encoded>') && rss.body.includes('<dc:creator>'));
}

/* ---------- SRI + immutable 静态资源 ----------
   这一组验的是「浏览器会不会真的去校验」：
   光有 integrity 属性不够，值必须与线上字节对得上；
   光有 ?v= 不够，头部得真是 immutable，否则一年强缓存是句空话。
   算摘要是整段体检里唯一一次读字节，值得 —— 别的手段都验不出「值写错了」。 */
{
  const { body: html } = await get('/');
  const link = html.match(/<link[^>]+href="(\/style\.css\?v=[^"]+)"[^>]*>/);
  const script = html.match(/<script[^>]+src="(\/boot\.js\?v=[^"]+)"[^>]*>/);
  ok('style.css 带内容哈希版本号', !!link && /\?v=[0-9a-f]{10}["']/.test(link[0]), link ? link[1] : '没找到');
  ok('boot.js 带内容哈希版本号', !!script && /\?v=[0-9a-f]{10}["']/.test(script[0]), script ? script[1] : '没找到');
  ok('style.css 带 integrity', !!link && /integrity="sha384-[A-Za-z0-9+/=]+"/.test(link[0]));
  ok('boot.js 带 integrity', !!script && /integrity="sha384-[A-Za-z0-9+/=]+"/.test(script[0]));
  ok('同源资源不加 crossorigin', !!link && !/crossorigin/i.test(link[0]));

  // 关键一条：拿线上真实字节复算 sha384，与 HTML 里写的比对
  if (link && /integrity="(sha384-[^"]+)"/.test(link[0])) {
    const want = link[0].match(/integrity="(sha384-[^"]+)"/)[1];
    const r = await fetch(ORIGIN + link[1]);
    const buf = Buffer.from(await r.arrayBuffer());
    const got = 'sha384-' + createHash('sha384').update(buf).digest('base64');
    ok('style.css 的 integrity 与线上字节一致', got === want, got === want ? '' : `HTML=${want.slice(0, 24)}… 实际=${got.slice(0, 24)}…`);
    ok('带 v 的 CSS 返回 immutable', /immutable/.test(r.headers.get('cache-control') || ''), r.headers.get('cache-control') || '');
    ok('带 v 的 CSS 强缓存一年', /max-age=31536000/.test(r.headers.get('cache-control') || ''));
  }
  // 不带 v 的请求不该被当成 immutable（否则改了样式永远刷不出来）
  const plain = await fetch(ORIGIN + '/style.css');
  ok('无 v 的 CSS 不给 immutable', !/immutable/.test(plain.headers.get('cache-control') || ''), plain.headers.get('cache-control') || '');

  /* 默认主题换成独立皮肤后，HTML 里直出的 stylesheet 从 1 条变 2 条。
     上面那一组只挑 style.css 复算字节：主题 CSS 的 integrity 写错时浏览器会整张拒收、
     首帧退回裸 :root，而体检全绿。2026-11-30 的 preload 对账补的是地址，
     这里补的是字节 —— 所有直出 stylesheet 走同一套，不按文件名挑。 */
  const sheets = [...html.matchAll(/<link\b[^>]*\brel="stylesheet"[^>]*>/gi)]
    .map((m) => m[0])
    .map((tag) => ({ tag, href: (tag.match(/href="([^"]+)"/) || [])[1] || '' }));
  const stampBad = sheets.filter((s) =>
    !/\?v=[0-9a-f]{10}["']/.test(s.tag) || !/integrity="sha384-[A-Za-z0-9+/=]+"/.test(s.tag));
  ok('所有直出样式表都带内容哈希 + integrity',
    sheets.length > 0 && stampBad.length === 0,
    stampBad.map((s) => s.href).join(', ') || `${sheets.length} 条`);
  const corsBad = sheets.filter((s) => /crossorigin/i.test(s.tag));
  ok('所有直出样式表都不加 crossorigin', corsBad.length === 0, corsBad.map((s) => s.href).join(', '));

  const badDigest = [];
  const badCache = [];
  for (const s of sheets) {
    const want = (s.tag.match(/integrity="(sha384-[^"]+)"/) || [])[1];
    if (!want || !s.href.includes('?v=')) continue;
    const r = await fetch(ORIGIN + s.href);
    const buf = Buffer.from(await r.arrayBuffer());
    const got = 'sha384-' + createHash('sha384').update(buf).digest('base64');
    if (got !== want) badDigest.push(`${s.href}: HTML=${want.slice(0, 16)}… 实际=${got.slice(0, 16)}…`);
    const cc = r.headers.get('cache-control') || '';
    if (!/immutable/.test(cc) || !/max-age=31536000/.test(cc)) badCache.push(`${s.href}: ${cc}`);
  }
  ok('所有直出样式表的 integrity 与线上字节一致', badDigest.length === 0, badDigest.join(' | '));
  ok('所有带 v 的样式表 immutable + 一年强缓存', badCache.length === 0, badCache.join(' | '));
}

/* ---------- 103 Early Hints：preload 必须与 HTML 同址 ----------

   这条是 2026-11 补的：preload 一度还在用部署号（?v=<部署 UUID>），
   而 HTML 里的 href 已经是内容哈希 —— 两个 URL 差一个字符串，浏览器就当两个资源，
   103 提前下的那份全程没人用，冷访问白下一遍 121KB 的 CSS，还会被边缘各缓存一份。
   两者必须逐字符相等，这条断言就是守它。 */
{
  const { h, body } = await get('/');
  const link = h.get('link') || '';
  /* 2026-11-30 默认换成玻璃后 Link 头多了第二条 CSS preload。旧判据只验 style.css，
     主题 CSS 的 preload 与 HTML href 差一个字符串就没人抓 —— 和原事故同一形状。
     这里验「HTML 里每条直出 stylesheet ↔ Link 头里每条 as=style preload」双向集合。 */
  const preloads = [...link.matchAll(/<([^>]+)>;\s*rel=preload[^,]*\bas=style/gi)].map((m) => m[1]);
  const sheets = [...body.matchAll(/<link\b([^>]*\brel="stylesheet"[^>]*)>/gi)]
    .map((m) => (m[1].match(/href="([^"]+)"/) || [])[1])
    .filter(Boolean);
  const missing = sheets.filter((u) => !preloads.includes(u));
  const extra = preloads.filter((u) => !sheets.includes(u));
  ok('响应头带 style.css 的 preload', preloads.some((u) => u.includes('/style.css?v=')), link.slice(0, 160));
  ok(
    '所有 CSS preload 与 HTML href 逐字符一致',
    sheets.length > 0 && missing.length === 0 && extra.length === 0,
    missing.length || extra.length
      ? `HTML 里没预载=${missing.join(',')}；预载不在 HTML=${extra.join(',')}`
      : `样式表 ${sheets.length} 条 / 预载 ${preloads.length} 条`
  );
  /* 默认皮肤必须直出，否则首帧要等脚本切主题；脚本被拦就退回纸韵。 */
  const defaultSkin = themeCssTag(DEFAULT_THEME) !== '';
  ok(
    '默认主题的 CSS 直出且与预载同址',
    !defaultSkin || sheets.some((u) => u.includes(`/theme/${DEFAULT_THEME}.css?v=`) && preloads.includes(u)),
    defaultSkin ? `默认 ${DEFAULT_THEME} 应有独立 link` : `默认 ${DEFAULT_THEME} 内联，无独立 link`
  );
}

/* ---------- 10. 安全与缓存头 ---------- */
{
  const { h } = await get('/');
  ok('有 CSP', !!h.get('content-security-policy'));
  ok('CSP 带 nonce', /nonce-/.test(h.get('content-security-policy') || ''));
  ok('HSTS', !!h.get('strict-transport-security'));
  ok('x-content-type-options', h.get('x-content-type-options') === 'nosniff');
  /* 这两条守「代码里设了、边缘也真的发出来了」。
     test-headers 验的是 securityHeaders() 的返回值，纯函数；如果哪天
     CF 边缘把某个头吃掉（或 Worker 挂头之后又覆写），纯函数测试看不出来。 */
  ok('[P-024] x-xss-protection 为 0', h.get('x-xss-protection') === '0');
  ok('[P-023] X-Frame-Options 为 DENY', (h.get('x-frame-options') || '').toUpperCase() === 'DENY');
  ok('[P-023] Referrer-Policy 不是 unsafe-url', !/unsafe-url/i.test(h.get('referrer-policy') || ''));
  ok('[P-025] CSP 的 object-src 为 none', /object-src 'none'/.test(h.get('content-security-policy') || ''));
  ok('HTML 不做浏览器长缓存', !/max-age=[1-9]\d{2,}/.test((h.get('cache-control') || '').split('s-maxage')[0]));
}

/* ---------- 11. 新增公开入口与后台门禁 ----------

   七项功能上线后这批路由还没有体检覆盖：llms.txt 是给 AI 爬虫的索引，
   一旦把未来稿/待审稿漏进去就是提前剧透；后台页则必须匿名一律 401。 */
{
  const { res, body, h } = await get('/llms.txt');
  ok('/llms.txt 返回 200', res.status === 200, `HTTP ${res.status}`);
  ok('/llms.txt 是纯文本', /text\/plain/.test(h.get('content-type') || ''), h.get('content-type') || '');

  const { body: sitemap } = await get('/sitemap.xml');
  const inSitemap = new Set([...sitemap.matchAll(/\/p\/([a-z0-9-]+)/g)].map((m) => m[1]));
  const inLlms = [...body.matchAll(/\/p\/([a-z0-9-]+)/g)].map((m) => m[1]);
  ok('/llms.txt 列了文章', inLlms.length > 0, `${inLlms.length} 篇`);
  ok(
    '/llms.txt 的每篇都在 sitemap 里（不提前剧透未来稿）',
    inLlms.length > 0 && inLlms.every((s) => inSitemap.has(s)),
    inLlms.filter((s) => !inSitemap.has(s)).join(', ')
  );

  for (const p of ['/admin', '/admin/review', '/admin/audit', '/admin/history', '/admin/friends', '/admin/comments', '/admin/media']) {
    const r = await fetch(ORIGIN + p, { method: 'HEAD', redirect: 'manual' });
    ok(`${p} 匿名不可达`, r.status === 401 || r.status === 302, `HTTP ${r.status}`);
  }
}

/* ---------- 12. 标题卡与 og:image（P-039 / P-040 / P-041）

   代码里算得对，不等于分享出去能看：posts.cover 指向一张已经被删的卡片，
   页面照样 200、og:image 照样有值，抓图工具拿到的是 404 —— 分享卡片上是空白。
   这一组只验「线上真取到的那张图」：取得到、MIME 对、尺寸和页面声明的一致。

   P-040 的另一半是负断言：作者自传封面尺寸未知，页面**不该**标 width/height。
   标错了平台按错的框裁，比不标更差。 */
{
  const metaOf = (html, prop) => {
    const a = new RegExp(`<meta[^>]+(?:property|name)=["']${prop}["'][^>]*content=["']([^"']*)["']`, 'i');
    const b = new RegExp(`<meta[^>]+content=["']([^"']*)["'][^>]*(?:property|name)=["']${prop}["']`, 'i');
    const m = html.match(a) || html.match(b);
    return m ? m[1] : '';
  };

  const png = (buf) =>
    buf.length >= 24 && buf.readUInt32BE(0) === 0x89504e47 && buf.readUInt32BE(4) === 0x0d0a1a0a
      ? { w: buf.readUInt32BE(16), h: buf.readUInt32BE(20) }
      : null;
  const jpeg = (buf) => {
    if (buf.length < 4 || buf.readUInt16BE(0) !== 0xffd8) return null;
    let i = 2;
    while (i + 9 < buf.length) {
      if (buf[i] !== 0xff) {
        i++;
        continue;
      }
      const m = buf[i + 1];
      if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) {
        return { w: buf.readUInt16BE(i + 7), h: buf.readUInt16BE(i + 5) };
      }
      if (m === 0xd8 || m === 0xd9 || (m >= 0xd0 && m <= 0xd7) || m === 0x01) {
        i += 2;
        continue;
      }
      i += 2 + buf.readUInt16BE(i + 2);
    }
    return null;
  };
  /* WebP 尺寸：RIFF/WEBP + VP8(lossy) / VP8L(lossless) / VP8X(extended)。
     标题卡 2026-12-20 起换 WebP，og 断言要能解真字节。 */
  const webp = (buf) => {
    if (buf.length < 30 || buf.toString('ascii', 0, 4) !== 'RIFF' || buf.toString('ascii', 8, 12) !== 'WEBP') return null;
    const chunk = buf.toString('ascii', 12, 16);
    if (chunk === 'VP8 ') {
      const p = 20;
      if (buf[p + 3] !== 0x9d || buf[p + 4] !== 0x01 || buf[p + 5] !== 0x2a) return null;
      return { w: buf.readUInt16LE(p + 6) & 0x3fff, h: buf.readUInt16LE(p + 8) & 0x3fff };
    }
    if (chunk === 'VP8L') {
      const b = buf.slice(21, 25);
      return { w: (b[0] | ((b[1] & 0x3f) << 8)) + 1, h: (((b[1] >> 6) | (b[2] << 2) | ((b[3] & 0xf) << 10))) + 1 };
    }
    if (chunk === 'VP8X') return { w: 1 + buf.readUIntLE(24, 3), h: 1 + buf.readUIntLE(27, 3) };
    return null;
  };

  const { body: listRaw } = await get(bustUrl('/api/posts?page=1&size=50'));
  let list = [];
  try {
    list = JSON.parse(listRaw).posts || [];
  } catch {}
  ok('列表接口可取（og 断言的前提）', list.length > 0, `${list.length} 篇`);

  /* P-039：列表缩略图逐张取。列表就是这个接口喂的，这里 404 等于首页一列裂图。
     2026-12-22 夜读分工后，页面真正渲染的是 display_cover（/illustrations/），
     cover 仍是分享卡（/cards/）或预设图；两条链路都要验，不能只验其中一条。 */
  const coverOfPost = (p) => String(p.cover || '');
  const displayOfPost = (p) => String(p.display_cover || coverOfPost(p));
  ok('[P-DISPLAY] 列表接口逐篇带 display_cover',
    list.length > 0 && list.every((p) => typeof p.display_cover === 'string' && p.display_cover.trim()),
    `${list.filter((p) => String(p.display_cover || '').trim()).length}/${list.length} 篇`);
  const covers = list.slice(0, 20).flatMap((p) => [coverOfPost(p), displayOfPost(p)]);
  ok('每篇都有封面地址（不为空）', covers.length > 0 && covers.every((c) => c.trim()), `${covers.length} 条`);
  const broken = [];
  for (const c of new Set(covers)) {
    if (!c) continue;
    let u;
    try {
      u = new URL(c, ORIGIN).toString();
    } catch {
      broken.push(`${c} 不是合法 URL`);
      continue;
    }
    try {
      const r = await fetch(u, { method: 'HEAD', signal: AbortSignal.timeout(8000) });
      if (!r.ok) broken.push(`${c} → HTTP ${r.status}`);
      else if (!/^image\//i.test(r.headers.get('content-type') || '')) {
        broken.push(`${c} → ${r.headers.get('content-type')}`);
      }
    } catch (e) {
      broken.push(`${c} → ${e.message}`);
    }
  }
  ok('[P-039] 列表封面全部取得到且是图片', broken.length === 0, broken.slice(0, 3).join('; ') || `${covers.length} 张`);

  /* 抽最新 4 篇看文章页：不同封面类型混在里头，三种分支都能被走到 */
  const sample = list.slice(0, 4).map((p) => p.slug).filter(Boolean);
  ok('文章页样本不为零', sample.length > 0, sample.join(', '));

  let seenCard = 0;
  let seenPreset = 0;
  for (const slug of sample) {
    const { body: html } = await page(`/p/${slug}`);
    /* 标题卡只准出现在 og / twitter / JSON-LD，正文 <img> 一旦直出就跟 HTML 标题读两遍。 */
    ok(`[P-DISPLAY] ${slug} 页面 <img> 不直出 /cards/`, !/<img[^>]+src=["'][^"']*\/cards\//.test(html));
    const img = metaOf(html, 'og:image');
    const tw = metaOf(html, 'og:image:type');
    const ww = metaOf(html, 'og:image:width');
    const hh = metaOf(html, 'og:image:height');

    if (!img) {
      ok(`[P-040] ${slug} 有 og:image`, false, '(没有)');
      continue;
    }
    let abs;
    try {
      abs = new URL(img);
    } catch {
      ok(`[P-040] ${slug} 的 og:image 是绝对 URL`, false, img);
      continue;
    }
    ok(`[P-040] ${slug} 的 og:image 与站点同源`, abs.origin === new URL(ORIGIN).origin, abs.origin);

    const isCard = /^\/cards\/.+\.webp$/.test(abs.pathname);
    const isAuto = /^\/thumbs\/auto-\d\.jpg$/.test(abs.pathname);
    if (isCard) seenCard++;
    if (isAuto) seenPreset++;

    let r;
    let buf;
    try {
      r = await fetch(abs.toString(), { signal: AbortSignal.timeout(10000) });
      buf = Buffer.from(await r.arrayBuffer());
    } catch (e) {
      ok(`[P-041] ${slug} 的 og:image 取得到`, false, e.message);
      continue;
    }
    ok(`[P-041] ${slug} 的 og:image 取得到`, r.ok, `HTTP ${r.status}`);

    const size = isCard ? webp(buf) : isAuto ? jpeg(buf) : null;
    const want = isCard ? { w: 1200, h: 630 } : isAuto ? { w: 1200, h: 784 } : null;
    if (want) {
      ok(
        `[P-041] ${slug} 分享图实际 ${want.w}×${want.h}`,
        !!size && size.w === want.w && size.h === want.h,
        size ? `实际 ${size.w}×${size.h}` : '解析不出尺寸'
      );
      ok(
        `[P-040] ${slug} 声明的尺寸与实际一致`,
        ww === String(want.w) && hh === String(want.h) && tw === (isCard ? 'image/webp' : 'image/jpeg'),
        `声明 ${ww}×${hh} ${tw || '(无 type)'}`
      );
    } else {
      /* 作者自传封面：尺寸未知 → 页面不该标任何尺寸/类型 */
      ok(
        `[P-040] ${slug} 自传封面不标尺寸`,
        !ww && !hh && !tw,
        `声明 ${ww || '-'}×${hh || '-'} ${tw || '(无 type)'}`
      );
    }
  }
  ok('[P-040] 样本里至少命中一张标题卡或预设图', seenCard + seenPreset > 0, `卡 ${seenCard} / 预设 ${seenPreset}`);
  console.log(`  ·    封面类型样本：标题卡 ${seenCard}，预设图 ${seenPreset}`);

  /* 夜读分工：列表/头图用无字插画 + HTML 标题，烧录标题的 /cards/ 只做 og/RSS。
     以前 P-039 只验 shapePost 给的 cover，真正渲染的 display_cover 坏了也全绿。 */
  const homeHtml = (await page('/')).body;
  /* 只认真实渲染路径：首页 HTML 内嵌了 Pjax 卡片模板，src 是 ${esc(...)} 占位符，
     不能算进展示图集合，否则「没带 ?v=」这条会假红。 */
  const cardImgs = [...homeHtml.matchAll(/<img class="thumb"[^>]+src="(\/illustrations\/[^"]+)"/g)].map((m) => m[1]);
  const slugOfIll = (u) => (u.match(/\/illustrations\/([^"?]+)\.webp/) || [])[1] || '';
  ok('[P-DISPLAY] 首页每张卡走带版本号的独立无字插画',
    cardImgs.length > 0 &&
      cardImgs.every((u) => /^\/illustrations\/[^"?]+\.webp\?v=/.test(u)) &&
      new Set(cardImgs.map(slugOfIll)).size === cardImgs.length,
    `${new Set(cardImgs.map(slugOfIll)).size}/${cardImgs.length} 唯一`);
  ok('[P-DISPLAY] 首页 <img> 不直出烧录标题卡', !/<img[^>]+src=["'][^"']*\/cards\//.test(homeHtml));
  /* 首页内嵌了 Pjax 卡片模板与头图赋值；只验 SSR 出图不够，
     翻页/搜索重绘一旦退回 /cards/ 就会闪回烧录标题的双标题卡。 */
  const pjaxCard = (homeHtml.match(/function card\(p\)\s*\{[\s\S]*?\n\}/) || [])[0] || '';
  const pjaxThumbSrc = (pjaxCard.match(/<img class="thumb"[^>]+src="([^"]+)"/) || [])[1] || '';
  const pjaxFeatSrc = (homeHtml.match(/\.hf-img'\)[\s\S]{0,160}?img\.src\s*=\s*([^;]+);/) || [])[1] || '';
  const isDisplayExpr = (expr) => /display_cover|displayCover\(/.test(expr) && !/\/cards\//.test(expr);
  ok('[P-DISPLAY] 首页 Pjax 卡片模板走 display_cover', !!pjaxThumbSrc && isDisplayExpr(pjaxThumbSrc), pjaxThumbSrc);
  ok('[P-DISPLAY] 首页 Pjax 头图赋值走 display_cover', !!pjaxFeatSrc && isDisplayExpr(pjaxFeatSrc), pjaxFeatSrc);
  const badShow = [];
  for (const u of new Set(cardImgs)) {
    try {
      const r = await fetch(ORIGIN + u, { method: 'HEAD', signal: AbortSignal.timeout(8000) });
      const ct = r.headers.get('content-type') || '';
      if (!r.ok || !/^image\/webp$/i.test(ct) || !/immutable/.test(r.headers.get('cache-control') || '')) {
        badShow.push(`${u} → ${r.status} ${ct}`);
      }
    } catch (e) {
      badShow.push(`${u} → ${e.message}`);
    }
  }
  ok('[P-DISPLAY] 首页展示插画全 200 + WebP + immutable',
    badShow.length === 0, badShow.slice(0, 3).join('; ') || `${new Set(cardImgs).size} 张`);
  if (cardImgs.length) {
    const buf = Buffer.from(await (await fetch(ORIGIN + cardImgs[0], { signal: AbortSignal.timeout(10000) })).arrayBuffer());
    const sz = webp(buf);
    ok('[P-DISPLAY] 首页展示插画实际 1200×630',
      !!sz && sz.w === 1200 && sz.h === 630, sz ? `${sz.w}×${sz.h}` : '解析不出尺寸');
  }
  const ccBad = [];
  for (const [label, u] of [
    ['/cards/', (list.find((p) => /^\/cards\/.+\.webp$/.test(p.cover || '')) || {}).cover],
    ['/thumbs/', (list.find((p) => /^\/thumbs\/.+\.webp$/.test(p.cover || '')) || {}).cover],
    ['/illustrations/', (list.find((p) => /^\/illustrations\/.+\.webp$/.test(p.display_cover || '')) || {}).display_cover],
  ]) {
    if (!u) continue;
    try {
      const r = await fetch(new URL(u, ORIGIN).toString(), { method: 'HEAD', signal: AbortSignal.timeout(8000) });
      const cc = r.headers.get('cache-control') || '';
      if (!/max-age=86400/.test(cc) || !/stale-while-revalidate=/.test(cc)) ccBad.push(`${label} → ${cc}`);
    } catch (e) {
      ccBad.push(`${label} → ${e.message}`);
    }
  }
  ok('[P-DISPLAY] cards/thumbs/illustrations 无 v 给一天 + swr', ccBad.length === 0, ccBad.join('; '));
}

/* ---------- 13. 分页边界与规范地址（P-042）

   越界页码以前返回 200 的空列表，canonical 还自指 `?page=99` —— 于是
   /?page=2..999、/cat/x?page=2..999 是无限多张可索引的空页，每张都自称规范地址。
   爬虫顺着分页链就能一路收进去；工具不报警，页面看着也正常。

   两条规则：页码超出末页 → 404；page=1 与归档页的 page 不进 canonical。
   归档页的 page 本来就不参与查询，留着它只是给同一份内容多发几个地址。 */
{
  const canon = (html) => (html.match(/<link rel="canonical" href="([^"]+)"/) || [])[1] || '';

  const p1 = await page('/?page=1');
  ok('[P-042] 首页 ?page=1 归一到根路径', canon(p1.body) === `${ORIGIN}/`, canon(p1.body));

  const p2 = await page('/?page=2');
  ok(
    '[P-042] 第 2 页保留页码（分页不能全塌回首页）',
    p2.res.status === 200 && canon(p2.body) === `${ORIGIN}/?page=2`,
    `HTTP ${p2.res.status} ${canon(p2.body)}`
  );

  const far = await page('/?page=999');
  ok('[P-042] 首页越界页码 404（不是 200 空列表）', far.res.status === 404, `HTTP ${far.res.status}`);
  ok('[P-042] 越界页不再是 200 的空列表', !/还没有文章|这个栏目下还没有文章/.test(far.body), '404 页里出现了列表空态');

  const arch = await page('/archive?page=9');
  ok('[P-042] 归档页的 page 不进 canonical', canon(arch.body) === `${ORIGIN}/archive`, canon(arch.body));

  const cat = await page('/cat/log?page=999');
  ok('[P-042] 栏目页越界页码 404', cat.res.status === 404, `HTTP ${cat.res.status}`);
}

/* ---------- 14. 分段计时头（P-049）

   这个头的用途是"以后排查不用再 wrangler tail"。它自己要是悄悄没了，
   下次真慢的时候会以为"这次看起来正常"，比从来没有更糟。所以线上得有，
   而且得是能解析的格式。

   注意边缘缓存命中的响应不经过 Worker，也就没有这个头 —— 所以先绕缓存
   打一发（`?cb=`），再核。命中缓存的那发没有头是正常的，不是失败。 */
{
  const raw = async (p) => {
    const res = await fetch(ORIGIN + p, { headers: { 'cache-control': 'no-cache' } });
    return { res, st: res.headers.get('server-timing') || '', ct: res.headers.get('content-type') || '' };
  };

  const home = await raw(`/?cb=${Date.now()}`);
  ok('[P-049] 首页带 Server-Timing', !!home.st, home.st || '缺失（缓存命中也可能没有，绕缓存仍缺就是没打）');
  ok(
    '[P-049] 三段俱全且可解析（db / app / total）',
    /db;dur=[\d.]+/.test(home.st) && /app;dur=[\d.]+/.test(home.st) && /total;dur=[\d.]+/.test(home.st),
    home.st
  );
  ok('[P-049] db 带查询条数（desc="Nq"）', /desc="\d+q"/.test(home.st), home.st);

  const api = await raw(`/api/posts?size=1&cb=${Date.now()}`);
  ok('[P-049] JSON 响应也带 Server-Timing', !!api.st && /total;dur=/.test(api.st), api.st || '缺失');

  const css = await raw(`/style.css?cb=${Date.now()}`);
  ok(
    '[P-049] 静态资源不带（每个 CSS 请求多发几十字节就是纯浪费）',
    !css.st && /text\/css/.test(css.ct),
    `${css.ct} ${css.st || '无头'}`
  );
}

/* ---------- 15. JSON-LD 的 @id 与 canonical 同源（P-050）

   以前 `listLd()` 直接吃 `url.toString()`，于是 /?cb=x、/?utm_source=x 各生成
   一个 @id，而 canonical 指向同一个 / —— 同一份内容两个实体。canonical 归一的
   那次修复只动了 <link>，结构化数据这条漏了：两条出口，改了一条。

   打 ?cb= 是为了绕开 300 秒边缘缓存（部署后旧副本里还是旧 @id，会假红）。 */
{
  const ldId = async (p) => {
    const res = await fetch(ORIGIN + p, { headers: { 'cache-control': 'no-cache' } });
    const body = await res.text();
    const m = body.match(/"@type":"CollectionPage","@id":"([^"]+)"/);
    return { status: res.status, id: m ? m[1] : '', canon: (body.match(/<link rel="canonical" href="([^"]+)"/) || [])[1] || '' };
  };

  const home = await ldId(`/?cb=${Date.now()}`);
  ok('[P-050] 首页 @id 不带穿透参数', home.id === `${ORIGIN}/`, home.id || '没找到 @id');
  ok('[P-050] 首页 @id 与 canonical 一致', home.id === home.canon, `@id ${home.id} / canonical ${home.canon}`);

  const p2 = await ldId(`/?page=2&cb=${Date.now()}`);
  ok('[P-050] 真分页的 @id 保留 page', p2.id === `${ORIGIN}/?page=2`, p2.id || '没找到 @id');
  ok('[P-050] 分页 @id 也等于 canonical', p2.id === p2.canon, `@id ${p2.id} / canonical ${p2.canon}`);
}

/* ---------- 16. 主题引导与资源清单（P-051）

   两件事只有线上才看得见：
   1. `<!--THEMEBOOT-->` 是否被替换掉了 —— 静态模板靠 Worker 出口注入，
      漏一页就是那一页没有防闪脚本（首帧白闪），本地单测抓不到。
   2. 清单的**键**有没有被 `stampAssets` 戳上版本号。键一旦变成
      `/theme/ink.css?v=…`，客户端按原名查空，表现为「切了主题但一个样式表都没请求」——
      响应全是 200，控制台也不报错，只有真去查 DOM 才发现。 */
{
  /* 一律打 ?cb= 绕缓存：caches.default 里的旧副本既没有清单也没有新脚本，
     部署后 300 秒内直接取会假红（这条体检就是要在部署当刻跑）。 */
  /* 必须从清单 JSON **内部**取键，不能拿整页 HTML 做正则：默认主题换成独立皮肤后，
     head 里合法的 <link href="/theme/tessera.css?v=…"> 也会被 `"/theme/x.css?v=`
     命中，于是 2026-11-30 首次切玻璃时这条假红，而清单本身是干净的。 */
  const manifestKeys = (html) => {
    const at = html.indexOf('window.__ASSET_H__=');
    if (at < 0) return [];
    const open = html.indexOf('{', at + 'window.__ASSET_H__='.length);
    if (open < 0) return [];
    let depth = 0;
    for (let i = open; i < html.length; i++) {
      if (html[i] === '{') depth++;
      else if (html[i] === '}' && --depth === 0) {
        try { return Object.keys(JSON.parse(html.slice(open, i + 1))); } catch { return []; }
      }
    }
    return [];
  };
  const dirtyKeys = (keys) => keys.filter((k) => /\?v=/.test(k));

  const pages = ['/login', '/archive', '/'];
  const rows = [];
  for (const p of pages) {
    const res = await fetch(`${ORIGIN}${p}?cb=${Date.now()}`, { headers: { 'cache-control': 'no-cache' } });
    const body = await res.text();
    const keys = manifestKeys(body);
    rows.push({
      p,
      status: res.status,
      leaked: body.includes('<!--THEMEBOOT-->'),
      keys,
      cssStamped: /href="\/style\.css\?v=[0-9a-f]{10}" integrity="sha384-/.test(body),
    });
  }

  const leaked = rows.filter((r) => r.leaked);
  ok('[P-051] 静态页的 <!--THEMEBOOT--> 都被替换了', leaked.length === 0,
    leaked.map((r) => `${r.p} 漏出占位符`).join(' | '));

  const missing = rows.filter((r) => !r.keys.length);
  ok('[P-051] 每页都下发了主题资源清单', missing.length === 0,
    missing.map((r) => r.p).join(' | '));

  const dirty = rows.filter((r) => dirtyKeys(r.keys).length);
  ok('[P-051] 清单的键没被戳版本号', dirty.length === 0,
    dirty.map((r) => `${r.p}: ${dirtyKeys(r.keys).join(', ')}`).join(' | '));

  const unstamped = rows.filter((r) => !r.cssStamped);
  ok('[P-051] style.css 仍带内容哈希 + integrity', unstamped.length === 0,
    unstamped.map((r) => r.p).join(' | '));
}

/* ---------- 17. 主域归一与 RSS 自动发现（2026-11-27）

   两件事都只有线上看得见：

   1. **旧域必须整站 301 到主域。** 换主域时只改 SITE_ORIGIN 只做了一半：
      canonical / sitemap / RSS 全指向新域，旧域照样 200 并吐同一份内容。
      后果不是「不好看」，是同一页面被两个域名各抓一遍（抓取配额翻倍）、
      两个 CF zone 各算一份统计、外链只能靠 canonical 归并。
      判据看 Location 与状态码，不看「能不能打开」—— 能打开正是 bug 本身。

   2. **每个页面都要有 RSS 自动发现的 link。** 以前只有首页那三个静态壳里
      硬写了这一行，/p/*、/series、/friends 全没有，阅读器只能靠用户手猜地址。
      判据是「正好一条」：多一条就是硬写的那份和渲染出来的那份同时存在。

   旧域那条只在打主域时跑：换成别的 ORIGIN（预览部署）时那台 Worker 不该被
   要求把 exia.de5.net 跳过来，硬跑必假红。 */
{
  const RSS = (html) => (html.match(/<link rel="alternate" type="application\/rss\+xml"[^>]*>/g) || []);

  const home = await page('/');
  /* 文章 slug 与标签从首页里取，避免把某个 slug 写死在体检里 —— 文章改名就假红 */
  const firstPost = (home.body.match(/href="\/p\/([^"?#]+)"/) || [])[1] || '';
  const firstTag = (home.body.match(/href="\/tag\/([^"?#]+)"/) || [])[1] || '';

  const targets = [
    ['/', home],
    ['/archive', await page('/archive')],
    ['/categories', await page('/categories')],
    ['/friends', await page('/friends')],
    ['/series', await page('/series')],
    firstPost ? [`/p/${firstPost}`, await page(`/p/${firstPost}`)] : null,
    firstTag ? [`/tag/${firstTag}`, await page(`/tag/${firstTag}`)] : null,
  ].filter(Boolean);

  const noRss = targets.filter(([, r]) => r.res.status === 200 && RSS(r.body).length !== 1);
  ok('[RSS] 每类页面正好一条 rel=alternate', noRss.length === 0,
    noRss.map(([p, r]) => `${p}(${r.res.status}) ${RSS(r.body).length} 条`).join(' | '));

  const badHref = targets
    .filter(([, r]) => r.res.status === 200)
    .filter(([, r]) => { const m = RSS(r.body)[0]; return m && !m.includes(`href="${ORIGIN}/rss.xml"`); });
  ok('[RSS] 声明一律是主域的绝对地址', badHref.length === 0,
    badHref.map(([p]) => p).join(' | '));

  /* 旧域 301 逐个测：主域之外仍然绑着同一个 Worker 的历史域名，必须整站跳回来，
     否则同一份内容会被两个域名各抓一遍。以前这里写死「只有主域是 miu 时才测 exia」，
     换主域那天这条断言就静默不跑了 —— 现在按列表遍历，把自己排除掉。
     不可达的（DNS 委派坏了）不算失败：那时它本来就不该被访问，跳过并吱一声。 */
  const legacyHosts = ['https://exia.de5.net', 'https://miu.sryze.cc', 'https://exia-blog.meitu.workers.dev']
    .filter((u) => u !== ORIGIN);
  let legacyTested = 0;
  for (const legacy of legacyHosts) {
    let res;
    try {
      res = await fetch(`${legacy}/p/${firstPost || ''}?utm_source=live-check`, {
        redirect: 'manual',
        headers: { 'cache-control': 'no-cache' },
        signal: AbortSignal.timeout(8000),
      });
    } catch {
      console.log(`  --  [HOST] 跳过 ${legacy}（不可达；DNS 委派未修复时属预期）`);
      continue;
    }
    legacyTested++;
    const loc = res.headers.get('location') || '';
    ok(`[HOST] ${legacy} 整站 301 到主域`, res.status === 301, `status ${res.status}`);
    ok(`[HOST] ${legacy} 跳转保留 path 与 query`,
      loc === `${ORIGIN}/p/${firstPost}?utm_source=live-check` || (!firstPost && loc === `${ORIGIN}/?utm_source=live-check`),
      loc || '(没有 Location)');
    const api = await fetch(`${legacy}/api/posts?size=1`, {
      method: 'POST',
      redirect: 'manual',
      headers: { 'content-type': 'application/json' },
      signal: AbortSignal.timeout(8000),
    });
    ok(`[HOST] ${legacy} 写请求用 308 保方法`, api.status === 308, `status ${api.status}`);
  }
  if (!legacyTested) console.log('  --  [HOST] 没有可达的旧域可测');
}

/* ---------- 18. 生效主题色板与夜读基座一致（P-151）

   2026-12-22 踩过的坑：夜读色板只改了 :root 与 :root[data-mode="dark"]，
   线上唯一主题 data-theme="anzhiyu" 的变量块仍带旧蓝紫值。CSS 版本、SRI、
   :root 对比度断言全绿，浏览器实际渲染的却是旧色板。
   判据验「关系」（主题块 == 基座），不写死色值；以后改色板只改一处。 */
{
  const home = (await get('/')).body;
  const cssHref = (home.match(/href="(\/style\.css\?v=[0-9a-f]{10})"/) || [])[1];
  if (!cssHref) {
    ok('[P-151] 能取到首页 style.css 版本号', false, '没找到');
  } else {
    const css = (await get(cssHref)).body;
    const block = (re) => (css.match(re) || [])[1] || '';
    const base = block(/:root\s*\{([^}]+)\}/);
    const darkBase = block(/:root\[data-mode="dark"\]\s*\{([^}]+)\}/);
    const theme = block(/:root\[data-theme="anzhiyu"\]\s*\{([^}]+)\}/);
    const themeDark = block(/:root\[data-theme="anzhiyu"\]\[data-mode="dark"\]\s*\{([^}]+)\}/);
    const tok = (b, k) => (b.match(new RegExp(`--${k}:\\s*([^;]+)`)) || [])[1]?.trim() || '';
    const slots = ['bg', 'bg-soft', 'card', 'fg', 'fg-soft', 'muted', 'line', 'accent', 'accent-soft'];
    const diff = (b, ref) => slots.filter((k) => !tok(b, k) || tok(b, k) !== tok(ref, k));
    ok('[P-151] 生效主题浅色块与夜读基座一致', !!theme && diff(theme, base).length === 0,
      diff(theme, base).join(', ') || '9/9');
    ok('[P-151] 生效主题深色块与夜读暗色基座一致', !!themeDark && diff(themeDark, darkBase).length === 0,
      diff(themeDark, darkBase).join(', ') || '9/9');
    ok('[P-151] 生效主题不覆写 --serif / --sans 字体',
      !!theme && !/--(?:serif|sans)\s*:/.test(theme),
      '主题块改字体会让标题衬线静默失效');
    /* 变量块修完还得防部件块：anzhiyu 的 .post-head h1 / .btn.primary 等
       曾各自写死旧蓝紫与无衬线，权重 (0,3,1) 压过通用规则，色板断言照样绿。 */
    const legacy = ['#f7f9fe', '#eef2fd', '#292a2d', '#4c4d57', '#676d7f', '#e3e8f4', '#425aef',
      '#eaf0ff', '#18171d', '#201f27', '#262530', '#eaeaf0', '#c2c2cc', '#8d8d99', '#34333f',
      '#7b8df8', '#242539', '#6f8dff'];
    const legacyBlocks = [...css.matchAll(/:root\[data-theme="anzhiyu"\][^{}]*\{([^}]+)\}/g)]
      .filter((m) => legacy.some((c) => m[1].toLowerCase().includes(c)));
    ok('[P-151] 主题部件块不残留旧蓝紫硬编码', legacyBlocks.length === 0, `${legacyBlocks.length} 块`);
    const headH1 = (css.match(/:root\[data-theme="anzhiyu"\]\s*\.post-head h1\s*\{([^}]+)\}/) || [])[1] || '';
    ok('[P-151] .post-head h1 不被主题块压回无衬线', !/font-family\s*:\s*var\(--sans\)/.test(headH1));
    /* 夜读「零橙 / 无常驻重阴影」：主题部件块曾留五色 --tw 圆点（含 #c47a00 /
       #f0b976）、#b06bff 紫渐变竖条，以及 post-card / article / comments /
       search input 的常驻重阴影。色相圆点随已下线的标签栏一起清掉。
       --tok-* 槽位豁免：#bda6f8 / #5fd6a8 现在是暗色代码高亮的合法契约值
       （曾因变量块括号断裂躺在块外、扫描器看不见，括号修复后会误报）。 */
    const excess = ['#c47a00', '#f0b976', '#b06bff', '#d23f74', '#f58bb1', '#6d4ee0', '#bda6f8',
      '#12946a', '#5fd6a8'];
    const excessBlocks = [...css.matchAll(/:root\[data-theme="anzhiyu"\][^{}]*\{([^}]+)\}/g)]
      .filter((m) => excess.some((c) => m[1].replace(/--tok-[a-z-]+\s*:\s*[^;]+;/gi, '').toLowerCase().includes(c)));
    ok('[P-151] 主题块不残留橙/杂色圆点与紫渐变', excessBlocks.length === 0 && !/--tw\s*:/.test(css),
      `${excessBlocks.length} 块 / --tw ${(css.match(/--tw\s*:/g) || []).length} 处`);
    const shadowSel = ['.post-card', 'article', '.comments', '.toolbar .search input'];
    const shadowBad = shadowSel.filter((s) => {
      const m = css.match(new RegExp(`:root\\[data-theme="anzhiyu"\\]\\s*${s.replace('.', '\\.')}\\s*\\{([^}]+)\\}`));
      return m && !/box-shadow\s*:\s*none\s*;/.test(m[1]);
    });
    ok('[P-151] 主题块无常驻重阴影（卡片/文章/评论/搜索）', shadowBad.length === 0, shadowBad.join(', ') || '4/4');
    const h2bar = (css.match(/:root\[data-theme="anzhiyu"\]\s*\.md h2::before\s*\{([^}]+)\}/) || [])[1] || '';
    ok('[P-151] .md h2::before 用纯主色竖条', /background\s*:\s*var\(--accent\)\s*;/.test(h2bar));
  }
}

/* 体检有几十条，失败夹在中间的 ok 里很容易漏读。末尾把失败项单独列一遍。 */
if (failed.length) {
  console.log('\n失败项：');
  for (const name of failed) console.log(`  - ${name}`);
}
console.log(`\n[P-010] ${fail ? 'FAIL' : 'PASS'}  ${pass} 通过，${fail} 失败\n`);
process.exit(fail ? 1 : 0);
