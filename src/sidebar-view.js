/* 侧栏「归档月历」与「站点统计」的视图层。
 *
 * 单独成模块的理由：这两块是纯格式化（SQL 行 → HTML 片段），把它留在 index.js
 * 里就只能靠「起一个 Worker 打真页面」来验，而这类东西最容易错的地方
 * 恰恰是纯函数那几处 —— 月份跨时区归属、空数据、条数截断、转义。
 * 拆出来之后 scripts/test-sidebar-view.mjs 能直接喂构造数据。
 *
 * 口径提示：months 的行必须由调用方用**公开闸门**（is_private=0 + hidden=0 + liveSql）
 * 查出来，本模块不做任何过滤 —— 一旦这里再筛一次，月历之和就会小于 /api/posts 的 total。
 */

import { localParts } from './utils.js';

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ESC[c]);

/* 月历最多铺几格：右栏 300px、两列，8 格刚好四行；再多就把「最近」挤出首屏。 */
export const MONTH_TILES = 8;

/** `2026-11` → `{ year: '2026', label: '11 月' }`。取不到年份就退回原文，不编默认值。 */
function splitYm(ym) {
  const m = String(ym || '').match(/^(\d{4})-(\d{2})$/);
  if (!m) return { year: '', label: String(ym || '') };
  return { year: m[1], label: `${Number(m[2])} 月` };
}

/**
 * 月历瓷砖。按 ym 降序取前 8 格，链接落到 /archive/<年>（该页按年分组，不会 404）。
 * 空数组返回空串：模板里那层 .side-months 容器还在，但里面不留占位噪声。
 */
export function monthTiles(rows = []) {
  return (rows || [])
    .slice(0, MONTH_TILES)
    .map((r) => {
      const { year, label } = splitYm(r.ym);
      const count = Number(r.c) || 0;
      const href = year ? `/archive/${year}` : '/archive';
      return (
        `<a class="sm" href="${href}" title="${esc(year ? `${year} 年 ${label}` : label)}">` +
        `<b>${esc(label)}</b><i>${count} 篇</i></a>`
      );
    })
    .join('');
}

/**
 * 建站天数：从首篇发布到今天，按北京时间数自然日，含首尾两天。
 * 用 localParts 而不是 new Date().toISOString()：UTC 切片会让 0–8 点之间少算一天。
 * first_at 解析不出来时返回 0（调用方据此不显示这一项，而不是显示「1 天」）。
 */
export function daysSince(firstAt, now = Date.now()) {
  const a = localParts(firstAt);
  if (!a || !a.y || !a.d) return 0;
  const start = Date.UTC(Number(a.y), Number(a.m) - 1, Number(a.d));
  const n = localParts(new Date(now).toISOString());
  if (!n || !n.y || !n.d) return 0;
  const today = Date.UTC(Number(n.y), Number(n.m) - 1, Number(n.d));
  const diff = Math.round((today - start) / 86400000);
  return diff >= 0 ? diff + 1 : 0;
}

/**
 * 站点统计四格。数字全部来自同一个公开闸门：
 * total 与列表页「共 N 篇」同源（listPosts 的 COUNT），days 由首篇日期推，
 * cats 是栏目常量长度，tags 是标签接口的行数。
 * 传 0 的项直接不渲染 —— 宁缺不错：显示「0 个标签」等于告诉读者站坏了。
 */
export function statItems({ total = 0, first_at = '', cats = 0, tags = 0 } = {}, now = Date.now()) {
  const days = daysSince(first_at, now);
  const items = [
    ['文章', total],
    ['栏目', cats],
    ['标签', tags],
    ['运行', days ? `${days} 天` : 0],
  ];
  return items
    .filter(([, v]) => v)
    .map(([k, v]) => `<li><b>${esc(v)}</b>${esc(k)}</li>`)
    .join('');
}
