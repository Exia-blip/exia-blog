#!/usr/bin/env node
/**
 * 沉浸式状态栏的静态守卫 + 真跑判定。
 *
 * 静态部分守「规则没被撤掉」：CSS 的收起态 / reduced-motion 分支、
 * app.js 的 passive + rAF + .post-body 门控、post.html 的接线。
 * 动态部分把生产源码里的 shouldHideImmersiveHeader / bindImmersiveHeader
 * 原样抽出来喂假 DOM：纯判定真跑一次，滚动节流与 class 写入次数也真跑一次。
 * 只在本仓库文件上跑，不依赖浏览器、不依赖网络。
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const app = readFileSync(join(ROOT, 'public/app.js'), 'utf8');
const post = readFileSync(join(ROOT, 'public/post.html'), 'utf8');
const css = readFileSync(join(ROOT, 'public/style.css'), 'utf8');
const cssSrc = readFileSync(join(ROOT, 'src/style.css'), 'utf8');

let pass = 0;
const fails = [];
const t = (name, fn) => {
  try {
    fn();
    pass++;
    console.log(`  ok   ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name} — ${e.message.split('\n')[0]}`);
  }
};

/** 抽一个函数声明的源码（大括号配平），保留生产实现，不在测试里重写一遍 */
function extractFn(src, name) {
  const start = src.indexOf(`export function ${name}(`);
  assert.ok(start >= 0, `app.js 里找不到 export function ${name}`);
  const brace = src.indexOf('{', start);
  let depth = 0;
  for (let i = brace; i < src.length; i++) {
    if (src[i] === '{') depth++;
    else if (src[i] === '}' && --depth === 0) return src.slice(start, i + 1);
  }
  throw new Error(`${name} 的大括号没配平`);
}

const pureSrc = extractFn(app, 'shouldHideImmersiveHeader').replace(/^export /, '');
const bindSrc = extractFn(app, 'bindImmersiveHeader').replace(/^export /, '');
const constMatch = app.match(
  /const IMM_TOP = (\d+);\s*\/\/[\s\S]*?const IMM_START = (\d+);\s*\/\/[\s\S]*?const IMM_DELTA = (\d+);/
);
assert.ok(constMatch, 'app.js 里的沉浸式阈值（IMM_TOP / IMM_START / IMM_DELTA）不见了');
const constSrc = `const IMM_TOP=${constMatch[1]}; const IMM_START=${constMatch[2]}; const IMM_DELTA=${constMatch[3]};`;
const TOP = +constMatch[1];

/* ---------- 1. CSS：收起态、reduced-motion 分支 ---------- */
const hiddenRuleOf = (text) => {
  const m = text.match(/header\.site\.immersive\.immersive-hidden\s*\{([^}]*)\}/);
  assert.ok(m, '缺 header.site.immersive.immersive-hidden 规则');
  return m[1];
};
const baseRuleOf = (text) => {
  const m = text.match(/header\.site\.immersive\s*\{([^}]*)\}/);
  assert.ok(m, '缺 header.site.immersive 基础规则');
  return m[1];
};

t('CSS 收起态：translateY(-100%) + opacity + will-change', () => {
  for (const [label, text] of [['源', cssSrc], ['产物', css]]) {
    const r = hiddenRuleOf(text);
    assert.match(r, /transform:\s*translateY\(-100%\)/, `${label}里没有 translateY(-100%)`);
    assert.match(r, /opacity:\s*0/, `${label}里没有 opacity:0`);
    assert.match(r, /will-change:\s*transform,\s*opacity/, `${label}里没有 will-change`);
  }
});

t('CSS 过渡 ≤200ms（不拖泥带水）', () => {
  const decl = baseRuleOf(css) + hiddenRuleOf(css);
  assert.match(decl, /transition:\s*transform[^;]*opacity/, '过渡没有同时覆盖 transform 与 opacity');
  const ms = [...decl.matchAll(/([\d.]+)\s*(ms|s)\b/g)].map((m) =>
    m[2] === 's' ? +m[1] * 1000 : +m[1]
  );
  assert.ok(ms.length, 'transition 里没解析出时长');
  assert.ok(ms.every((v) => v <= 200), `过渡时长 ${ms.join('/')}ms 超过 200ms`);
});

