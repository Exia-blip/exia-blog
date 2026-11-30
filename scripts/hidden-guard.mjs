#!/usr/bin/env node
/**
 * hidden 兜底守卫：自动发现「靠 hidden 属性切换」的元素，判断作者样式有没有
 * 把 UA 的 [hidden]{display:none} 顶掉，缺规则就补上。
 *
 *   node scripts/hidden-guard.mjs             # 体检 + 报告（不改文件）
 *   node scripts/hidden-guard.mjs --fix       # 自动补规则并重建 SRI
 *   node scripts/hidden-guard.mjs --check     # CI：有缺口就 exit 1
 *   node scripts/hidden-guard.mjs --verbose   # 连「安全」的也逐条列出来
 *
 * 为什么不是手写登记表：手写表按**类名**登记，`<img id="ava-img" hidden>` 这种
 * 没有类名的元素根本进不了表（P-145 就是这么漏掉第 2 个真 bug 的）。
 * 自动发现从两个通道来：
 *
 *   A. HTML 字面 hidden —— 标记里写死 `hidden` 的元素（编辑器头像、搜索清空…）。
 *      这一类最多，也最容易漏：CSS 给同元素配了 display 的那天，属性就悄悄失效了。
 *   B. JS 切换点 —— `x.hidden = false` 这种。变量回溯到 `$('id')` /
 *      `getElementById` / `querySelector('.cls')` / `createElement + className`。
 *      回溯不出来的（数据对象的 `.hidden` 字段、动态拼 id）归入「未定位」，
 *      只提示不判红 —— 它们大多是 `d.hidden = checked` 这种业务字段，不是 DOM。
 *
 * 判定「要不要补」用的是**选择器命中 + 权重**，不是「看到 hidden 就补」：
 * 作者样式给元素写的 display 权重必须 ≥ UA 的 [hidden]（0,1,0）才会顶掉它。
 * 所以 `img{display:block}`（0,0,1）压不住，`.ava-drop img`（0,1,1）才压得住。
 * 权重不够的不补 —— 主表 CSS 预算只剩三位数，多补一条就是真金白银。
 *
 * 补出来的规则统一放在文件末尾的标记区里，脚本整块重写，手改会被覆盖。
 */
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, dirname } from 'node:path';
import { spawnSync } from 'node:child_process';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => readFileSync(join(ROOT, p), 'utf8');
const ARGS = new Set(process.argv.slice(2));
const FIX = ARGS.has('--fix');
const CHECK = ARGS.has('--check');
const VERBOSE = ARGS.has('--verbose');

/* ───────────────────────── 一、HTML：元素表 ───────────────────────── */

const VOID = new Set('area base br col embed hr img input link meta param source track wbr'.split(' '));

/** 剥脚本与样式的内容：里面 `a.innerHTML = '<div …>'` 会让栈算错。 */
const stripEmbedded = (html) =>
  html.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '').replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, '');

