// computed style 基线守门：CSS 没加载 / 变量被冲掉 / 排版基线塌掉时，页面仍可能返回 200，
// 只有真浏览器量出来的 computed 值能抓到。CI 里由 ci-browser.mjs 起本地 Worker 后调用。
//
// 阈值取实测基线偏低一档：
//   首页 h1 27px、文章页 h1 30px → 守门线 24px（CSS 全挂时回落到浏览器默认 16px，抓得到）
//   body 背景 rgb(24,23,29) alpha=1 → 只断言 alpha=1，不绑具体颜色（亮/暗主题都该不透明）
// 用法：node scripts/check-css-baseline.mjs [base]
import puppeteer from 'puppeteer-core';
import { resolveChrome, CHROME_ARGS } from './chrome.mjs';
import { report } from './pitfall-check.mjs';

const base = (process.argv[2] || 'http://127.0.0.1:8799/').replace(/\/$/, '');
const CHROME = resolveChrome();
const browser = await puppeteer.launch({
  executablePath: CHROME,
  headless: 'new',
  args: CHROME_ARGS,
});

let fail = 0;
const check = (ok, msg) => {
  if (!report('P-016', msg, ok)) fail++;
};

for (const [label, url] of [
  ['首页', `${base}/`],
  ['文章页', `${base}/p/ci-fixture`],
]) {
  const page = await browser.newPage();
  // 本地 Worker 的 HTML 会命中 LRU（cache:HIT），不加 cache-buster 量到的是上一版模板
  const fresh = new URL(url);
  fresh.searchParams.set('cb', String(Date.now() + Math.random()));
  await page.goto(fresh.toString(), { waitUntil: 'domcontentloaded', timeout: 30000 });
  const r = await page.evaluate(() => {
    const bg = getComputedStyle(document.body).backgroundColor;
    const h1 = document.querySelector('h1');
    const accent = getComputedStyle(document.documentElement).getPropertyValue('--accent').trim();
    const sheets = [...document.styleSheets].filter((s) => (s.href || '').includes('style.css'));
    /* [P-148] 主题降级的单点探针。首页形态完全由这两者决定：
       src/style.css:2565 是 `:root[data-theme="anzhiyu"] main.home .picks{display:none}`。
       data-theme 丢掉（旧 HTML 带旧主题白名单、localStorage 里旧 id 过校验）时，
       这条不生效 → .picks 那张 `01/02/03` 文字列表立刻显形，卡片网格也散掉。
       所以「data-theme 是 anzhiyu」+「.picks 被隐藏」= 正常态的两个必要判据。 */
    const theme = document.documentElement.getAttribute('data-theme');
    /* [P-148] 判据验的是主题规则 `:root[data-theme=anzhiyu] main.home .picks{display:none}`
       生效，不是「夹具恰好有那三篇精选文章」。线上 PICKS 三篇都在，元素真实存在；
       CI 夹具只灌 ci-fixture/ci-plain，picksHtml([]) 返回空串 → 元素 absent，
       断言拿不到 computed display。元素缺失时往 main.home 注入一个同形靶子再量，
       与 check-pjax 夹具不足时注入同形链接同构：验的仍是 CSS 规则作用，
       主题真降级（data-theme 丢失）时注入靶子照样显形，判据不放松。 */
    /* [P-147 续] 最新卡遮罩的 computed 渐变。CI 夹具可能没有 hero-feature，
       元素 absent 时返回空串 → 判据会红（长度 <2）；夹具若有则量真值。
       线上真页面一定有这个元素。 */
    const hfMaskEl = document.querySelector('.hf-mask');
    const hfMask = hfMaskEl ? getComputedStyle(hfMaskEl).backgroundImage : '';
    let picks = document.querySelector('main.home .picks');
    let picksInjected = false;
    if (!picks) {
      const home = document.querySelector('main.home');
      if (home) {
        picks = document.createElement('section');
        picks.className = 'picks';
        picks.innerHTML = '<div class="picks-kicker"></div>';
        home.appendChild(picks);
        picksInjected = true;
      }
    }
    return {
      bg,
      h1Size: h1 ? parseFloat(getComputedStyle(h1).fontSize) : 0,
      accent,
      sheetCount: sheets.length,
      theme,
      picksDisplay: picks ? getComputedStyle(picks).display : 'absent',
      picksInjected,
      hfMask,
    };
  });
  const alpha = r.bg.startsWith('rgba') ? parseFloat(r.bg.split(',')[3]) : 1;
  console.log(`\n[${label}] ${url}`);
  check(alpha === 1, `body 背景不透明（${r.bg}）`);
  check(r.h1Size >= 24, `h1 字号 ${r.h1Size}px ≥ 24px`);
  check(!!r.accent, `--accent 有值（${r.accent || '空'}）`);
  check(r.sheetCount > 0, `主样式表已加载（${r.sheetCount} 张）`);
  if (label === '首页') {
    const check148 = (ok, msg) => {
      if (!report('P-148', msg, ok)) fail++;
    };
    check148(r.theme === 'anzhiyu', `data-theme = anzhiyu（${r.theme || '缺失'}）`);
    check148(r.picksDisplay === 'none', `.picks 被主题规则隐藏（${r.picksDisplay}）`);
    /* [P-147 续] 最新卡遮罩：computed 渐变的每个 rgb 都须在蓝紫色阶。
       静态断言（test-visual-fixes）只证明源码写了，这里验浏览器解析后没被
       更高优先级规则盖回中性黑 —— 封面六张收敛到蓝紫，遮罩再盖黑就前功尽弃。 */
    const check147 = (ok, msg) => {
      if (!report('P-147', msg, ok)) fail++;
    };
    const rgb = [...r.hfMask.matchAll(/rgba?\(\s*(\d+),\s*(\d+),\s*(\d+)/g)]
      .map((m) => [Number(m[1]), Number(m[2]), Number(m[3])]);
    const toned = rgb.length >= 2 && rgb.every(([rr, gg, bb]) => bb - rr >= 12 && bb - gg >= 12);
    check147(toned, `最新卡遮罩算成蓝紫色阶，不洗成灰黑（${r.hfMask.slice(0, 64)}）`);
  }
  await page.close();
}

await browser.close();
if (fail) {
  console.error(`computed style 基线失败 ${fail} 项`);
  process.exit(1);
}
