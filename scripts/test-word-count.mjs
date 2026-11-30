// 文章页字数与阅读时长的离线断言。
// 数据源必须是**已经渲染好的正文 HTML**，不是再解析一遍 Markdown：
// 发布时 html_content 已经渲染 + 消毒落库，SSR 重解析既多花一次 CPU，
// 又会让「页面上的字数」和「浏览器预览渲染出的正文」两套口径慢慢漂移。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderBody, wordStatsFromHtml } from '../public/md.js';
import { report } from './pitfall-check.mjs';

const ROOT = new URL('..', import.meta.url);
const read = (p) => readFileSync(new URL(p, ROOT), 'utf8');

let bad = 0;
const t = (name, fn) => {
  let ok = true;
  let msg = '';
  try {
    fn();
  } catch (e) {
    ok = false;
    msg = e.message.split('\n')[0];
  }
  if (!ok) bad++;
  report('', name, ok, msg);
};

/* 真实 markdown fixture：仓库里的一篇文章，不是为测试现拼的字符串。
   先走一遍真渲染器，再把产物交给统计函数 —— 和文章页拿 bodyHtml 的路径相同。 */
const fixture = read('content/01-oauth-auth-code.md');
const html = renderBody(fixture);
const stats = wordStatsFromHtml(html);

t('真实 markdown 渲染后，字数/时长从正文 HTML 算出', () => {
  assert.ok(stats.words > 0, '真实文章统计出 0 字，统计函数没在数正文');
  assert.equal(stats.minutes, Math.max(1, Math.ceil(stats.words / 300)), '不是 300 字/分钟向上取整');
  /* 代码块不计入：把围栏代码整段删掉再渲染，字数应和原文一致。
     技术文章里代码动辄上千字，算进去阅读时长会翻倍。 */
  const noCode = fixture.replace(/```[\s\S]*?```/g, '');
  assert.equal(wordStatsFromHtml(renderBody(noCode)).words, stats.words, '代码块被计入了字数');
});

t('HTML 转义安全：渲染产物无注入，统计结果只有数字', () => {
  const evil = renderBody(
    '# 安全\n\n<script>alert(1)</script>\n\n<a href="javascript:alert(1)">点我</a>\n\n正常中文'
  );
  assert.ok(!/<script\b/i.test(evil), '正文里的 <script> 没被转义');
  assert.ok(!/href="javascript:/i.test(evil), 'javascript: 链接没被拦');
  const s = wordStatsFromHtml(evil);
  for (const k of ['words', 'minutes']) {
    assert.ok(Number.isInteger(s[k]), `${k} 不是整数：${s[k]}`);
    assert.ok(!/[<>&]/.test(String(s[k])), `${k} 里混进了 HTML：${s[k]}`);
  }
  /* 实体只解一层：&amp; 不能被数成一个英文词 amp。 */
  assert.equal(wordStatsFromHtml('<p>甲 &amp; 乙</p>').words, 2);
});

t('无正文时字数与时长都是 0', () => {
  for (const v of ['', null, undefined, '   ']) {
    assert.deepEqual(wordStatsFromHtml(v), { words: 0, minutes: 0 });
  }
  /* 只有代码块的正文同样算空 —— 不能凭代码块凑出「1 分钟」。 */
  assert.deepEqual(wordStatsFromHtml('<pre><code>const a = 1;</code></pre>'), { words: 0, minutes: 0 });
});

t('SSR 与样式接线：单条 span，取自 bodyHtml，安知鱼块给样式', () => {
  const idx = read('src/index.js');
  assert.match(idx, /wordStatsFromHtml\(bodyHtml\)/, '没用已渲染的 bodyHtml');
  assert.match(idx, /字数 \$\{wordTotal\} · 约 \$\{reading\} 分钟/, 'meta 行文案不是约定的单条 span');
  assert.doesNotMatch(idx, /\$\{wordTotal\} 字/, '旧的「N 字」单独一段还在');
  const css = read('src/style.css');
  assert.match(
    css,
    /:root\[data-theme="anzhiyu"\] \.post-head \.meta \.read-meta \{/,
    '安知鱼块里没有这个 span 的样式'
  );
});

console.log(bad ? `\n✗ 字数统计断言 ${bad} 项失败` : '\n✓ 字数统计断言全部通过');
process.exit(bad ? 1 : 0);
