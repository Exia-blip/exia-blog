#!/usr/bin/env node
/**
 * 2026-11-28 视觉审计里 P0 四条的静态守卫。
 *
 * 这一批修的是「产物长什么样」，真几何在 scripts/check-desktop.mjs 里测量（需要 Chrome，
 * CI 不跑）。这里守的是「修复本身没被悄悄撤掉」：选择器与声明在不在、阈值有没有被改回去。
 * 两边互补 —— 只有源码断言会漏掉「写了但被更高优先级压住」，
 * 只有浏览器断言则进不了 CI。
 */
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { join } from 'node:path';
import { report } from './pitfall-check.mjs';
import { BANNER_PRELOADS, bannerPreloadTag } from '../src/banners.js';

const ROOT = new URL('../', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1');
const css = readFileSync(join(ROOT, 'public/style.css'), 'utf8');
/* 按花括号配平取顶层 @media 块：产物去掉缩进后，所有闭括号都在行首，`\n\}` 会提前截断。 */
const atBlock = (head) => {
  const i = css.indexOf(head);
  if (i < 0) return '';
  let d = 0;
  for (let j = css.indexOf('{', i); j < css.length; j++) {
    if (css[j] === '{') d++;
    else if (css[j] === '}' && --d === 0) return css.slice(i, j + 1);
  }
  return '';
};
const app = readFileSync(join(ROOT, 'public/app.js'), 'utf8');
const post = readFileSync(join(ROOT, 'public/post.html'), 'utf8');
const indexHtml = readFileSync(join(ROOT, 'public/index.html'), 'utf8');
const indexSrc = readFileSync(join(ROOT, 'src/index.js'), 'utf8');

let pass = 0;
const fails = [];
const t = (name, fn, id = '') => {
  try {
    fn();
    pass++;
    report(id, name, true);
  } catch (e) {
    fails.push(name);
    report(id, name, false, e.message);
  }
};
const assert = {
  ok: (v, m = 'false') => { if (!v) throw new Error(m); },
  equal: (a, b, m = '') => { if (a !== b) throw new Error(m || `${a} !== ${b}`); },
};

/* 取某条规则的花括号内容。选择器里的点号要转义，否则 . 会匹配任意字符 ——
   那样 .md .table-wrap 能匹配到 .mdXtable-wrap，判据就不精确了。 */
function rule(sel) {
  const esc = sel.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const m = css.match(new RegExp(esc + '\\s*\\{([^}]*)\\}'));
  return m ? m[1] : '';
}
/* 行首锚定的源码计数：注释里抄过的写法不能被算进去。 */
const srcHits = (text, re) =>
  text.split('\n').filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l) && re.test(l)).length;

