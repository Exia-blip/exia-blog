// Pjax 的离线断言。
//
// 这里只测「该不该接管」这一个纯函数，以及「换 head 时要找的那几个选择器
// 服务端真的会吐」。原因：Pjax 出错的形态几乎都是「接管了不该接管的地址」——
// 抢走 /admin 会白屏、抢走 ?page=2 会把分页变成同一页、抢走 /archive/<年>
// 会和归档页自己的 popstate 打成两套历史。这些都能在 Node 里判定，
// 不需要开浏览器；真浏览器的部分在 scripts/check-pjax.mjs。
//
// 第二条断言（选择器对得上）是防「静默失效」：本文件里的 HEAD_SEL 一旦和
// src/index.js 实际吐出的标签对不上，同步就什么也不做，页面照样能打开，
// 只是分享卡片停在上一页的标题上 —— 这种坏法没人会在本地发现。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { canPjax, ALLOW } from '../public/pjax.js';
import { report } from './pitfall-check.mjs';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const ORIGIN = 'https://exia.de5.net';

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
  report('P-141', name, ok, msg);
};

const at = (p) => ORIGIN + p;
const from = (cur) => (href) => canPjax(at(href), at(cur));

t('白名单内：首页 / 文章 / 标签 / 栏目 / 归档首页 / 栏目总览 / 友链 都接管', () => {
  const f = from('/');
  for (const p of ['/p/hello', '/tag/cloudflare', '/cat/tech', '/archive', '/categories', '/friends']) {
    assert.equal(f(p), true, `${p} 应该接管`);
  }
});

t('文章页之间互相跳也接管（Pjax 的主用例）', () => {
  assert.equal(from('/p/a')('/p/b'), true);
});

t('带 query 的一律不接管（?page= / ?q= 由服务端出页面）', () => {
  const f = from('/');
  assert.equal(f('/?page=2'), false, '分页被接管了：会把第二页的内容塞在第一页的历史条目上');
  assert.equal(f('/?q=abc'), false, '搜索结果被接管了');
  assert.equal(f('/tag/cloudflare?page=3'), false);
});

t('带 hash 的不接管（连请求都不该发）', () => {
  assert.equal(from('/')('/p/hello#section-2'), false);
});

t('跨域不接管', () => {
  assert.equal(canPjax('https://example.com/p/hello', at('/')), false);
});

t('后台 / 编辑器 / 登录 / 退出 / 接口不接管', () => {
  const f = from('/');
  for (const p of ['/admin', '/admin/stats', '/editor', '/login', '/auth/logout', '/api/posts']) {
    assert.equal(f(p), false, `${p} 不该被接管`);
  }
});

t('归档年份不接管（归档页自己 pushState + popstate，抢过来就是两套历史）', () => {
  const f = from('/archive');
  assert.equal(f('/archive/2024'), false);
  assert.equal(f('/archive/2024'), false);
});

t('当前页自身不接管（点了也不该重放脚本、重置滚动）', () => {
  assert.equal(from('/p/hello')('/p/hello'), false);
  assert.equal(from('/')('/'), false);
});

t('白名单外的新路由默认不接管（坏也坏成一次整页跳转，不是白屏）', () => {
  const f = from('/');
  for (const p of ['/about', '/series', '/series/one', '/stats', '/404-not-here']) {
    assert.equal(f(p), false, `${p} 不在白名单里，不该被接管`);
  }
});

t('相对地址按当前页解析后再判定', () => {
  // /p/a 里的 href="b" 解析成 /p/b
  assert.equal(canPjax('b', at('/p/a')), true);
  // 解析不出来的一律不接管
  assert.equal(canPjax('', at('/p/a')), false);
});

t('换 head 的选择器服务端真的会吐（对不上就是静默失效）', () => {
  const src = readFileSync(join(ROOT, 'src/index.js'), 'utf8');
  const pjax = readFileSync(join(ROOT, 'public/pjax.js'), 'utf8');
  const sels = [...pjax.matchAll(/'(meta\[[^\]]+\]|link\[[^\]]+\])'/g)].map((m) => m[1]);
  assert.ok(sels.length >= 5, `只找到 ${sels.length} 个选择器，正则或写法变了`);
  for (const s of sels) {
    /* 方括号里那一段本身就是「属性名="值"」的原文，直接拿去搜，别重组 ——
       重组等于用自己的一套引号规则去猜服务端的写法。 */
    const needle = s.slice(s.indexOf('[') + 1, s.indexOf(']'));
    assert.ok(
      src.includes(needle),
      `src/index.js 里找不到 ${needle} —— head 同步会静默跳过这一项`
    );
  }
});

t('白名单本身只收不含参数的路径形态（防止有人往里加 .* 一把梭）', () => {
  for (const re of ALLOW) {
    assert.ok(!/\?|\*/.test(re.source), `白名单里有通配或 query：${re}`);
  }
});

console.log(bad ? `\n✗ ${bad} 项 Pjax 断言失败` : '');
process.exit(bad ? 1 : 0);