t('CSS 关掉文章页滚动锚定（防 sticky 位移把 scrollY 推一个头栏高度）', () => {
  for (const [label, text] of [['源', cssSrc], ['产物', css]]) {
    assert.match(
      text,
      /html:has\(\.post-body\)\s*\{\s*overflow-anchor:\s*none/,
      `${label}里没有把文章页的滚动锚定关掉`
    );
  }
});

t('CSS reduced-motion：直接 display 切换，不做 transform 过渡', () => {
  const at = css.lastIndexOf('@media (prefers-reduced-motion: reduce)');
  assert.ok(at >= 0, '没有 prefers-reduced-motion 分支');
  const block = css.slice(at);
  assert.match(block, /header\.site\.immersive\.immersive-hidden/, 'reduced-motion 没有覆盖收起态');
  assert.match(block, /display:\s*none/, 'reduced-motion 没有 display 切换');
  assert.match(block, /transition:\s*none/, 'reduced-motion 没有关掉过渡');
  assert.doesNotMatch(block, /transform:\s*translateY\(-100%\)/, 'reduced-motion 仍在用位移动画');
  assert.match(block, /will-change:\s*auto/, 'reduced-motion 没有撤掉提层');
});

/* ---------- 2. JS：passive / rAF / 文章页门控 ---------- */
t('JS：.post-body 门控 + passive scroll + rAF 节流 + 只在状态变化时写 class', () => {
  assert.match(bindSrc, /querySelector\('\.post-body'\)/, '没有文章页门控');
  assert.match(bindSrc, /if \(!root\.querySelector\('\.post-body'\)\) return null/, '非文章页没有直接退出');
  assert.match(bindSrc, /requestAnimationFrame\(sync\)/, 'scroll 里没有排 rAF');
  assert.match(
    bindSrc,
    /* 后面允许再带 signal：Pjax 换页要一次性摘掉这一代挂的 scroll 监听。 */
    /addEventListener\('scroll',\s*onScroll,\s*\{\s*passive:\s*true\s*(?:,\s*signal:\s*\w+\s*)?\}\)/,
    'scroll 监听不是 passive'
  );
  assert.match(bindSrc, /if \(raf\) return/, '没有每帧最多一次的节流');
  assert.match(bindSrc, /if \(next !== hidden\)/, '没有在状态变化时才写 DOM');
  assert.ok(/bindImmersiveHeader\(document(?:,\s*\w+)?\)/.test(post), 'post.html 没有调用 bindImmersiveHeader');
});

/* ---------- 3. 真跑：生产源码里的纯判定 ---------- */
/* 生产函数引用 window / requestAnimationFrame，这里用假对象注入，不在测试里重写逻辑 */
const makeImpl = (win, raf) =>
  new Function(
    'window', 'document', 'requestAnimationFrame',
    `${constSrc}\n${pureSrc}\n${bindSrc}\nreturn { shouldHideImmersiveHeader, bindImmersiveHeader };`
  )(win, undefined, raf);

const { shouldHideImmersiveHeader } = makeImpl({ scrollY: 0, addEventListener() {} }, () => 0);

t('纯判定：顶部全显 / 下滚收起 / 上滚恢复 / 微动保持', () => {
  const decide = (y, lastY, hidden) => shouldHideImmersiveHeader(y, lastY, hidden);
  assert.equal(decide(0, 0, true), false, '顶部必须全显');
  assert.equal(decide(TOP, TOP + 50, true), false, '顶部容差内必须全显');
  assert.equal(decide(200, 100, false), true, '下滚应隐藏');
  assert.equal(decide(120, 200, true), false, '上滚应恢复（即使还没到顶部）');
  assert.equal(decide(203, 200, false), false, '死区内的微动不该触发隐藏');
  assert.equal(decide(60, 100, false), false, '页首附近不该主动收起（上滚仍显示）');
  assert.equal(decide(60, 60, true), true, '页首附近的微动应保持原状');
  assert.equal(decide(500, 499, true), true, '极慢下滚不应因为单帧不足死区而反复切换');
});

/* ---------- 4. 真跑：假 DOM 上的绑定器（节流 / passive / class 次数） ---------- */
t('绑定器：非文章页不挂监听；文章页 passive + rAF 节流、状态不变不写 DOM', () => {
  const makeDoc = (withPost) => {
    const classes = new Set();
    const writes = [];
    const header = {
      classList: {
        add: (c) => classes.add(c),
        toggle: (c, on) => { writes.push([c, on]); on ? classes.add(c) : classes.delete(c); },
        contains: (c) => classes.has(c),
      },
    };
    return {
      classes,
      writes,
      doc: {
        querySelector: (sel) =>
          sel === '.post-body' ? (withPost ? {} : null) : sel === 'header.site' ? header : null,
      },
    };
  };

  // 非文章页：一行 DOM 都不碰
  const noPost = makeDoc(false);
  const listeners0 = [];
  const win0 = { scrollY: 0, addEventListener: (type, fn, opts) => listeners0.push({ type, fn, opts }) };
  const impl0 = makeImpl(win0, () => 1);
  assert.equal(impl0.bindImmersiveHeader(noPost.doc), null, '非文章页应返回 null');
  assert.equal(listeners0.length, 0, '非文章页不该挂滚动监听');
  assert.equal(noPost.classes.size, 0, '非文章页不该改 header class');

  // 文章页
  const ctx = makeDoc(true);
  const listeners = [];
  const frames = [];
  const win = { scrollY: 0, addEventListener: (type, fn, opts) => listeners.push({ type, fn, opts }) };
  const raf = (fn) => { frames.push(fn); return frames.length; };
  const { bindImmersiveHeader } = makeImpl(win, raf);
  const cleanup = bindImmersiveHeader(ctx.doc);
  assert.equal(typeof cleanup, 'function', '应返回解绑函数');
  assert.equal(ctx.classes.has('immersive'), true, '文章页应给 header 挂上 immersive');
  assert.equal(listeners.length, 1, '只挂一个滚动监听');
  assert.equal(listeners[0].type, 'scroll');
  assert.equal(listeners[0].opts.passive, true, 'scroll 监听必须是 passive');
  assert.equal(frames.length, 0, '初始化不该排多余帧');

  const scrollTo = (y) => { win.scrollY = y; listeners[0].fn(); };
  const flush = () => { const f = frames.shift(); assert.ok(f, '没有待执行的 rAF'); f(); };

  // 同一帧里来 5 次 scroll，只排一次 rAF（节流）
  for (let i = 0; i < 5; i++) scrollTo(300);
  assert.equal(frames.length, 1, '同一帧的多次 scroll 只应排一次 rAF');
  flush();
  assert.equal(ctx.classes.has('immersive-hidden'), true, '下滚后应隐藏');
  assert.equal(ctx.writes.length, 1, '首次隐藏只写一次 class');

  // 继续下滚多帧：已经隐藏，不再写 class
  scrollTo(400); flush();
  scrollTo(500); flush();
  assert.equal(ctx.writes.length, 1, '状态未变时不该重复写 DOM');
  assert.equal(ctx.classes.has('immersive-hidden'), true);

  // 上滚恢复，再回到顶部（顶部一律全显）
  scrollTo(200); flush();
  assert.equal(ctx.classes.has('immersive-hidden'), false, '上滚应恢复');
  scrollTo(600); flush();
  scrollTo(0); flush();
  assert.equal(ctx.classes.has('immersive-hidden'), false, '顶部必须全显');
  assert.ok(ctx.writes.length >= 3, '隐藏/恢复应各写一次 class');
});

console.log(`\n${pass} 项通过${fails.length ? `，${fails.length} 项不符` : ''}`);
process.exit(fails.length ? 1 : 0);
