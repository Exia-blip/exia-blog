// 2026-11-29 全站体检后的三处小修，各自守一个「看着没问题、量起来不对」的口子。
// 三条断言都不依赖 dev server，直接读源码/模板。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (rel) => readFileSync(new URL(`../${rel}`, import.meta.url), 'utf8');
const login = read('public/login.html');
const src = read('src/index.js');
const css = read('src/style.css');

const cases = [];
const t = (name, fn) => cases.push([name, fn]);

/* 登录页的 title 一直停在「登录」，全站其余页面是「X · 站名」。
   原因是它没有 <!--SEO--> 占位，fillSeo() 第一句就 return 了。
   注意不能顺手删掉原 <title>：fillSeo 正是从它取 label 拼后缀。 */
t('登录页有 SEO 占位，标题才会补上「· 站名」', async () => {
  assert.ok(login.includes('<!--SEO-->'), '没有占位，fillSeo 不会跑');
  assert.match(login, /<title>\s*登录\s*<\/title>/, '原 <title> 是 label 来源，不能删');
  assert.ok(login.indexOf('<!--SEO-->') < login.indexOf('<body'), '占位必须在 head 里');
});

/* WCAG 2.2 AA 的 2.5.8 要求指针目标 ≥24×24。复制按钮原来 padding 3px 9px、
   没有 min-height，实测 35×18；它和 27×27 的阅读进度开关并排，矮一截。 */
t('复制按钮高度 ≥24px，且与阅读进度开关等高', async () => {
  const at = css.indexOf('.copy-link {');
  assert.ok(at > 0, '找不到 .copy-link 规则');
  const block = css.slice(at, css.indexOf('}', at));
  const mh = block.match(/min-height:\s*(\d+)px/);
  assert.ok(mh, '.copy-link 没有 min-height：padding 撑出来的高度会随字号漂');

  const rAt = css.indexOf('.readbar-toggle {');
  const rBlock = css.slice(rAt, css.indexOf('}', rAt));
  const rh = rBlock.match(/\bheight:\s*(\d+)px/);
  assert.ok(rh, '找不到 .readbar-toggle 的 height');

  const height = Number(mh[1]);
  assert.equal(height, Number(rh[1]), `两者不等高：复制 ${height}px / 开关 ${rh[1]}px`);
  assert.ok(height >= 24, `目标高度 ${height}px < WCAG 2.2 AA 的 24px`);
});

/* 文章页 meta 行那张头像 CSS 只显示 20px。原来请求 48（上游给 96×96 PNG），
   实测 14.2KB —— 占整页声明字节的 70%，就为了一个 20px 的圆。
   2 倍屏要 40px，32（上游 64）已经够；再往上加纯属浪费。 */
t('文章页头像按 2 倍屏取图，不请求用不上的尺寸', async () => {
  const m = src.match(/class="avatar-xs" src="\$\{esc\(avatarSrc\(post\.avatar,\s*(\d+)\)\)\}"/);
  assert.ok(m, '找不到文章页 meta 头像的 src 模板');
  const size = Number(m[1]);
  assert.ok(size * 2 >= 40, `2 倍图只有 ${size * 2}px，20px 显示会糊`);
  assert.ok(size <= 40, `请求 ${size}px（2 倍图 ${size * 2}px）超出 20px 显示所需`);
});

let pass = 0;
for (const [name, fn] of cases) {
  await fn();
  pass++;
  console.log(`  ok  ${name}`);
}
console.log(`\npage polish: ${pass} passed`);
