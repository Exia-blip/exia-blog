/* 卡片摘要的数据通路：列表查询只带 400 字符片段，不带整篇正文。
 *
 * 为什么值得一条断言：这条链有三个环（SQL 取片段 → shapePost 兜底 → 模板输出节点），
 * 任何一环断了，现象都是「卡片下半截空着」—— 页面照样 200、断言不红，
 * 只是首页看起来像没写完。这一轮就是三环全在、只有第一环缺列。
 */
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { report } from './pitfall-check.mjs';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const api = readFileSync(join(ROOT, 'src/api.js'), 'utf8');
const index = readFileSync(join(ROOT, 'src/index.js'), 'utf8');
const css = readFileSync(join(ROOT, 'public/style.css'), 'utf8');

/* 函数体切片：从签名切到下一个顶层 `}`。只用它做判据输入，
   不做全文 indexOf —— 注释里也会提到这些名字，全文搜等于自己毒自己。 */
function body(src, sig) {
  const at = src.indexOf(sig);
  if (at < 0) return '';
  return src.slice(at, src.indexOf('\n}', at));
}

const listPosts = body(api, 'export async function listPosts');
const shape = body(api, 'function shapePost(');

let bad = 0;
const t = (name, fn) => {
  let ok = true;
  let msg = '';
  try {
    fn();
  } catch (e) {
    ok = false;
    msg = e.message;
  }
  if (!ok) bad++;
  report('', name, ok, msg);
};

t('列表查询带 400 字符摘要片段（不是整篇正文）', () => {
  if (!/substr\(p\.content, 1, 400\) AS excerpt_src/.test(listPosts)) {
    throw new Error('listPosts 没取 excerpt_src：卡片摘要会全空');
  }
  if (!/q \? 'p\.content' : 'substr\(p\.content/.test(listPosts)) {
    throw new Error('搜索分支应整篇（searchSnippet 要按关键词截段），别两路都换成片段');
  }
  /* 全仓两处：api.js 的列表、index.js 的 pickPosts。
     api.js 里多出一处，说明有人又抄了一份取列清单 —— 两份迟早不同步。 */
  const n = (api.match(/AS excerpt_src/g) || []).length;
  if (n !== 1) throw new Error(`excerpt_src 在 api.js 出现 ${n} 次：列表查询只该有一处`);
  const picks = (index.match(/AS excerpt_src/g) || []).length;
  if (picks !== 1) throw new Error(`excerpt_src 在 index.js 出现 ${picks} 次：picks 只该有一处`);
});

t('shapePost 优先片段、回退整篇', () => {
  const line = shape.split('\n').find((l) => /excerpt:/.test(l)) || '';
  const a = line.indexOf('p.excerpt_src');
  const b = line.indexOf('p.content');
  if (a < 0) throw new Error('shapePost 没读 excerpt_src：列表页拿不到摘要');
  if (b >= 0 && b < a) throw new Error('先读 p.content 再读片段：搜索时白读整篇');
  if (!/summary/.test(line)) throw new Error('手填摘要的优先级被拿掉了');
});

t('首页卡片模板输出摘要节点', () => {
  if (!/<p class="excerpt">/.test(index)) throw new Error('postCard 没有 .excerpt 节点');
});

t('首页摘要两行占位仍由 CSS 给（缺数据时卡片不塌）', () => {
  if (!/main\.home \.post-card \.excerpt \{ min-height: calc\(2 \* 1\.68em\)/.test(css)) {
    throw new Error('homepage .excerpt 的 min-height 没了：缺摘要的卡会短两行');
  }
});

console.log(bad ? `\n✗ 卡片摘要断言 ${bad} 项失败` : '\n✓ 卡片摘要链路通过');
process.exit(bad ? 1 : 0);
