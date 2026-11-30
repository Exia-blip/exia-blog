#!/usr/bin/env node
/**
 * 「用 hidden 切换的元素，样式里必须有 [hidden]{display:none}」的断言。
 *
 *   node scripts/check-hidden.mjs
 *
 * 为什么需要单独一条：`hidden` 属性靠 UA 样式表的 `[hidden]{display:none}`（权重 0,1,0）。
 * 作者样式只要给同一个元素写了 `display`，权重相同、写在后面，UA 那条就被顶掉 ——
 * 于是「有未读才显示」变成「永远显示一个空药丸」，而**不会有任何报错**：
 * 元素还在、属性还在、JS 也照常把 hidden 设成 true，只是屏幕上没变化。
 *
 * 这不是理论风险：.chat-dot（inline-block）、.lb-nav（grid）、.mu-panel（flex）
 * 三处都是给可隐藏元素配 display 时撞出来的，其中 .lb-nav 那次已在注释里记过。
 *
 * 表是手写的：从变量名自动反推类名（el.hidden = ... 里的 el 是什么）在纯文本层面
 * 不可靠，写一个会瞎猜的解析器，比维护这二十行更贵。所以新增 hidden 切换时，
 * **顺手往 SWITCHED 里加一行** —— 漏了的话下面那条「数量下限」也不至于让它空转。
 */
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, dirname } from 'node:path';
import { report } from './pitfall-check.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => readFileSync(join(ROOT, p), 'utf8');

const CSS = read('src/style.css');
const CHAT_HTML = read('public/chat.html');
const MUSIC = read('public/music.js');

/* cls：被切换的类名；file：兜底规则该在哪份样式里；from：谁在切它（人读用） */
const SWITCHED = [
  { cls: 'lb', file: 'css', from: 'public/app.js 灯箱容器（wrap.hidden）' },
  { cls: 'lb-nav', file: 'css', from: 'public/app.js 灯箱上/下一张（prev/next.hidden）' },
  { cls: 'search-clear', file: 'css', from: 'public/app.js 搜索清空按钮' },
  { cls: 'field-error', file: 'css', from: 'public/editor.html 表单错误行' },
  { cls: 'chat-dot', file: 'css', from: 'public/chat-badge.js 未读红点（el.hidden）' },
  { cls: 'adm-hist-preview', file: 'css', from: 'src/admin-pages.js 历史版本预览（pv.hidden）' },
  { cls: 'adm-fr-edit', file: 'css', from: 'src/admin-pages.js 友链行内编辑（form.hidden）' },
  /* 真踩过：.btn 自带 display:inline-flex，friends 页的「取消」按钮
     （<button class="btn" hidden>）从加载起就一直可见，hidden 完全没生效。 */
  { cls: 'btn', file: 'css', from: 'public/friends.html 取消编辑按钮（cancelBtn.hidden）' },
  { cls: 'si-box', file: 'css', from: 'public/editor.html 系列简介块（box.hidden）' },
  { cls: 'ts-wrap', file: 'css', from: 'public/post.html Turnstile 槽（slot.hidden）' },
  { cls: 'chat-jump', file: 'chat', from: 'public/chat.js 新消息按钮（jump.hidden）' },
  { cls: 'chat-tip', file: 'chat', from: 'public/chat.js 登录提示（tip.hidden）' },
  { cls: 'mu-panel', file: 'music', from: 'public/music.js 播放面板（panel.hidden）' },
];

const SRC = { css: CSS, chat: CHAT_HTML, music: MUSIC };
const LABEL = { css: 'src/style.css', chat: 'public/chat.html', music: 'public/music.js' };

let bad = 0;
const check = (id, name, cond, detail = '') => {
  if (!report(id, name, cond, detail)) bad++;
};

/* 空集恒真守一道：表被清空/正则写坏时，「每条都通过」毫无意义 */
check('H-00', `切换点至少登记了 10 处（当前 ${SWITCHED.length}）`, SWITCHED.length >= 13, '');

for (const { cls, file, from } of SWITCHED) {
  const src = SRC[file];
  /* 允许写成 `.a[hidden], .b[hidden] { display: none }` 这类合并规则，
     所以只要求「类名 + [hidden]」出现，且该文件里存在一条 display:none 的兜底块。 */
  const has = new RegExp(`\\.${cls.replace(/[-]/g, '\\-')}\\[hidden\\]`).test(src);
  const rule = new RegExp(
    `\\.${cls.replace(/[-]/g, '\\-')}\\[hidden\\][^{]*\\{[^}]*display:\\s*none`
  ).test(src);
  check('H-01', `${cls}[hidden] 有兜底规则`, rule, rule ? '' : has ? '有选择器但没有 display:none' : `缺失（${LABEL[file]}；切它的是 ${from}）`);
}

/* 反向：写了兜底却没人切，说明表过期了（元素删了/改名了）。
   扫描面要全：切换代码散在 app.js、各页内联脚本、后台生成器里，
   只查其中一两个文件会把「其实还在用」误判成死配置。 */
const SWITCHERS = [
  ...readdirSync(join(ROOT, 'public'))
    .filter((f) => /\.(?:js|html)$/.test(f))
    .map((f) => read(`public/${f}`)),
  read('src/admin-pages.js'),
  read('src/index.js'),
].join('\n');
const dead = SWITCHED.filter(({ cls }) => !SWITCHERS.includes(cls));
check('H-02', '兜底对应的类名在切换方源码里还找得到', dead.length === 0, dead.map((d) => d.cls).join(', '));

if (bad) {
  console.log(`\n✗ ${bad} 项失败`);
  process.exit(1);
}
console.log('\n✓ 隐藏兜底齐了');
