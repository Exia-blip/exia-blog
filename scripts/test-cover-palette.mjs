#!/usr/bin/env node
/* 封面配色收敛守门（P-147）。
   两层判据：
     1. 纯 Node 层（默认，进 npm test）：色板常量 + 页面代码 + 产物存在性，CI 无 Chrome 也能跑；
     2. 像素层（--pixels，进 check:browser）：真解 JPEG/WebP 字节算色相签名，打真产物。
   为什么两层都要：只读色板等于自己证明自己，Python 改回去就假绿；只读产物又无法在
   CI 无 Chrome 的环境里解码。两层合起来才既能在 CI 常驻，又能验到真字节。

   像素层判据是改坏复验抓出来的：旧 auto-3 青绿图的 B-R=+18.8 但 B-G 只有 +5.7，
   只看 B-R 会放过青绿色，所以必须双判据 + 六张离散度。 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const root = fileURLToPath(new URL('..', import.meta.url));
const pixels = process.argv.includes('--pixels');
let bad = 0;
const ok = (name) => console.log(`  ok   ${name}`);
const fail = (name, msg) => { bad++; console.log(`  FAIL ${name}${msg ? ' — ' + msg : ''}`); };

/* ---- 第 1 层：纯 Node，色板 + 代码 + 产物存在 ---- */
const py = readFileSync(join(root, 'scripts', 'gen-auto-thumbs.py'), 'utf8');
try {
  const rows = [...py.matchAll(/\('(#[0-9a-f]{6})', '(#[0-9a-f]{6})', '[^']+', '(#[0-9a-f]{6})'\)/gi)];
  assert.equal(rows.length, 6, `色板应有 6 张，实得 ${rows.length}`);
  const rgb = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
  for (const [, c1, c2, sym] of rows) {
    for (const [label, hex] of [['光斑主色', c1], ['光斑辅色', c2], ['符号色', sym]]) {
      const [r, g, b] = rgb(hex);
      assert.ok(b - r >= 12 && b - g >= 10, `${label} ${hex} 不在蓝紫色阶 (B-R=${b - r} B-G=${b - g})`);
    }
  }
  ok('六张封面色板全在主色蓝紫色阶');
} catch (e) { fail('封面色板单色系', e.message.split('\n')[0]); }

try {
  const src = py.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^#.*$/gm, '');
  assert.ok(src.includes('#425aef') || src.includes('#7b8df8'), '色板里找不到主色系锚点');
  ok('色板锚定主色 #425aef 一套');
} catch (e) { fail('色板锚点', e.message.split('\n')[0]); }

/* 产物存在 + 六张齐全：防「色板改了但没重生成」 */
for (const ext of ['jpg', 'webp']) {
  try {
    for (let i = 1; i <= 6; i++) {
      const buf = readFileSync(join(root, 'public', 'thumbs', `auto-${i}.${ext}`));
      assert.ok(buf.length > 100, `auto-${i}.${ext} 只有 ${buf.length} 字节`);
    }
    ok(`六张 auto-${ext} 产物齐全`);
  } catch (e) { fail(`auto-${ext} 产物`, e.message.split('\n')[0]); }
}

/* ---- 第 2 层：浏览器解真像素（仅 --pixels） ---- */
if (pixels) {
  const { default: puppeteer } = await import('puppeteer-core');
  const { resolveChrome, CHROME_ARGS } = await import('./chrome.mjs');
  const files = [];
  for (const ext of ['jpg', 'webp']) {
    for (let i = 1; i <= 6; i++) {
      const buf = readFileSync(join(root, 'public', 'thumbs', `auto-${i}.${ext}`));
      const mime = ext === 'jpg' ? 'image/jpeg' : 'image/webp';
      files.push({ name: `auto-${i}.${ext}`, url: `data:${mime};base64,${buf.toString('base64')}` });
    }
  }
  const browser = await puppeteer.launch({ executablePath: resolveChrome(), headless: 'new', args: CHROME_ARGS });
  const byExt = { jpg: [], webp: [] };
  try {
    const page = await browser.newPage();
    for (const f of files) {
      const avg = await page.evaluate(async (url) => {
        const img = new Image();
        img.src = url;
        await img.decode();
        const c = document.createElement('canvas');
        c.width = c.height = 32;
        const ctx = c.getContext('2d', { willReadFrequently: true });
        ctx.drawImage(img, 0, 0, 32, 32);
        const { data } = ctx.getImageData(0, 0, 32, 32);
        let r = 0, g = 0, b = 0, n = 0;
        for (let i = 0; i < data.length; i += 4) {
          if (data[i + 3] < 128) continue;
          r += data[i]; g += data[i + 1]; b += data[i + 2]; n++;
        }
        return { r: r / n, g: g / n, b: b / n };
      }, f.url);
      const ext = f.name.split('.').pop();
      const br = avg.b - avg.r, bg = avg.b - avg.g;
      byExt[ext].push([br, bg]);
      const hex = '#' + [avg.r, avg.g, avg.b].map((v) => Math.round(v).toString(16).padStart(2, '0')).join('');
      const pass = br >= 12 && bg >= 12;
      if (!pass) fail(f.name, `avg ${hex} B-R=${br.toFixed(1)} B-G=${bg.toFixed(1)}`);
      else console.log(`  ok   ${f.name.padEnd(14)} avg ${hex}  B-R=${br.toFixed(1)} B-G=${bg.toFixed(1)}`);
    }
  } finally { await browser.close(); }

  for (const [ext, sigs] of Object.entries(byExt)) {
    const spread = (a) => Math.max(...a) - Math.min(...a);
    const sbr = spread(sigs.map((s) => s[0])), sbg = spread(sigs.map((s) => s[1]));
    const pass = sbr < 5 && sbg < 5;
    if (!pass) fail(`auto-${ext} 六张离散度`, `B-R 极差=${sbr.toFixed(1)} B-G 极差=${sbg.toFixed(1)} (阈值 5)`);
    else ok(`auto-${ext} 六张色相离散度  B-R 极差=${sbr.toFixed(1)} B-G 极差=${sbg.toFixed(1)}`);
  }
}

/* 反例守门：post.html 不许再按封面取色覆盖 --accent。
   判据看「调用是否存在」，不看注释文本 —— 注释里出现 applyCoverAccent 不算。 */
const post = readFileSync(join(root, 'public', 'post.html'), 'utf8');
const code = post.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
try {
  assert.ok(!/applyCoverAccent\s*\(/.test(code), '文章页又调了封面取色，主色会被每张图改掉');
  assert.ok(!/from\s+['"]\/accent-from-cover\.js['"]/.test(code), '文章页又引入了取色模块');
  console.log('  ok   post.html 不再按封面取色');
} catch (e) {
  bad++;
  console.log(`  FAIL post.html 取色守门 — ${e.message.split('\n')[0]}`);
}

/* 标题卡强调色：产物里不许再有铁锈橙。PNG 是压缩字节，
   颜色可能不以明文出现，所以判据落在生成脚本的源常量上（这里没有更真的产物可读）。 */
const cardPy = readFileSync(join(root, 'scripts', 'gen-title-cards.py'), 'utf8');
try {
  assert.ok(!/a8501f|168,\s*80,\s*31/i.test(cardPy), '标题卡又用回铁锈橙');
  assert.match(cardPy, /ACCENT\s*=\s*\(123,\s*141,\s*248\)/, '标题卡强调色不是主色浅阶 #7b8df8');
  ok('gen-title-cards.py 强调色为主色浅阶');
} catch (e) { fail('标题卡强调色', e.message.split('\n')[0]); }

console.log(`\n[cover-palette${pixels ? ' --pixels' : ''}] ${bad ? `${bad} failed` : 'all passed'}`);
process.exit(bad ? 1 : 0);
