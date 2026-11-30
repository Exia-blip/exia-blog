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

/* sel：该有的那条兜底规则（选择器片段，允许合并写 .a[hidden], .b[hidden]）；
   file：它该住在哪份样式里；from：谁在切它（人读用）。
   注意有两处切的是**没有类名**的元素（#ava-img 用 .ava-drop 后代收口），
   所以这张表的键是选择器片段，不是类名。 */
const SWITCHED = [
  { sel: '.lb[hidden]', file: 'css', from: 'public/app.js 灯箱容器（wrap.hidden）' },
  { sel: '.lb-nav[hidden]', file: 'css', from: 'public/app.js 灯箱上/下一张（prev/next.hidden）' },
  { sel: '.search-clear[hidden]', file: 'css', from: 'public/index.html 搜索清空按钮（qClear.hidden）' },
  { sel: '.field-error[hidden]', file: 'css', from: 'public/editor.html 表单报错槽（slot.hidden）' },
  { sel: '.chat-dot[hidden]', file: 'css', from: 'public/chat-badge.js 未读红点（el.hidden）' },
  { sel: '.adm-hist-preview[hidden]', file: 'css', from: 'src/admin-pages.js 历史版本预览（pv.hidden）' },
  { sel: '.adm-fr-edit[hidden]', file: 'css', from: 'src/admin-pages.js 友链行内编辑（form.hidden）' },
  /* 真踩过：.btn 自带 display:inline-flex，friends 页的「取消」按钮
     （<button class="btn" hidden>）从加载起就一直可见，hidden 完全没生效。 */
  { sel: '.btn[hidden]', file: 'css', from: 'public/friends.html 取消编辑按钮（cancelBtn.hidden）' },
  { sel: '.si-box[hidden]', file: 'css', from: 'public/editor.html 系列简介块（box.hidden）' },
  { sel: '.ts-wrap[hidden]', file: 'css', from: 'public/post.html Turnstile 槽（slot.hidden）' },
  /* 真踩过 #2：.ava-drop img 是 display:block，编辑器里那张空头像 img 的
     hidden 一直被顶掉 —— 没设头像时「＋」被挤到旁边而不是取而代之。
     切的是无类名的 #ava-img / #ava-ph，所以用后代选择器收口。 */
  { sel: '.ava-drop [hidden]', file: 'css', from: 'public/editor.html 站点头像预览（img.hidden / ph.hidden）' },
  { sel: '.chat-jump[hidden]', file: 'chat', from: 'public/chat.js 新消息按钮（jump.hidden）' },
  { sel: '.chat-tip[hidden]', file: 'chat', from: 'public/chat.js 登录提示（tip.hidden）' },
  { sel: '.mu-panel[hidden]', file: 'music', from: 'public/music.js 播放面板（panel.hidden）' },
];

const SRC = { css: CSS, chat: CHAT_HTML, music: MUSIC };
const LABEL = { css: 'src/style.css', chat: 'public/chat.html', music: 'public/music.js' };

let bad = 0;
const check = (id, name, cond, detail = '') => {
  if (!report(id, name, cond, detail)) bad++;
};

/* 空集恒真守一道：表被清空/正则写坏时，「每条都通过」毫无意义 */
check('H-00', `切换点至少登记了 13 处（当前 ${SWITCHED.length}）`, SWITCHED.length >= 13, '');

const escRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

for (const { sel, file, from } of SWITCHED) {
  const src = SRC[file];
  /* 允许合并写 `.a[hidden], .b[hidden] { display: none }`：
     所以不要求选择器紧贴花括号，中间可以还并着别的选择器。 */
  const rule = new RegExp(`${escRe(sel)}[^{]*\\{[^}]*display:\\s*none`).test(src);
  const listed = src.includes(sel);
  check(
    'H-01',
    `${sel} 有兜底规则`,
    rule,
    rule ? '' : listed ? '有选择器但没有 display:none' : `缺失（应在 ${LABEL[file]}；切它的是 ${from}）`
  );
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
/* 从选择器片段里抽第一个类名核对（`.ava-drop [hidden]` 抽 ava-drop）。 */
const dead = SWITCHED.map((x) => ({ ...x, name: (x.sel.match(/\.([a-z0-9-]+)/i) || [])[1] })).filter(
  (x) => x.name && !SWITCHERS.includes(x.name)
);
check('H-02', '兜底对应的类名在切换方源码里还找得到', dead.length === 0, dead.map((d) => d.sel).join(', '));

if (bad) {
  console.log(`\n✗ ${bad} 项失败`);
  process.exit(1);
}
console.log('\n✓ 隐藏兜底齐了');
