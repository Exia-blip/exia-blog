// 无 JS 降级：搜索走真表单、评论走真链接。两条都是「去掉脚本还能用」的判据，
// 所以断言只认 HTML 里的结构，不认脚本跑起来之后的样子。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderComments, applyList } from '../src/index.js';

const read = (rel) => readFileSync(new URL(`../${rel}`, import.meta.url), 'utf8');
const idx = read('public/index.html');
const src = read('src/index.js');
const post = read('public/post.html');

let pass = 0;
const t = (name, fn) => {
  fn();
  pass++;
  console.log(`  ok  ${name}`);
};

const rows = (n) =>
  Array.from({ length: n }, (_, i) => ({
    id: 100 + i,
    parent_id: null,
    name: `v${i}`,
    email: 'x@example.com',
    website: '',
    content: `第 ${i} 条`,
    is_admin: 0,
    created_at: `2026-11-20 0${i % 10}:00:00`,
  }));

/* ---------- 搜索 ---------- */
/* 输入框原来是个裸 div + input，回车没有任何默认行为：脚本被拦时读者
   在框里敲完字，唯一的结果是光标闪了两下。现在它必须是真 form。 */
t('首页搜索是 GET 表单，指向 /', () => {
  const m = idx.match(/<form class="search"[^>]*>/);
  assert.ok(m, '找不到 form.search，回车没有默认行为');
  assert.match(m[0], /action="\/"/);
  assert.match(m[0], /method="get"/i);
});

t('搜索输入框带 name="q"，提交后才能拼出 ?q=', () => {
  /* 不能用 /<input[^>]*>/ 取这一段：value="<!--QVAL-->" 里的 > 会提前闭合标签，
     截出来的是半截 input，name 与 value 都在那一刀之后。 */
  const at = idx.indexOf('<input id="q"');
  assert.ok(at > 0, '找不到搜索输入框');
  /* 按固定窗口截，不按 '>' 切：value="<!--QVAL-->" 里那个 > 会让切片停在引号之前。 */
  const tag = idx.slice(at, at + 220);
  assert.match(tag, /\bname="q"/, 'input 没有 name，表单提交不会带参数');
  assert.match(tag, /value="<!--QVAL-->"/, '没有预填占位，服务端不知道要回填搜索词');
});

t('放大镜是提交按钮，不只是装饰', () => {
  const m = idx.match(/<button[^>]*class="search-go"[^>]*>/);
  assert.ok(m, '找不到 .search-go');
  assert.match(m[0], /type="submit"/, '点放大镜不会提交');
  assert.match(m[0], /aria-label="搜索"/, '图标按钮没有可读名');
});

