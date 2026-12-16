/* String.replace 的 $ 展开陷阱守卫。
   事故：文章 rss-enclosure-cover 正文里有正则字面量 `^image/(...)$`，渲染后是 `...$` 紧跟
   反引号。servePostPage 用 .replace(占位, `<main>${article}</main>`) 注入正文时，字符串形式的
   replacement 里的 $` 被 JS 展开成「匹配位置之前的全部内容」——整份 <head> 连同
   rel=alternate 被重新插进正文，线上体检从 146/0 掉到 145/1。

   根因不是某篇文章的内容，是注入方式：任何字符串形式的 replacement 只要含 ${用户内容}，
   内容里的 $& / $` / $' / $$ 都会被当成替换模式展开。正解是函数形式 () => `...`，
   函数返回值不做模式展开。

   判据：src/index.js 里凡是 .replace(搜索值, `模板${插值}`) 且 replacement 不是箭头函数的，
   一律判红。纯字面量（无 ${}）不碰——没有用户内容就展开不了。
   注入验证：把任一处函数形式改回字符串形式，本脚本必须红（已验）。 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const src = readFileSync(new URL('../src/index.js', import.meta.url), 'utf8');

/* 括号配平切出每个 .replace(...) 的完整实参串。不能用正则——模板里的 ${fn(...)} 含 ) ，
   非贪婪匹配会在内层 ) 提前收口（第一次写这守卫就踩了，改坏态居然还是绿的）。 */
function callArgs(text, from) {
  const open = text.indexOf('(', from);
  if (open < 0) return null;
  let depth = 0;
  let quote = null;
  let esc = false;
  for (let i = open; i < text.length; i++) {
    const c = text[i];
    if (quote) {
      if (esc) { esc = false; continue; }
      if (c === '\\') { esc = true; continue; }
      if (c === quote) quote = null;
      continue;
    }
    if (c === "'" || c === '"' || c === '`') { quote = c; continue; }
    if (c === '(') depth++;
    else if (c === ')') {
      depth--;
      if (depth === 0) return text.slice(open + 1, i);
    }
  }
  return null;
}

/* 找最后一个顶层逗号，把 replacement 单独切出来。同样按括号/引号配平，别被 ${} 里的逗号骗。 */
function replacementOf(args) {
  let depth = 0;
  let quote = null;
  let esc = false;
  let lastComma = -1;
  for (let i = 0; i < args.length; i++) {
    const c = args[i];
    if (quote) {
      if (esc) { esc = false; continue; }
      if (c === '\\') { esc = true; continue; }
      if (c === quote) quote = null;
      continue;
    }
    if (c === "'" || c === '"' || c === '`') { quote = c; continue; }
    if (c === '(' || c === '[' || c === '{') depth++;
    else if (c === ')' || c === ']' || c === '}') depth--;
    else if (c === ',' && depth === 0) lastComma = i;
  }
  return lastComma < 0 ? '' : args.slice(lastComma + 1).trim();
}

const risks = [];
let pos = 0;
while ((pos = src.indexOf('.replace', pos)) >= 0) {
  const args = callArgs(src, pos);
  pos += 8;
  if (args === null) continue;
  /* 跳过注释里的 .replace 举例 */
  const lineStart = src.lastIndexOf('\n', pos - 8) + 1;
  if (/^\s*(\/\/|\*|\/\*)/.test(src.slice(lineStart, pos))) continue;
  const rep = replacementOf(args);
  /* 风险 = 字符串字面量模板 + 含插值 + 不是箭头函数 */
  if (rep.startsWith('`') && rep.includes('${') && !/^\(?[\w, ]*\)?\s*=>/.test(rep)) {
    risks.push(rep.replace(/\s+/g, ' ').slice(0, 120));
  }
}

/* 行为语义自检：同一段含 $` 的正文，字符串形式会复制 head、函数形式不会。
   这条挡的是「守卫本身写错、实际展开行为变了」——比纯源码扫描多一层证据。 */
const tpl = '<html><head><link rel="alternate"></head><body><main>旧</main></body></html>';
const body = '<div class="md">正则 `^image/(png|gif)$` 收尾</div>';
const pattern = /<main>[\s\S]*?<\/main>/;
const bad = tpl.replace(pattern, `<main>${body}</main>`);
const good = tpl.replace(pattern, () => `<main>${body}</main>`);
const badDup = (bad.match(/<head>/g) || []).length > 1;
const goodClean = (good.match(/<head>/g) || []).length === 1 && good.includes('$`');
if (!badDup || !goodClean) {
  console.error('✗ 替换语义自检失败：字符串形式应复制 head、函数形式应保留原文 $`');
  process.exit(1);
}
console.log('  ok   $` 展开行为自检：字符串形式复制 head，函数形式原样保留');

let fail = 0;
if (risks.length) {
  console.error(`✗ ${risks.length} 处 .replace 用字符串字面量注入用户内容（$ 会被展开）：`);
  for (const r of risks) console.error(`    ${r}`);
  fail = risks.length;
} else {
  console.log('  ok   SSR 注入全部用函数形式 replacement，$ 不再被当成替换模式展开');
}
process.exit(fail ? 1 : 0);
