// 边缘缓存的小封装：取、存、失效都在这里，页面侧只关心 URL。

/* HTML 的统一缓存口径：
   - 浏览器 max-age=0：每次回源校验，不会把旧页面按 zone 的 Browser Cache TTL 压 4 小时
   - 边缘 s-maxage=300：CF 与 Worker 内 caches.default 都认这个数。
     内容更新不靠等 TTL —— 发布/改文/删文都会 bustPaths 主动清，所以放宽到 5 分钟没有延迟感，
     换来的是回源次数（以及 Worker CPU 时间）成比例下降
   - stale-while-revalidate=60：过期后先给旧的、后台刷新，但**只允许 60 秒**。
     以前是 86400（一天），结果部署后旧 HTML 在国内边缘节点能活一整天：
     旧 HTML 里内联的 __THEME_IDS__ 是九套主题名单，读者 localStorage 里存着
     已下架主题 id，旧脚本用它过了白名单，把 data-theme 设成没有 CSS 的旧皮肤，
     整站退化成默认形态 —— 表现就是"部署了、我这边正常，老板刷新还是乱版"。
     bustPaths 只清得掉 Worker 内 caches.default，清不了 CF 边缘那层，
     所以 stale 窗口必须自己短到不会跨部署。60 秒只兜住回源那一瞬的延迟，
     不再让旧版跨天存活。HTML 里带内容哈希的资源引用，决定了它不能长期 stale。 */
export const EDGE_TTL = 300;
export const EDGE_SWR = 60;
/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */
export const pageCacheControl = () =>
  `public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`;

export function cacheUrl(url) {
  return new URL(url).toString();
}

export async function edgeGet(url) {
  try {
    return await caches.default.match(cacheUrl(url));
  } catch {
    return null;
  }
}

/** 存一份供匿名访客复用的副本：s-maxage 控制边缘，浏览器那边由调用方改头 */
/* 写回 caches.default 的副本。
   注意这里必须把 swr 一起写进去：以前只写 `public, s-maxage=${ttl}`，
   于是同一个页面有两条口径 —— CF 边缘层（看回给浏览器的响应头）带 SWR，
   Worker 内这层只有硬 TTL。过期后命中 Worker 内缓存的那条路会先卡一次回源，
   表现出来就是"有时秒开、有时 300ms"，查起来很难。
   ttl / swr 都跟 pageCacheControl() 用同一组常量，改一处两边同步。 */
export async function edgePut(url, res, ttl = EDGE_TTL, swr = EDGE_SWR) {
  const headers = new Headers(res.headers);
  headers.set('cache-control', `public, s-maxage=${ttl}, stale-while-revalidate=${swr}`);
  headers.delete('set-cookie');
  /* 分段耗时是「这一次回源」的账，存进缓存就会被下一次命中当真。
     withServerTiming 本身会跳过已带头的响应，这里再删一次是防老副本。 */
  headers.delete('server-timing');
  const copy = new Response(res.body, { status: res.status, statusText: res.statusText, headers });
  try {
    await caches.default.put(cacheUrl(url), copy.clone());
  } catch {
    /* 配额或非法请求，忽略即可 */
  }
  return copy;
}

/**
 * 发布 / 改文章后主动删掉边缘缓存。
 * 比单纯等 TTL 过期靠谱：用户发完文刷新就能看到，不用赌那 45 秒。
 */
export async function bustPaths(origin, paths) {
  const c = caches.default;
  await Promise.all(
    paths.filter(Boolean).map(async (p) => {
      try {
        await c.delete(new URL(p, origin).toString());
      } catch {
        /* ignore */
      }
    })
  );
}