/* 有脚本时不能让它整页跳走：那会把已经渲好的列表和滚动位置一起丢掉。 */
t('提交事件被拦下，改走接口', () => {
  assert.match(idx, /addEventListener\('submit'/, '没有 submit 监听');
  const at = idx.indexOf("addEventListener('submit'");
  const block = idx.slice(at, at + 400);
  assert.match(block, /preventDefault\(\)/, '没有 preventDefault，回车会整页刷新');
  assert.match(block, /applyQuery\(\)/, '拦截后没有走原来的查询函数');
});

/* SSR 搜索结果：以前 listParams 见到 q 直接 return null，整页只剩骨架屏。 */
t('listParams 不再把搜索页踢给客户端', () => {
  const at = src.indexOf('function listParams');
  assert.ok(at > 0);
  const body = src.slice(at, src.indexOf('\nfunction ', at + 10));
  assert.ok(!/if \(url\.searchParams\.get\('q'\)\) return null/.test(body), '搜索页仍然没有 SSR');
  assert.match(body, /const q = \(url\.searchParams\.get\('q'\)/, '没有解析 q');
  assert.match(body, /q, page, base/, 'q 没进返回值');
});

t('搜索结果走 listPosts 的同一条查询，且不放精选', () => {
  assert.match(src, /listPosts\(env\.DB, \{[^}]*q: p\.q/, '列表查询没带 q');
  assert.match(src, /p\.base === '\/' && p\.page === 1 && !p\.q/, '搜索页仍然插了「精选」');
});

t('搜索分页链接带住搜索词', () => {
  const at = src.indexOf('function pagerHtml');
  const body = src.slice(at, src.indexOf('\n}', at));
  assert.match(body, /\$\{base\}\?\$\{extra\}page=\$\{p\}/, 'href 没拼 extra，翻页会丢 q');
  assert.match(src, /extra: q \? `q=\$\{encodeURIComponent\(q\)\}&` : ''/, 'listParams 没给 extra');
});

t('服务端把搜索词回填进输入框', () => {
  /* 光有占位不够：模板里留着 <!--QVAL--> 而服务端不替换，
     无 JS 时读者看到的是一个 value 里带注释文本的空框。 */
  assert.match(src, /replace\('<!--QVAL-->',\s*esc\(/, '没有回填语句，占位会原样吐给浏览器');
});

t('无结果时给出可操作的文案，不是空白', () => {
  assert.match(src, /没有找到与「\$\{esc\(res\.q\)\}」相关的文章/, '空态没有搜索词回显');
});

/* 首屏高亮与空态是端到端行为，光看源码里有 hl() 会假绿：
   前端 public/index.html 一直有 hl()，但 SSR 不走它，线上照样一个 <mark> 都没有。
   这里直接跑 applyList（纯字符串变换，不碰 D1），验它吐出来的 HTML。 */
const ssrShell =
  '<html><head></head><body><h1 id="hero-title">写字的地方</h1><p id="hero-sub">副标题</p>' +
  '<!--LIST--><!--PAGER--><!--SIDERECENT--></body></html>';
const ssrPost = {
  slug: 'cache-post', title: '缓存命中笔记', excerpt: '缓存与 c++ 的边界',
  tags: ['缓存', 'dns'], category: '缓存', cover: '/thumbs/a.webp',
  published_at: '2026-11-20 00:00:00', reading: 3, words: 100, comments: 0,
};
const ssr = (q, posts) =>
  applyList(ssrShell, {
    q, base: '/', page: 1, extra: q ? `q=${encodeURIComponent(q)}&` : '',
    data: { posts, page: 1, pages: 1, total: posts.length },
  }).body;

t('SSR 首屏把关键词包成 <mark>，标题/摘要/标签都覆盖', () => {
  const out = ssr('缓存', [ssrPost]);
  const marks = [...out.matchAll(/<mark>(.*?)<\/mark>/g)].map((m) => m[1]);
  assert.ok(marks.length >= 3, `只高亮 ${marks.length} 处，标题/摘要/标签应各有一处`);
  assert.ok(marks.every((x) => x === '缓存'), `mark 内容不是纯关键词：${marks.join('|')}`);
  assert.match(out, /<h1 id="hero-title">搜索：缓存<\/h1>/, '搜索页 H1 没在服务端换掉');
});

t('SSR 高亮对正则元词与 HTML 注入安全', () => {
  const plus = ssr('c++', [ssrPost]);
  assert.match(plus, /<mark>c\+\+<\/mark>/, '带正则元词的查询没匹配到自己');
  const evil = ssr('<img src=x onerror=alert(1)>', [ssrPost]);
  assert.ok(!/<img\s+src=x\s+onerror/.test(evil), '查询词被当成真标签注入进页面');
  assert.match(evil, /&lt;img/, '查询词没有按文本转义');
});

t('SSR 空结果给结构化提示与两条出口', () => {
  const out = ssr('zzz不存在的词zzz', []);
  assert.match(out, /<div class="empty empty-search">/, '空态不是结构化容器');
  assert.match(out, /zzz不存在的词zzz/, '空态没回显关键词');
  const box = out.slice(out.indexOf('empty-search'), out.indexOf('empty-search') + 600);
  assert.equal((box.match(/<a /g) || []).length, 2, '空态应有两条出口');
});

t('没有 q 时不制造高亮，也不套搜索空态', () => {
  assert.doesNotMatch(ssr('', [ssrPost]), /<mark>/, '普通列表被误高亮');
  assert.doesNotMatch(ssr('', []), /empty-search/, '普通空列表套了搜索空态');
});

/* ---------- 评论分页 ---------- */
t('评论按根评论分页，回复跟着父走', () => {
  const many = rows(10);
  const withReply = [...many, { ...many[8], id: 999, parent_id: many[8].id, content: 'REPLY_MARK' }];
  const h = renderComments(withReply, 11, null, { cpage: 1, base: '/p/x' });
  const list = h.slice(h.indexOf('id="cmt-list"'), h.indexOf('<form'));
  /* 第 1 页 8 条根评论，第 9 条的回复不能出现在这一页 ——
     分页按总条数切的话，读者会看到一条没有父评论的「回复」。
     判据用内容标记而不是「回复」二字：每条根评论的按钮里都有这两个字。 */
  assert.equal((list.match(/class="cmt" data-cid/g) || []).length, 8, '第 1 页不是 8 条');
  assert.ok(!list.includes('REPLY_MARK'), '第 9 条评论的回复被提前渲染到第 1 页');
});

t('分页链接是 <a href="?cpage=N#comments">，无 JS 可点', () => {
  const h = renderComments(rows(10), 10, null, { cpage: 1, base: '/p/demo' });
  assert.match(h, /<nav class="cmt-pager" aria-label="评论分页"/);
  assert.match(h, /<a class="btn sm" href="\/p\/demo\?cpage=2#comments" rel="next">/, '下一页不是真链接');
  assert.match(h, /<span class="btn sm is-off"[^>]*>← 上一页/, '第 1 页的「上一页」不该是链接');
});

t('末页没有下一页链接，只有禁用态', () => {
  const h = renderComments(rows(10), 10, null, { cpage: 2, base: '/p/demo' });
  assert.match(h, /href="\/p\/demo\?cpage=1#comments" rel="prev"/, '第 2 页没有上一页链接');
  assert.ok(!/rel="next"/.test(h), '末页仍然给了下一页链接');
});

t('只有一页时不出分页控件', () => {
  const h = renderComments(rows(3), 3, null, { cpage: 1, base: '/p/demo' });
  /* 容器 #cmt-pager 一直都在（客户端重绘时写它），判据是里面没有 nav。 */
  assert.ok(!h.includes('<nav class="cmt-pager"'), '单页也画了分页');
});

t('页码越界被夹到末页，不 404 不空白', () => {
  const h = renderComments(rows(10), 10, null, { cpage: 99, base: '/p/demo' });
  assert.match(h, /评论 2 \/ 2 页/, '越界页码没有被夹住');
  assert.equal((h.match(/class="cmt" data-cid/g) || []).length, 2, '末页条数不对');
});

/* 服务端与客户端各切一次，两处常量必须相等 ——
   不等的话，发完一条评论，客户端重绘会把整个评论列表铺开、分页控件消失。 */
t('客户端与服务端的每页条数一致', () => {
  const s = src.match(/const CMT_PER = (\d+);/);
  const c = post.match(/const CMT_PER = (\d+);/);
  assert.ok(s, 'src 里找不到 CMT_PER');
  assert.ok(c, 'post.html 里找不到 CMT_PER');
  assert.equal(c[1], s[1], `客户端 ${c[1]} 条/页，服务端 ${s[1]} 条/页`);
});

t('客户端重绘后仍然按页切片，并更新分页控件', () => {
  const at = post.indexOf('async function loadComments');
  const body = post.slice(at, post.indexOf('\nfunction avatarText', at));
  assert.match(body, /comments\.slice\(/, '重绘时没有切片，分页会失效');
  assert.match(body, /cmtPagerHtml\(/, '重绘后没有更新分页控件');
});

/* 服务端把条数写进 data-per：断言之外，也让排查的人一眼看到当前页多大。 */
t('评论区把每页条数写进 DOM', () => {
  const h = renderComments(rows(2), 2, null, {});
  assert.match(h, /data-per="8"/);
});

console.log(`\nnojs fallback: ${pass} passed`);