t('表格溢出：真溢出才挂 overflowing，且右缘渐隐挂在这个类上', () => {
  assert.ok(/mask-image:\s*linear-gradient\(to right/.test(rule('.md .table-wrap.overflowing')),
    '.md .table-wrap.overflowing 没有右缘渐隐');
  assert.ok(/mask-image:\s*none/.test(rule('.md .table-wrap.overflowing.at-end')),
    '滑到末尾没有撤掉渐隐（最后一列会永远糊着）');
  assert.ok(/scrollWidth\s*-\s*wrap\.clientWidth\s*>\s*4/.test(app),
    'app.js 没有按 scrollWidth 判是否真溢出');
  assert.ok(srcHits(app, /querySelectorAll\('\.md \.table-wrap'\)/) === 1, 'bindTableScroll 的扫描目标不见了');
  assert.ok(/bindTableScroll\(document(?:,\s*\w+)?\)/.test(post), 'post.html 没有调用 bindTableScroll');
});

t('横幅：标签页/栏目页取本页首篇，不再只看首页', () => {
  assert.ok(srcHits(indexSrc, /const feat = data\.page === 1 \? data\.posts\[0\] : null;/) === 1,
    'feat 不再无条件取本页首篇（是否又被 res.base === "/" 限回首页）');
  assert.equal(srcHits(indexSrc, /res\.base === '\/' && data\.page === 1/), 0, '旧条件还在');
  assert.ok(/hero-feature is-empty/.test(indexSrc), '空栏目没有 is-empty 分支');
  /* 空态必须把 img 节点删掉：留着 src 就是白下 100KB 的 1200×630 */
  assert.ok(/<img class="hf-img"\[\^>\]\*>/.test(indexSrc), '空栏目仍会保留 hf-img（白下 OG 图）');
  assert.ok(/\.hero-feature\.is-empty/.test(css), 'CSS 没有 is-empty 形态');
  assert.ok(/display:\s*grid/.test(rule('.hero-feature.is-empty')), '空态没有居中');
  /* 客户端降级路径与 SSR 同口径：标签/栏目页也填首篇 */
  assert.equal(srcHits(indexHtml, /!currentTag && !currentCat && page === 1/), 0,
    'index.html 仍只在首页填横幅');
});

t('深色封面：压暗落在封面上，不碰正文图与头像', () => {
  const b = rule(':root[data-mode="dark"] .post-card .thumb');
  assert.ok(/brightness\(0?\.7\d\)/.test(b), `卡片封面没有压暗到 0.7x：${b.slice(0, 40)}`);
  assert.ok(/saturate\(0?\.\d+\)/.test(b), '封面没有降饱和');
  const heroB = rule(':root[data-mode="dark"] .hero-feature .hf-img');
  assert.ok(/brightness\(/.test(heroB), '横幅图没有压暗（深色下是一整块亮片）');
  /* 一刀切会糊掉头像与正文插图 —— 它们各有各的明度关系 */
  assert.ok(!/:root\[data-mode="dark"\]\s+\.md\s+img/.test(css), '正文插图被一起压暗了');
  assert.ok(!/:root\[data-mode="dark"\]\s+\.ava/.test(css), '头像被一起压暗了');
});

/* ---------- P1（同一份审计，2026-11-28 第二批） ---------- */

t('P1-5 代码块溢出：渐隐挂在 pre 的 mask 上，覆盖层已撤', () => {
  const over = rule('.md .code-wrap.overflowing pre.code-block');
  assert.ok(/mask-image:\s*var\(--fade-r\)/.test(over), `溢出态没有右缘渐隐：${over.slice(0, 40)}`);
  const end = rule('.md .code-wrap.overflowing.at-end pre.code-block');
  assert.ok(/mask-image:\s*none/.test(end), '滑到末尾没有撤掉渐隐（最后一段永远糊着）');
  /* 覆盖层要按 .code-head 的高度定位，无头的块会错位 —— 换 mask 的理由 */
  assert.ok(!/\.md \.code-wrap\.overflowing[^{]*::after/.test(css), '::after 覆盖层还在（无头代码块会错位）');
  /* 折叠态是纵向 mask，两态同时成立时必须显式合成，否则后一条规则整条盖掉前一条 */
  const both = rule('.md .code-wrap.folded.overflowing pre.code-block');
  assert.ok(/var\(--fade-r\)[\s\S]*var\(--fade-b\)/.test(both),
    `折叠 + 溢出没有叠两层：${both.slice(0, 60)}`);
  /* 变量定义在另一条 .md pre.code-block 里（rule() 只取第一条，这里按全文找） */
  assert.ok(/--fade-r:\s*linear-gradient\(to right/.test(css), '右缘渐隐的变量定义没了');
  assert.ok(srcHits(app, /wrap\.classList\.toggle\('at-end'/) >= 1, 'bindCodeScroll 不再维护 at-end');
  /* at-end 必须和 overflowing 在同一次判定里落：只在 scroll 回调里写，首屏就在末尾的块会一直挂渐隐 */
  const marks = app.match(/export function bindCodeScroll[\s\S]*?return marks;/)?.[0] || '';
  assert.ok(/classList\.toggle\('overflowing', over\)[\s\S]{0,200}classList\.toggle\('at-end'/.test(marks),
    'marks() 里 at-end 没有跟 overflowing 一起判');
}, 'P-119');

t('P1-7 评论邮箱 placeholder 不再被截', () => {
  const m = indexSrc.match(/id="cmt-email"[^>]*placeholder="([^"]*)"/);
  assert.ok(m, '找不到 cmt-email 的 placeholder');
  assert.ok(m[1].length <= 10, `placeholder 还是 ${m[1].length} 个字（203px 的框装不下）：${m[1]}`);
  /* 截短的是提示，不是信息：完整说明留在这两处 */
  assert.ok(/id="cmt-email"[^>]*title="[^"]*不公开[^"]*"/.test(indexSrc), 'input 上没有 title 兜住完整说明');
  assert.ok(/for="cmt-email">[^<]*不公开[^<]*</.test(indexSrc), 'sr-only label 丢了完整说明（读屏听不到）');
  /* 光改短只是把问题推给下一个更长的文案：窄屏那三个框本来就挤到 108px，
     改单列之后每个框吃满一行，文案长短都不再是判据。 */
  assert.ok(
    /@media \(max-width: 640px\) \{\s*\.cmt-form \.row \{ flex-direction: column; \}/.test(css),
    '窄屏评论表单还是三个框挤一行'
  );
}, 'P-119');

t('P1-8 行内代码：窄屏只在放不下时才折，且断点各自完整', () => {
  assert.ok(/\.md code\.code-keep\s*\{[^}]*white-space:\s*nowrap/.test(css), '没有「放得下就不折」的那一档');
  const long = rule('.md code.code-long');
  assert.ok(/overflow-wrap:\s*anywhere/.test(long), '放不下的长串没有放开折行（会把整页撑宽）');
  assert.ok(/box-decoration-break:\s*clone/.test(long), '断点没做 clone，胶囊还是会被撕成两截');
  /* anywhere 不能回到通配口径：那正是「Server-Timing 断在词中间」的来源 */
  const mobile = css.match(/@media \(max-width: 640px\) \{\s*\.md code \{[^}]*\}/);
  assert.ok(mobile && !/\.md code \{[^}]*overflow-wrap:\s*anywhere/.test(mobile[0]), '基础规则又变成 anywhere 了');
  /* 只有窄屏量测时，桌面上一段「`code` 、 `code`…」没有断点会把整页撑宽（第 84 篇 1440 实测 1822px）；
     所以 keep/long 两档必须是全宽规则，bindInlineCode 也不能再按 640 提前返回。 */
  const mobileBlock = css.match(/@media \(max-width: 640px\) \{\s*\.md code \{[^}]*\}\s*\}/);
  assert.ok(mobileBlock, '找不到只含基础规则的窄屏块');
  assert.ok(!/code-(?:keep|long)/.test(mobileBlock[0]), 'keep/long 又被关回窄屏媒体查询里了');
  assert.ok(!/const NARROW|innerWidth\s*<\s*NARROW/.test(app), 'bindInlineCode 又在非窄屏提前返回，桌面不再量测');
  assert.ok(/export function bindInlineCode/.test(app), 'app.js 没有 bindInlineCode');
  assert.ok(srcHits(post, /bindInlineCode\(document(?:,\s*\w+)?\)/) === 1, 'post.html 没有调用 bindInlineCode');
  /* [P-152] 顿号链里短胶囊被撕开：段落要有任意断点，判据要按自身宽度分档，
     两端缺一就会回到「量本行剩余空间」→ 短代码 anywhere 被断成两截。 */
  assert.ok(/\.md p:has\(> code\) \{ overflow-wrap: anywhere; \}/.test(css),
    '含行内代码的段落没补断点，短胶囊会被 anywhere 撕开');
  assert.ok(/self\s*<=\s*box\.clientWidth\s*\+\s*1/.test(app),
    'bindInlineCode 不是按「自身能否放进一整行」分档');
}, 'P-119');

t('P1-9 卡片：摘要节点恒出，标题与摘要各留两行高度', () => {
  /* 条件渲染就是三种高度的来源：缺摘要的卡短两行，grid 把该行拉齐、封面被拉高 */
  assert.ok(!/p\.excerpt \? `<p class="excerpt">/.test(indexSrc), 'SSR 仍在条件渲染摘要节点');
  assert.ok(!/p\.excerpt \? `<p class="excerpt">/.test(indexHtml), '客户端仍在条件渲染摘要节点');
  assert.ok(/<p class="excerpt">/.test(indexSrc) && /<p class="excerpt">/.test(indexHtml), '摘要节点不在模板里了');
  /* 两条留高必须同在 1080 档：手机上是 130 高的横排卡，撑高就破版 */
  assert.ok(
    /@media \(min-width: 1080px\) \{\s*main\.home \.post-card h2 \{ min-height: calc\(2 \* 1\.5em\); \}\s*main\.home \.post-card \.excerpt \{ min-height: calc\(2 \* 1\.68em\); \}\s*\}/.test(css),
    '桌面双列档没有同时给标题与摘要留两行'
  );
}, 'P-119');

t('P1-10 手机浮层：目录与回顶合成一条，独立回顶不再叠在下面', () => {
  const btn = rule('.mtoc-btn');
  assert.ok(/bottom:\s*18px/.test(btn), `胶囊不在底部（会跟回顶叠成两层）：${btn.slice(0, 60)}`);
  assert.ok(/height:\s*40px/.test(btn), '胶囊不是一行高');
  assert.ok(/body:has\(\.mtoc-btn\) \.back-top/.test(css), '有目录胶囊时没有收起独立回顶按钮');
  /* 两段都是真按钮：一个按钮包两段就得靠坐标猜意图 */
  assert.ok(/class="mtoc-open"/.test(post) && /class="mtoc-top"/.test(post), '胶囊没有拆成「开目录 / 回顶」两段');
  assert.ok(/querySelector\('\.mtoc-top'\)\.addEventListener/.test(post), '回顶那一段没有绑定点击');
  assert.ok(!/btn\.addEventListener\('click', open\)/.test(post), '整条胶囊还是单一按钮');
}, 'P-119');

t('P2-11 表头不折行，且只管 .md 正文表', () => {
  assert.ok(/white-space: *nowrap/.test(rule('.md th')), '.md th 没有 nowrap，长表头会被摊成三行');
  /* 必须挂在 .md th 上：写全局 th 会把 /numbers 的四列索引表一起拉宽 */
  assert.ok(!/(^|\})\s*th\s*\{[^}]*nowrap/m.test(css.replace(/\/\*[\s\S]*?\*\//g, '')), '有全局 th 被加了 nowrap');
  assert.ok(!/\.num-table th[^{]*\{[^}]*nowrap/.test(rule('.num-table th') || ''), '/numbers 的表头被一起锁成一行');
}, 'P-120');

t('P2-12 404 最近更新左对齐', () => {
  const wrap = rule('.g404-recent');
  assert.ok(/text-align: *left/.test(wrap), `.g404-recent 还是居中：${wrap.slice(0, 40)}`);
  /* 行线是「与归档同一套行」的落点：只有 li 有边框才看得出是清单 */
  assert.ok(/border-top/.test(rule('.g404-recent li')), '404 列表没有行分隔线');
  assert.ok(/border-bottom/.test(rule('.g404-recent li:last-child')), '最后一行没有收口线');
  /* 居中来源是整页的 text-align:center —— 别再给它改回去 */
  assert.ok(/text-align: *center/.test(rule('.g404')), '404 整页对齐方式变了（三段都要重看一遍）');
}, 'P-120');

t('P2-13 系列页：加宽 + 抬头 + 每行摘要', () => {
  assert.ok(/max-width: *880px/.test(rule('.series-wrap')), '系列页没收到 880（还是 .wrap 的 704）');
  assert.ok(/<main class="wrap series-wrap"/.test(indexSrc), 'seriesShell 的主容器没挂 series-wrap');
  const mast = rule('.series-mast');
  assert.ok(mast && /display: *flex/.test(mast), '.series-mast 不存在或没排版');
  assert.ok(/SELECT slug, title, series_order, published_at, created_at, summary/.test(indexSrc), '系列页查询没带 summary，摘要行永远是空的');
  assert.ok(/class="sp-x"/.test(indexSrc), 'seriesRows 没有渲染摘要行');
  assert.ok(/class="sm-cta"/.test(indexSrc) && /class="sm-stat"/.test(indexSrc), '抬头缺入口或统计格');
  /* 顶上加倍横线：列表自身那条 border-top 与第一行的 a 叠在一起 */
  assert.ok(!/\.series-page\s*\{[^}]*border-top/.test(css), '.series-page 自己又画了一条顶线（会与首行叠成 2px）');
}, 'P-120');

t('P2-14 归档抬头进 arch-shell，与主列共用右边界', () => {
  const arch = readFileSync(join(ROOT, 'public/archive.html'), 'utf8');
  const shellAt = arch.indexOf('<div class="arch-shell">');
  const heroAt = arch.indexOf('<section class="hero">');
  assert.ok(shellAt >= 0 && heroAt > shellAt, 'hero 还在 arch-shell 外面（右边界会压到右栏上方）');
  assert.ok(/\.arch-shell > \.hero\s*\{[^}]*grid-column: *1/.test(css), 'hero 没有进第 1 列');
  const wide = css.match(/@media \(min-width: 1440px\) \{[\s\S]*?\.arch-shell > \.arch-rail \{[^}]*\}/)?.[0] || '';
  assert.ok(/grid-row: *1 \/ span 3/.test(wide), '右栏没有跨 3 行（抬头那一行右侧会空）');
  assert.ok(/\.arch-shell > \.hero\s*\{\s*padding-bottom: *0/.test(css), 'hero 的 padding-bottom 没撤，和 grid gap 叠成 50px');
}, 'P-120');

t('P2-15 作者卡：字母砖 + token 底色，渐变全部撤掉', () => {
  assert.ok(!/linear-gradient/.test(rule('.aw-cover')), '.aw-cover 还有渐变');
  assert.ok(/color-mix\(in srgb, var\(--accent\) 12%/.test(rule('.aw-cover')), '头图不是由 --accent 派生的浅色带（换主题会变外来色）');
  /* 不用正则：这条路径上的反斜杠转义被上游吃过一次，字符串包含更稳 */
  assert.ok(rule('.aw-avatar').includes('background: var(--accent-soft)'), '头像没有一个 token 底色');
  /* 头像不再铺站点头像图：那张是模糊渐变，64px 里认不出东西 */
  assert.ok(!/awAva\.style\.backgroundImage/.test(indexHtml), 'index.html 还在给作者卡头像铺图');
  assert.ok(!/has-img/.test(indexHtml), '还在加一个 CSS 里从来没有的 .has-img');
  assert.ok(/awAva\.textContent\s*=/.test(indexHtml), '作者卡头像没有回填字母');
}, 'P-120');

/* ---------- 简约化补丁（外部给的锚点是另一套仓库，这里守等价落点） ---------- */

t('P3-16 正文链接：静态下划线 + 键盘 focus 与 hover 同款', () => {
  assert.ok(/border-bottom:\s*1px solid var\(--line-strong\)/.test(rule('.md a')),
    '正文链接没有静态下划线（触屏认不出哪几个词能点）');
  const hv = css.match(/\.md a:hover[^{]*\{[^}]*\}/)?.[0] || '';
  assert.ok(/\.md a:focus-visible/.test(hv), 'focus-visible 没有和 hover 共用同一条规则（键盘用户没有反馈）');
  assert.ok(/border-bottom-color:\s*var\(--accent\)/.test(hv), 'hover/focus 没有把底线换成 accent');
  /* 补丁要求「不改全局 a」——一改导航、卡片、标签会全部多出下划线 */
  assert.ok(!/^\s*a\s*\{[^}]*text-decoration:\s*underline/m.test(css), '全局 a 被加了下划线');
}, 'P-122');

t('P3-17 首页卡圆角走 --radius，没有写死的 12px', () => {
  /* 打印块里另有一条同名选择器（只写 break-inside），rule() 只取第一条会抓错 */
  const home = [...css.matchAll(/main\.home \.post-card\s*\{([^}]*)\}/g)]
    .map((m) => m[1]).find((r) => /border-radius/.test(r)) || '';
  assert.ok(/border-radius:\s*var\(--radius\)/.test(home), `首页卡没有走 token：${home.slice(0, 80)}`);
  assert.ok(!/border-radius:\s*12px/.test(home), '首页卡还写死 12px（plum 18px / ink 5px 会被吃掉）');
  assert.ok(/--radius:\s*10px/.test(rule(':root')), '基准半径不是 10px');
}, 'P-122');

t('P3-18 基础层首页卡 hover 只换边框与底色（主题那档的位移由 check-desktop 量）', () => {
  const hv = rule('main.home .post-card:hover');
  /* 这条只守基础层：安知鱼主题块里另写了 translateY(-5px) + 封面 scale(1.045)，
     那是 demo 的行为，由 check-desktop 的「轻微上浮 ≤8px」量计算样式。
     名字里写明「基础层」—— 以前叫「首页卡 hover 不位移」，读起来像全站事实，
     实际被主题块盖住，属于「判据只验了它自己那一步的产物」。 */
  assert.ok(hv && !/transform/.test(hv), `基础层首页卡 hover 还有位移：${hv}`);
  assert.ok(!/main\.home \.post-card:hover \.thumb/.test(css), '封面还在 hover 缩放（划过时抖两下）');
  assert.ok(/background:\s*var\(--bg-soft\)/.test(hv), 'hover 没有底色反馈');
  assert.ok(/border-color:\s*color-mix\(in srgb, var\(--accent\) 32%/.test(hv), 'hover 没有边框加深');
  /* 位移撤掉后，触屏段那条 transform:none 就是死规则，不能留着装样子 */
  const touch = atBlock('@media (hover: none) and (pointer: coarse) {');
  assert.ok(!/main\.home \.post-card:hover/.test(touch), '触屏段还在覆盖已不存在的位移');
}, 'P-122');

t('P3-19 打印：代码块浅灰底，token 洗白后仍划得出边界', () => {
  const pr = atBlock('@media print {');
  const block = pr.match(/\.md pre\.code-block\s*\{([^}]*)\}/)?.[1] || '';
  assert.ok(/background:\s*#f5f5f5\s*!important/.test(block), '打印代码块没有浅灰底（和纸面融成一片）');
  assert.ok(/--bg-soft:\s*#fff\s*!important/.test(pr), 'token 洗白段没了（浅灰底的前提）');
}, 'P-122');

t('P3-20 圆角分层：基础层 10 / 小元素 6 / 形状 999+50%，安知鱼块内自洽', () => {
  /* 安知鱼是大圆角主题（--radius 16px、卡片 20/22、横幅 26）——那是它的签名。
     判据不能再要求全站只有 10/6/999：产品形态变了，旧判据会把唯一主题判死。
     守护点移到两条独立事实上：① 基础层（安知鱼块之外）仍严格归层；
     ② 安知鱼块内的圆角自洽，--radius 16 与它的大容器档一致，不出现 5/18 这种漂移。 */
  const start = css.indexOf(':root[data-theme="anzhiyu"]');
  assert.ok(start >= 0, '安知鱼主题块不在主表里');
  /* 主题块到 @media print 之前（打印段会洗白圆角，不属于主题装饰） */
  const printAt = css.indexOf('@media print', start);
  const end = printAt < 0 ? css.length : printAt;
  const baseCss = css.slice(0, start) + css.slice(end);
  const azCss = css.slice(start, end);
  const nums = [...baseCss.matchAll(/border-radius:\s*(\d+)px/g)].map((m) => Number(m[1]));
  const stray = nums.filter((n) => n !== 10 && n !== 6 && n !== 999);
  assert.equal(stray.length, 0, `基础层还有 ${stray.length} 处没归层：${[...new Set(stray)].sort((a,b)=>a-b).join('/')}px`);
  assert.ok(nums.filter((n) => n === 999).length >= 17, '胶囊圆角被撤了');
  assert.ok((css.match(/border-radius:\s*50%/g) || []).length >= 24, '圆形 50% 被撤了');
  /* 大容器档：`10px` 与 `var(--radius)` 是同一档（基准 :root 里 --radius 就是 10px，
     见本函数末尾那条断言）。只数字面量会漏掉改用 token 的规则——那是归层，不是漂移。 */
  const token10 = (baseCss.match(/border-radius:\s*var\(--radius\)/g) || []).length;
  assert.ok(nums.filter((n) => n === 10).length + token10 >= 62, `大容器档没成为主值（10px ${nums.filter((n) => n === 10).length} + var(--radius) ${token10}）`);
  /* 安知鱼块内：--radius 必须是 16px，且只允许 4/10/11/14/16/18/20/22/26/999 这几档。
     注入验证：把 16 改成 18（全局漂移）或往基础层塞 12px，两条都该红。 */
  assert.ok(azCss.includes('--radius: 16px'), '安知鱼的 --radius 不是 16px');
  const azNums = [...azCss.matchAll(/border-radius:\s*(\d+)px/g)].map((m) => Number(m[1]));
  const azStray = azNums.filter((n) => ![4, 10, 11, 14, 16, 18, 20, 22, 26, 999].includes(n));
  assert.ok([...new Set(azStray)].length === 0, `安知鱼块内有漂移圆角：${[...new Set(azStray)].join('/')}px`);
  assert.ok(/--radius:\s*10px/.test(rule(':root')), '基准 :root 的 --radius 没归一');
}, 'P-123');

/* 即刻条：静态壳的兜底文案和 hero 副标题逐字重复，SSR 必须换成站点最近更新日期。
   两条分开验 —— 只验替换函数在不在，不改模板也会绿；只验模板有 id，SSR 漏了照样重复。 */
t('即刻条：SSR 用站点最近更新日期与链接替换兜底文案', () => {
  const src = readFileSync(join(ROOT, 'src/index.js'), 'utf8');
  assert.ok(indexHtml.includes('id="notice-text"'), '模板没有即刻文案挂载点');
  assert.ok(indexHtml.includes('id="notice-link"'), '模板没有即刻链接挂载点');
  assert.ok(/function renderNotice\s*\(/.test(src), '没有 renderNotice 替换函数');
  assert.ok(/listRes\?\.data\?\.posts\?\.\[0\]/.test(src), '取错了文章：listQuery 的文章在 .data.posts，不在顶层');
  assert.ok(/renderNotice\(body, listRes\)/.test(src), 'renderNotice 没接进 injectTheme');
  assert.ok(
    /站点最近更新 · \$\{esc\(stamp\)\}/.test(src) && /localDay\(first\.published_at/.test(src),
    '即刻条没有用最新文章的日期替换（还在印兜底文案或重复标题）'
  );
  assert.ok(/\/p\/\$\{encodeURIComponent\(first\.slug\)\}/.test(src), '即刻条链接没指向那篇文章');
});

/* 最新卡遮罩：封面六张收敛到蓝紫一套（P-147），遮罩再盖中性黑就把整卡洗成
   全站唯一的灰黑色块。判据落在「遮罩里每个 rgb 都在蓝紫色阶」——
   只查「没有 rgba(0,0,0)」会放过 rgba(30,30,30) 这类深灰，
   只查「有 linear-gradient」则任何颜色都能过。改回黑/灰/绿都必须红。 */
t('最新卡遮罩走主色深阶，不把蓝紫封面洗成灰黑', () => {
  const mask = rule('.hf-mask');
  assert.ok(/linear-gradient/.test(mask), `.hf-mask 没有渐变：${mask}`);
  const rgbs = [...mask.matchAll(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/g)]
    .map((m) => [Number(m[1]), Number(m[2]), Number(m[3])]);
  assert.ok(rgbs.length >= 2, `遮罩渐变没有两个色标：${mask}`);
  for (const [r, g, b] of rgbs) {
    assert.ok(b - r >= 12 && b - g >= 12,
      `遮罩色 rgb(${r}, ${g}, ${b}) 不在蓝紫色阶 (B-R=${b - r} B-G=${b - g})`);
  }
});

/* hero 装饰：手机端四块 icO 从散落的四个 right/top 收成右上角 2×2 簇。
   判据落在「x 只有两个值、y 只有两个值」—— 散乱写法四个 right 各不同，
   只验块数或尺寸会漏掉「缩了但仍撒在标题四周」。 */
t('手机端 hero 装饰收成 2×2 紧凑簇', () => {
  /* 640 断点在 CSS 里出现多次，必须找「含 .hb-ico.i1」的那一个，
     否则量到的是前面别的 media 段里的桌面定位（148/80/176/28）。 */
  const at = [...css.matchAll(/@media \(max-width: 640px\)\s*\{/g)]
    .map((m) => m.index)
    .find((i) => css.slice(i, css.indexOf('\n}', i)).includes('.hb-ico.i1'));
  assert.ok(at !== undefined, '找不到手机段里的 .hb-ico 定位');
  const seg = css.slice(at, css.indexOf('\n}', at));
  const right = [...seg.matchAll(/\.hb-ico\.i\d\s*\{[^}]*right:\s*(\d+)px/g)].map((m) => Number(m[1]));
  const top = [...seg.matchAll(/\.hb-ico\.i\d\s*\{[^}]*top:\s*(\d+)px/g)].map((m) => Number(m[1]));
  assert.equal(right.length, 4, `手机段有 ${right.length} 块图标定位，应是 4`);
  assert.equal(new Set(right).size, 2, `right 有 ${new Set(right).size} 个值，散成多列了：${right}`);
  assert.equal(new Set(top).size, 2, `top 有 ${new Set(top).size} 个值，散成多行了：${top}`);
  const xs = [...new Set(right)].sort((a, b) => a - b);
  const ys = [...new Set(top)].sort((a, b) => a - b);
  /* 块宽 30px：两列的 right 差、两行的 top 差都要 ≥30 才不重叠。 */
  assert.ok(xs[1] - xs[0] >= 30, `两列 right 差 ${xs[1] - xs[0]}px，块会重叠`);
  assert.ok(ys[1] - ys[0] >= 30, `两行 top 差 ${ys[1] - ys[0]}px，块会重叠`);
});

/* 夜读横幅语言（2027-01-01）：四处横幅共用同一套 --bn-skin（底部靛紫渐隐线
   + 92° 蒙版），文章页 .post-head 抬头也从「白卡里淡入一张图」改成
   同款横幅。2027-01-01 阶段 3 起浅色为基底、夜读暗色在 [data-mode="dark"]
   块覆盖同一组 --bn-* 变量；图片 URL 收进 --bn-hero/--bn-arch/--bn-friends/
   --bn-post 四个变量，规则里不再出现硬编码 URL。
   判据落在「四处都吃同一个变量」——只查各自有 background
   会放过有人把其中一处蒙版换回 100deg / 旧色阶的漂移。 */
t('夜读横幅语言：四处共用 --bn-skin，文章抬头也是同款横幅', () => {
  assert.ok(/--bn-skin:\s*linear-gradient\(90deg,[^;]*bottom\s*\/\s*100% 1px no-repeat,\s*linear-gradient\(92deg/.test(css),
    '--bn-skin 不是「底部渐隐线 + 92° 蒙版」两层');
  assert.ok(/background:\s*var\(--bn-skin\),\s*var\(--bn-hero\)/.test(rule(':root[data-theme="anzhiyu"] .hero-brand')),
    '.hero-brand 没吃 --bn-skin + --bn-hero');
  assert.ok(/background:\s*var\(--bn-skin\),\s*var\(--bn-img\)/.test(css),
    '归档/友链横幅没吃 --bn-skin');
  const head = rule(':root[data-theme="anzhiyu"] main.wrap-post .post-head');
  assert.ok(/background:\s*var\(--bn-skin\),\s*var\(--bn-post\)/.test(head),
    '文章抬头不是同款横幅（没吃 --bn-post + --bn-skin）');
  assert.ok(/border-radius:\s*16px 16px 0 0/.test(head), '文章抬头圆角没跟白卡 16px 对齐');
  assert.ok(/min-height:\s*176px/.test(head), '文章抬头没对齐 176px 横幅高度');
  assert.ok(/main\.wrap-post \.post-head \{\s*display: block !important; min-height: 0 !important;/.test(css),
    '打印段没洗文章抬头横幅');
  /* 双版图片：暗色块必须覆盖全部 URL 变量，且每个 ?v= 哈希与文件字节一致
     （换图不改哈希 = CF 边缘一年 immutable 会一直吐旧图）。 */
  const darkAt = css.indexOf(':root[data-theme="anzhiyu"][data-mode="dark"] {');
  assert.ok(darkAt > 0, '暗色主题块不存在');
  const darkSeg = css.slice(darkAt, css.indexOf('}', darkAt));
  for (const v of ['--bn-skin', '--bn-bg', '--bn-fg', '--bn-fg-2', '--bn-fg-3', '--bn-chip', '--bn-chip-bd', '--bn-bd', '--bn-hero', '--bn-arch', '--bn-friends', '--bn-post']) {
    assert.ok(darkSeg.includes(v + ':'), `暗色块没覆盖 ${v}：浅色值会漏进暗色模式`);
  }
  for (const m of css.matchAll(/\/banners\/([a-z-]+\.webp)\?v=([0-9a-f]{8})/g)) {
    const p = join(ROOT, 'public/banners', m[1]);
    assert.ok(existsSync(p), `横幅文件不存在：${p}`);
    const h = createHash('sha256').update(readFileSync(p)).digest('hex').slice(0, 8);
    assert.equal(h, m[2], `${m[1]} 的 ?v=${m[2]} 与文件字节不符（应为 ${h}）`);
  }
  /* 窄屏分流（2027-01-02）：≤899px 媒体查询把 4 个 URL 变量换成 -sm 图，
     浅/深两主题各 4 条；大屏仍是 1920 原图。8 条少一条 = 某主题某页漏小图。 */
  const smQ = css.match(/@media \(max-width: 899px\) \{[\s\S]*?\n\}/)?.[0] || '';
  assert.ok(smQ.includes('--bn-hero') && smQ.includes('--bn-arch') && smQ.includes('--bn-friends') && smQ.includes('--bn-post'),
    '窄屏分流媒体查询缺 URL 变量');
  assert.equal((smQ.match(/-sm\.webp/g) || []).length, 8, `-sm 图应出现 8 条（4 图 × 浅深两主题），实际 ${(smQ.match(/-sm\.webp/g) || []).length}`);
  /* 覆盖块选择器必须压过基底/暗色块：:root[data-theme]=(0,2,0)、
     :root[data-theme][data-mode]=(0,3,0)（:root 与属性各算 class 级），
     html:root 只有 (0,1,1) 会输——实测漏过；html:root:root=(0,2,1)、
     加 [data-mode]=(0,3,1) 才压得住。不写 [data-theme]，TC-06 计数不涨。 */
  assert.ok(/html:root:root \{ --bn-hero:/.test(smQ), '浅色覆盖块特异性不足（须 html:root:root）');
  assert.ok(/html:root:root\[data-mode="dark"\] \{ --bn-hero:/.test(smQ), '暗色覆盖块特异性不足（须 html:root:root[data-mode="dark"]）');
  assert.ok(!smQ.includes('[data-theme='), '分流块不许带 [data-theme]，TC-06 骨架计数会涨');
  assert.ok(!/-sm\.webp/.test(css.slice(0, css.indexOf('@media (max-width: 899px)'))), '大屏基底变量不该直接吃 -sm 图');
}, 'P-153');

/* 横幅 preload（2027-01-02，任务③）：src/banners.js 的清单与 CSS 三面对账 +
   注入脚本判据与 CSS 同源。这里要是红了，多半是改了横幅图或 899 断点
   但只改了一处 —— preload 的 URL 与 CSS 吃的差一个字符，浏览器就当两个资源，
   提前下的那份全程没人用（103 段同款事故，preload 版）。 */
t('横幅 preload：banners.js 清单与 CSS 同源，注入脚本判据与分流断点一致', () => {
  for (const [kind, m] of Object.entries(BANNER_PRELOADS)) {
    /* 四个档位一条都不能少：l/lsm=浅色大/小屏，d/dsm=暗色大/小屏 */
    for (const k of ['l', 'lsm', 'd', 'dsm']) {
      assert.ok(typeof m[k] === 'string' && m[k].startsWith('/banners/'), `${kind}.${k} 缺 URL`);
      assert.ok(css.includes(`"${m[k]}"`) || css.includes(`${m[k]}`), `${kind}.${k}=${m[k]} 在 CSS 里找不到（改图没同步清单，或反之）`);
    }
    /* 与文件字节对账：URL 里的 ?v= 必须等于文件 sha256 前 8 位 */
    for (const k of ['l', 'lsm', 'd', 'dsm']) {
      const mm = m[k].match(/\/banners\/([a-z-]+\.webp)\?v=([0-9a-f]{8})$/);
      assert.ok(mm, `${kind}.${k} 不是「/banners/名.webp?v=8位哈希」形态：${m[k]}`);
      const p = join(ROOT, 'public/banners', mm[1]);
      assert.ok(existsSync(p), `横幅文件不存在：${p}`);
      const h = createHash('sha256').update(readFileSync(p)).digest('hex').slice(0, 8);
      assert.equal(h, mm[2], `${kind}.${k} ${mm[1]} 的 ?v=${mm[2]} 与文件字节不符（应为 ${h}）`);
    }
    const tag = bannerPreloadTag(kind);
    assert.ok(tag.startsWith('<script>') && tag.endsWith('</script>'), `${kind} 的注入标签不是一段内联脚本`);
    /* 判据必须与 CSS 同源：读 data-mode（themeboot 写好的属性）、
       899 断点（与 --bn-* 分流媒体查询同一个数）、data-theme 守卫
       （横幅规则全在 :root[data-theme="anzhiyu"] 底下）。 */
    assert.ok(tag.includes('data-mode') && tag.includes('data-theme') && tag.includes('"anzhiyu"'), `${kind} 注入脚本缺 data-mode/data-theme 判据`);
    assert.ok(tag.includes('max-width: 899px'), `${kind} 注入脚本的窄屏断点与 CSS 分流（899）不一致`);
    assert.ok(tag.includes('rel="preload"') && tag.includes('as="image"'), `${kind} 注入脚本不是 image preload`);
    /* 四档 URL 全进脚本、别的页的图不串门 */
    for (const k of ['l', 'lsm', 'd', 'dsm']) assert.ok(tag.includes(m[k]), `${kind} 注入脚本缺 ${m[k]}`);
    for (const other of Object.keys(BANNER_PRELOADS)) {
      if (other === kind) continue;
      for (const k of ['l', 'lsm', 'd', 'dsm']) assert.ok(!tag.includes(BANNER_PRELOADS[other][k]), `${kind} 注入脚本串进了 ${other} 的图`);
    }
    /* 只有首页 hero 是 LCP，给 fetchpriority=high；其余页不抢正文首图带宽。
       必须是 setAttribute 形式：e.fetchpriority= 的 IDL 反射在这份 Chrome
       不落 attribute（真机探针验过），断言锁死写法防止改回去。 */
    assert.ok((kind === 'hero') === tag.includes('setAttribute("fetchpriority","high")'), `${kind} 的 fetchpriority 档位不对（只有 hero 该有 high，且必须 setAttribute）`);
  }
  /* 换主题不发 preload：把 data-theme 守卫删了，非安知鱼主题会白下一张它没有的图 */
  assert.ok(bannerPreloadTag('') === '' && bannerPreloadTag(undefined) === '', '未知 kind 应返回空串而不是注入垃圾');
});

t('横幅 preload：injectTheme 按页注入，replacement 用函数形式', () => {
  /* 注入必须挂在 isPagePath 底下 —— 后台/登录页不注入，别把横幅脚本带进 admin */
  const wiring = indexSrc.slice(indexSrc.indexOf('横幅 preload（2027-01-02，任务③）'), indexSrc.indexOf('横幅 preload（2027-01-02，任务③）') + 900);
  assert.ok(wiring.includes('isPagePath(url.pathname)'), '横幅注入没挂在 isPagePath 守卫下，后台页会被带上脚本');
  for (const marker of ["'hero-brand'", "'arch-shell'", "'friend-apply'", "'wrap-post'"]) {
    assert.ok(wiring.includes(marker), `页面识别缺 ${marker} 标记（按 body 识别，不按路由表）`);
  }
  /* 注入点必须走函数形式 replacement（$ 展开陷阱，见 test-replace-injection.mjs） */
  assert.ok(/bannerPreloadTag\(bn\)\}<\/head>`\)/.test(wiring), '横幅注入没用函数形式 replacement');
});

console.log(fails.length ? `\n✗ ${fails.length} 项视觉修复断言失败` : '');
process.exit(fails.length ? 1 : 0);