const ATTR = /\s([\w:-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g;

function parseHtml(html, file) {
  const els = [];
  const stack = [];
  const re = /<(\/?)([a-zA-Z][\w:-]*)((?:"[^"]*"|'[^']*'|[^>"'])*?)(\/?)>/g;
  let m;
  while ((m = re.exec(html))) {
    const [, closing, rawTag, attrText, selfClose] = m;
    const tag = rawTag.toLowerCase();
    if (closing) {
      const i = stack.map((x) => x.tag).lastIndexOf(tag);
      if (i >= 0) stack.length = i;
      continue;
    }
    const el = { tag, id: null, classes: [], attrs: new Set(), hidden: false, ancestors: stack.slice(), file };
    let a;
    ATTR.lastIndex = 0;
    while ((a = ATTR.exec(attrText))) {
      const key = a[1].toLowerCase();
      const val = a[2] ?? a[3] ?? a[4] ?? '';
      el.attrs.add(key);
      if (key === 'id') el.id = val;
      if (key === 'class') el.classes = val.split(/\s+/).filter(Boolean);
      if (key === 'hidden') el.hidden = true;
    }
    els.push(el);
    if (!VOID.has(tag) && !selfClose) stack.push(el);
  }
  return els;
}

const HTML_FILES = readdirSync(join(ROOT, 'public')).filter((f) => f.endsWith('.html'));
const PAGES = new Map(HTML_FILES.map((f) => [f, parseHtml(stripEmbedded(read(`public/${f}`)), `public/${f}`)]));
const ALL_ELS = [...PAGES.values()].flat();

/* ───────────────────────── 二、JS：切换点 ───────────────────────── */

const JS_FILES = [
  ...readdirSync(join(ROOT, 'public'))
    .filter((f) => f.endsWith('.js') && f !== 'sw.js')
    .map((f) => `public/${f}`),
  'src/admin-pages.js',
  'src/index.js',
];

const RESOLVERS = [
  /* $('id') / $('id', root) —— 本项目里 $ 就是 getElementById 的别名 */
  { re: /\$\(\s*['"]([^'"]+)['"]/, kind: 'id' },
  { re: /getElementById\(\s*['"]([^'"]+)['"]/, kind: 'id' },
  { re: /querySelector(?:All)?\(\s*['"]([^'"]+)['"]/, kind: 'selector' },
  { re: /createElement\(\s*['"]([^'"]+)['"]/, kind: 'tag' },
];

/** 把 `querySelector` 的参数（可能带后代/复合）拆成能拿去匹配的形态。 */
function identityFromSelector(sel, base = {}) {
  const s = sel.trim().split(/[\s>+~]+/).filter(Boolean).pop() || '';
  const el = { tag: base.tag || null, id: null, classes: [], attrs: new Set(), hidden: true, ancestors: [], file: base.file };
  const tagM = s.match(/^([a-zA-Z][\w-]*|\*)/);
  if (tagM && tagM[1] !== '*') el.tag = tagM[1].toLowerCase();
  const idM = s.match(/#([\w-]+)/);
  if (idM) el.id = idM[1];
  for (const c of s.matchAll(/\.([\w-]+)/g)) el.classes.push(c[1]);
  for (const a of s.matchAll(/\[([\w-]+)/g)) el.attrs.add(a[1].toLowerCase());
  return el;
}

/** 变量回溯：取同文件里该行之前最近的一条声明，再解析右值。 */
function resolveVar(src, name, at) {
  const re = new RegExp(`(?:const|let|var)\\s+${name}\\s*=\\s*([^;\\n]+)`, 'g');
  let best = null;
  let m;
  while ((m = re.exec(src))) if (m.index < at) best = m[1].trim();
  if (!best) return { why: '找不到声明' };
  for (const { re: r, kind } of RESOLVERS) {
    const hit = best.match(r);
    if (!hit) continue;
    if (kind === 'id') {
      const el = ALL_ELS.find((x) => x.id === hit[1]);
      if (!el) return { why: `#${hit[1]} 不在任何 HTML 里` };
      return { el };
    }
    if (kind === 'selector') return { el: identityFromSelector(hit[1]) };
    /* createElement：类名得另找 `X.className = '…'` / `X.classList.add('…')` */
    const cls = [];
    for (const c of src.matchAll(new RegExp(`\\b${name}\\.(?:className\\s*=\\s*|classList\\.add\\()['"\`]([^'"\`]+)['"\`]`, 'g'))) {
      cls.push(...c[1].split(/\s+/).filter(Boolean));
    }
    if (!cls.length) return { why: `${hit[1]} 动态创建但没追踪到类名` };
    return { el: { tag: hit[1].toLowerCase(), id: null, classes: cls, attrs: new Set(), hidden: true, ancestors: [], file: null } };
  }
  return { why: '右值不是取元素的写法' };
}

function jsTogglers() {
  const out = [];
  const unresolved = [];
  for (const file of JS_FILES) {
    const src = read(file);
    for (const m of src.matchAll(/\b([A-Za-z_$][\w$]*)\s*\.hidden\s*=(?!=)/g)) {
      const name = m[1];
      const line = src.slice(0, m.index).split('\n').length;
      /* `p.hidden = 0` 是 SQL 里的列比较（WHERE p.hidden = 0），不是 DOM。 */
      if (/^\s*[0-9]/.test(src.slice(m.index + m[0].length))) continue;
      /* 数据对象（`const d = {…}`）上的 .hidden 是业务字段，不是 DOM —— 静默跳过，
         否则报告里会灌进一堆 `d.hidden = checked` 这种噪音。 */
      if (new RegExp(`(?:const|let|var)\\s+${name}\\s*=\\s*[\\[{]`).test(src)) continue;
      const r = resolveVar(src, name, m.index);
      if (r.el) out.push({ el: r.el, from: `${file}:${line} ${name}.hidden =`, file });
      else unresolved.push({ from: `${file}:${line} ${name}.hidden =`, why: r.why });
    }
    for (const m of src.matchAll(/setAttribute\(\s*['"]hidden['"]|toggleAttribute\(\s*['"]hidden['"]/g)) {
      const line = src.slice(0, m.index).split('\n').length;
      unresolved.push({ from: `${file}:${line} ${m[0]}`, why: '属性写法，拿不到元素' });
    }
  }
  return { out, unresolved };
}

/* ───────────────────────── 三、CSS：规则与权重 ───────────────────────── */

const stripCssComments = (s) => s.replace(/\/\*[\s\S]*?\*\//g, '');

function cssRules(text) {
  const out = [];
  /* 只抓一层花括号：`@media (…) { .a{…} }` 的外层头会被回溯掉，内层规则照样抓到。 */
  for (const m of text.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    const selText = m[1].trim();
    if (!selText || selText.startsWith('@')) continue;
    const display = [...m[2].matchAll(/display\s*:\s*([^;}\s]+)/g)].map((d) => d[1].toLowerCase());
    out.push({ selectors: splitTop(selText), display, index: m.index });
  }
  return out;
}

/** 按顶层逗号切（`:not(.a,.b)` 里的逗号不能切）。 */
function splitTop(text) {
  const out = [];
  let depth = 0;
  let cur = '';
  for (const ch of text) {
    if (ch === '(') depth++;
    if (ch === ')') depth--;
    if (ch === ',' && depth === 0) { out.push(cur.trim()); cur = ''; continue; }
    cur += ch;
  }
  if (cur.trim()) out.push(cur.trim());
  return out.filter(Boolean);
}

/** 按层切一条选择器（后代 / 子代 / 兄弟），顺手剥掉伪类 */
const partsOf = (sel) =>
  sel
    .replace(/::?[a-zA-Z-]+\([^)]*\)/g, '')   // :not(…) / ::before(…) 整段丢
    .replace(/:[\w-]+/g, '')                  // :hover / :only-child 这类裸伪类
    .split(/[\s>+~]+/)
    .filter(Boolean);

function weight(sel) {
  let id = 0;
  let cls = 0;
  let type = 0;
  for (const part of partsOf(sel)) {
    for (const _ of part.matchAll(/#[\w-]+/g)) id++;
    for (const _ of part.matchAll(/\.[\w-]+/g)) cls++;
    for (const _ of part.matchAll(/\[[^\]]*\]/g)) cls++;
    for (const _ of part.matchAll(/:[\w-]+/g)) cls++;
    const t = part.match(/^[a-zA-Z][\w-]*/);
    if (t) type++;
  }
  return id * 10000 + cls * 100 + type;
}

const hasClass = (el, c) => el.classes.includes(c);

function subjectMatches(sel, el) {
  if (/::/.test(sel)) return false; // 伪元素不影响元素本身
  /* `:not([hidden])` 对 hidden 元素恒不成立 —— `.cmt-form .ts-wrap:not([hidden])` 就是这类。 */
  if (/:not\(\s*\[hidden\]\s*\)/.test(sel) && el.hidden) return false;
  const parts = partsOf(sel);
  if (!parts.length) return false;
  const subj = parts[parts.length - 1];
  const hasOwn = !!subj.match(/[.#]/);
  /* 动态创建的元素没祖先链，纯标签选择器（`button{…}`、`.ed-tools button`）会把它
     连同页面上所有 button 一起命中 —— 那种命中是噪音，不是证据。
     只有主体能靠自己的类名/id 锚定的选择器才算数。 */
  if (!el.ancestors.length && !hasOwn) return false;
  const tagM = subj.match(/^([a-zA-Z][\w-]*)/);
  if (tagM && el.tag && tagM[1].toLowerCase() !== el.tag) return false;
  const idM = subj.match(/#([\w-]+)/);
  if (idM && idM[1] !== el.id) return false;
  for (const c of subj.matchAll(/\.([\w-]+)/g)) if (!hasClass(el, c[1])) return false;
  for (const a of subj.matchAll(/\[([\w-]+)/g)) {
    const key = a[1].toLowerCase();
    if (key === 'hidden' ? !el.hidden : !el.attrs.has(key)) return false;
  }
  /* 祖先段：有祖先链才校验（动态元素已在上面收口）。 */
  if (el.ancestors.length) {
    for (const anc of parts.slice(0, -1)) {
      const want = anc.match(/^([a-zA-Z][\w-]*)/);
      const wId = anc.match(/#([\w-]+)/);
      const wCls = [...anc.matchAll(/\.([\w-]+)/g)].map((x) => x[1]);
      const ok = el.ancestors.some(
        (a) =>
          (!want || a.tag === want[1].toLowerCase()) &&
          (!wId || a.id === wId[1]) &&
          wCls.every((c) => a.classes.includes(c))
      );
      if (!ok) return false;
    }
  }
  return true;
}

/* ───────────────────────── 四、判定 ───────────────────────── */

const CSS_SRC = stripCssComments(read('src/style.css'));
/* 页面内联样式也要看：`.chat-jump[hidden]` 就在 chat.html 里。 */
const INLINE = [
  { file: 'public/chat.html', text: stripCssComments((read('public/chat.html').match(/<style[^>]*>([\s\S]*?)<\/style>/i) || [, ''])[1]) },
  { file: 'public/music.js', text: stripCssComments((read('public/music.js').match(/const CSS\s*=\s*`([\s\S]*?)`/) || [, ''])[1]) },
];
const ALL_RULES = [
  ...cssRules(CSS_SRC).map((r) => ({ ...r, src: 'css' })),
  ...INLINE.flatMap((x) => cssRules(x.text).map((r) => ({ ...r, src: x.file }))),
];

/** 元素身上有没有 `display`（非 none）且权重压得过 UA 的那条规则。 */
function hitBy(rulesForEl, el) {
  let best = null;
  for (const r of rulesForEl) {
    for (const sel of r.selectors) {
      if (!subjectMatches(sel, el)) continue;
      const w = weight(sel);
      if (w < 100) continue; // (0,0,1) 及以下动不了 UA 那条
      for (const d of r.display) {
        if (d === 'none') continue;
        if (!best || w > best.w) best = { sel, w, src: r.src, index: r.index };
      }
    }
  }
  return best;
}

/** 候选兜底选择器：自己的类 → 自己的 id → 最近带类的祖先做后代收口。 */
function candidates(el) {
  const out = [];
  for (const c of el.classes) out.push(`.${c}[hidden]`);
  if (el.id) out.push(`#${el.id}[hidden]`);
  for (const a of [...el.ancestors].reverse()) for (const c of a.classes) out.push(`.${c} [hidden]`);
  return [...new Set(out)];
}

/** 这条候选选择器的兜底规则在哪、权重多少。找不到就是 null。 */
function fallbackFor(cand) {
  for (const r of ALL_RULES) {
    if (!r.display.includes('none')) continue;
    if (!r.selectors.includes(cand)) continue;
    return { sel: cand, w: weight(cand), src: r.src, index: r.index };
  }
  return null;
}

/** 兜底真的赢了吗：权重高者胜；同权重看谁在后面（作者样式按源序）。 */
function beats(fb, hit) {
  if (!fb) return false;
  if (fb.w !== hit.w) return fb.w > hit.w;
  return fb.src === hit.src ? fb.index > hit.index : true;
}

/* 主表预算只认 src/style.css，所以归属要跟「这段样式住哪」一致：
   chat.html 的内联 CSS 收 /chat 专属件，music.js 的注入样式收音乐球，
   其余（含 .chat-dot 这种全站共用）进主表。 */
function homeOf(from) {
  if (from.startsWith('public/chat.js') || from.startsWith('public/chat.html')) return 'chat';
  if (from.startsWith('public/music.js')) return 'music';
  return 'css';
}

/* ───────────────────────── 五、跑 ───────────────────────── */

const found = [];
for (const el of ALL_ELS.filter((x) => x.hidden)) {
  if (!el.id && !el.classes.length) continue; // 无类无 id 没法写选择器
  found.push({ el, from: `${el.file} 字面 hidden`, kind: 'html' });
}
const { out: fromJs, unresolved } = jsTogglers();
found.push(...fromJs.map((x) => ({ ...x, kind: 'js' })));

/* 同一元素可能被两个通道各抓一次：按选择器去重，留信息更全的那条。 */
const seen = new Map();
for (const item of found) {
  const cands = candidates(item.el);
  if (!cands.length) continue;
  const key = cands[0];
  const prev = seen.get(key);
  if (!prev || (prev.kind === 'js' && item.kind === 'html')) seen.set(key, item);
}

const rows = [];
for (const item of seen.values()) {
  const { el } = item;
  const cands = candidates(el);
  const hit = hitBy(ALL_RULES, el);
  /* 逐条候选看谁真能压住：只看「规则存在」不够 —— `.x[hidden]`(0,1,1) 遇到
     `#y{display:flex}`(1,0,0) 存在也白搭。 */
  const fbs = hit ? cands.map(fallbackFor).filter(Boolean) : [];
  const winFb = fbs.find((f) => beats(f, hit));
  const fb = winFb || fbs.sort((a, b) => b.w - a.w)[0] || null;
  const win = !!winFb;
  /* 四档：need 被顶掉且没兜底/兜底压不住（红）；ok 兜底真的赢；
     spare 有兜底但本来压得住（多补的，可留可删）；safe 什么都不用做。 */
  const state = !hit ? (cands.some(fallbackFor) ? 'spare' : 'safe') : win ? 'ok' : 'need';
  rows.push({ el, from: item.from, pick: cands[0], cands, hit, fb, state });
}

const need = rows.filter((r) => r.state === 'need');
const ok = rows.filter((r) => r.state === 'ok');
const spare = rows.filter((r) => r.state === 'spare');
const safe = rows.filter((r) => r.state === 'safe');
const TAGS = { need: '补', ok: 'ok', spare: '冗余', safe: 'safe' };

/* ── 报告 ── */
const pad = (s, n) => {
  const w = [...String(s)].reduce((n2, ch) => n2 + (ch.charCodeAt(0) > 0x2000 ? 2 : 1), 0);
  return String(s) + ' '.repeat(Math.max(0, n - w));
};
console.log(
  `\nhidden 兜底体检 · 切换点 ${rows.length} 个 · 要兜底 ${ok.length + need.length} 个 · 缺 ${need.length} 个` +
    ` · 冗余 ${spare.length} · 不用管 ${safe.length}\n`
);
console.log(`${pad('状态', 6)}${pad('补这条', 26)}${pad('命中它的 display 规则', 30)}来源`);
const shown = [...need, ...ok, ...(VERBOSE ? spare : []), ...(VERBOSE ? safe : [])];
for (const r of shown) {
  const shownSel = r.state === 'need' ? r.pick : r.fb && r.fb.sel ? r.fb.sel : r.pick;
  console.log(`${pad(TAGS[r.state], 6)}${pad(shownSel, 26)}${pad(r.hit ? r.hit.sel : '—', 30)}${r.from}`);
}
if (!VERBOSE && spare.length) {
  console.log(`\n（${spare.length} 个有兜底但本来压得住：${spare.map((r) => (r.fb && r.fb.sel) || r.pick).join(', ')} —— 历史遗留，留着无害，--verbose 看全）`);
}
if (!VERBOSE && safe.length) {
  console.log(`（${safe.length} 个没被任何 display 规则命中，UA 的 hidden 还压得住）`);
}
if (unresolved.length) {
  console.log(`\n未定位 ${unresolved.length} 处（数据字段或动态拼接，多半不是 DOM，人工瞄一眼）：`);
  for (const u of unresolved.slice(0, 8)) console.log(`  - ${u.from} —— ${u.why}`);
  if (unresolved.length > 8) console.log(`  … 还有 ${unresolved.length - 8} 处`);
}

/* ── 补 ── */
/* 升级阶梯：现成规则能赢就用它；否则找一条还没写过、权重又够的候选
   （`#id[hidden]` 通常就够）；再不行才上 `!important`。
   不给阶梯的话，`.x[hidden]` 已经存在但被 `#y{display:flex}` 压着时，
   --fix 会把同一条规则再写一遍，写完仍红 —— 原地打转。 */
function planRule(r) {
  if (!r.hit) return { sel: r.cands.find((c) => !fallbackFor(c)) || r.pick, important: false };
  const exists = r.cands.find((c) => { const f = fallbackFor(c); return f && beats(f, r.hit); });
  if (exists) return { sel: exists, important: false };
  const fresh = r.cands.find((c) => !fallbackFor(c) && weight(c) > r.hit.w);
  if (fresh) return { sel: fresh, important: false };
  return { sel: r.cands.find((c) => !fallbackFor(c)) || r.pick, important: true };
}

if (need.length) {
  const byHome = { css: [], chat: [], music: [] };
  for (const r of need) byHome[homeOf(r.from)].push(planRule(r));
  if (byHome.music.length) {
    console.log(`\n音乐球样式由 JS 注入，脚本不代写：把 ${byHome.music.map((x) => x.sel).join(', ')} 手工加进 public/music.js 的 CSS 串。`);
  }
  const fmt = (list) => list.map((x) => (x.important ? `${x.sel}（要 !important）` : x.sel));
  if (FIX) {
    const written = [];
    if (byHome.css.length) { writeBlock('src/style.css', byHome.css, 'css'); written.push('src/style.css'); }
    if (byHome.chat.length) { writeBlock('public/chat.html', byHome.chat, 'html'); written.push('public/chat.html'); }
    console.log(`\n已写入 ${written.join(' + ') || '（无）'}`);
    if (written.length) {
      /* 必须两步都跑：build-sri 只给 `public/style.css` 这个**产物**算哈希，
         源文件 src/style.css 改了不重建产物，SRI 就是给旧 CSS 签的字（P-131）。 */
      for (const step of ['build-css.mjs', 'build-sri.mjs']) {
        const r = spawnSync(process.execPath, [join(ROOT, 'scripts', step)], { stdio: 'inherit' });
        if (r.status !== 0) { console.error(`${step} 失败`); process.exit(1); }
      }
      console.log('已重建 CSS 与 SRI，重跑一次确认：');
      const again = spawnSync(process.execPath, [process.argv[1], '--check'], { stdio: 'inherit' });
      process.exit(again.status);
    }
  } else {
    const targets = Object.entries(byHome).filter(([, v]) => v.length).map(([k, v]) => `${k}: ${fmt(v).join(', ')}`);
    console.log(`\n加 --fix 自动补上 →\n  ${targets.join('\n  ')}`);
  }
}

/* 反向：写了兜底却没有任何切换点，说明规则过期了（元素删了/改名了）。
   分两级：源码里彻底找不到类名 = 过期可删；找得到但自动发现没覆盖到
   （元素在 SSR 模板串里、或 id 是拼出来的）= 规则先留着，只是本脚本看不见它。 */
const SOURCES = [...JS_FILES.map(read), ...HTML_FILES.map((f) => read(`public/${f}`))].join('\n');
const known = new Set(rows.flatMap((r) => r.el.classes).concat(rows.map((r) => r.el.id).filter(Boolean)));
const ruleClasses = new Set();
for (const m of CSS_SRC.matchAll(/\.([\w-]+)\[hidden\]/g)) ruleClasses.add(m[1]);
const orphan = [...ruleClasses].filter((c) => !known.has(c));
const gone = orphan.filter((c) => !SOURCES.includes(c));
const hiddenIn = orphan.filter((c) => SOURCES.includes(c));
if (gone.length) console.log(`\n兜底规则对应的类名在源码里已找不到（过期，建议删）：${gone.join(', ')}`);
if (hiddenIn.length) {
  console.log(`\n这 ${hiddenIn.length} 条兜底有规则、但切换点没被自动发现（元素在 SSR 模板串或动态拼接里，规则留着）：`);
  console.log(`  ${hiddenIn.join(', ')}`);
}

if (CHECK) {
  if (need.length) { console.log(`\n✗ ${need.length} 个 hidden 切换点的兜底被顶掉了`); process.exit(1); }
  console.log('\n✓ hidden 兜底齐了');
}

/* ───────────────────────── 六、写标记区 ───────────────────────── */

function writeBlock(file, entries, kind) {
  const path = join(ROOT, file);
  const src = readFileSync(path, 'utf8');
  const BEGIN = '/* @hidden-guard begin —— 由 scripts/hidden-guard.mjs 生成，手改会被下次 --fix 覆盖 */';
  const END = '/* @hidden-guard end */';
  /* 普通的一行合并写；要 !important 的单独成行（合并会让整组都带 !important）。 */
  const plain = entries.filter((e) => !e.important).map((e) => e.sel);
  const loud = entries.filter((e) => e.important).map((e) => `${e.sel} { display: none !important; }`);
  const lines = [];
  if (plain.length) lines.push(`${plain.join(',\n')} { display: none; }`);
  lines.push(...loud);
  const block = `${BEGIN}\n${lines.join('\n')}\n${END}\n`;
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  /* 整块重写而不是「有就跳过」：选择器集合会变（元素改名/新增），
     留旧块就再也改不动了。写成「先删旧块、再钉到文件末尾」——
     兜底必须比所有给它写 display 的规则靠后，否则同权重还是输。 */
  const existing = new RegExp(`${esc(BEGIN)}[\\s\\S]*?${esc(END)}\\n?\\n?`);
  const bare = src.replace(existing, '');
  const next = kind === 'html' ? bare.replace(/<\/style>/i, `${block}</style>`) : `${bare.replace(/\s*$/, '')}\n\n${block}`;
  writeFileSync(path, next);
}
