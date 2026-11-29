/**
 * 从标题里挑一个「能当战果看的数字」。
 *
 * 为什么不能简单地取标题里第一个数字序列：站里的标题大量带技术专名，
 * `D1`、`R2`、`H2`、`OAuth 2.0` 里的数字会被无差别抽出来，放大到半张卡高
 * 就是把产品名当成了成绩。HTTP 状态码（302 / 304 / 103 / 200）同理——它们是
 * 文章的主题，不是文章的结论。
 *
 * 所以只认两种形态：
 *   ① 对比对：`549ms 到 96ms`、`0.0176 到 0` —— 起点终点至少一端带单位或是小数；
 *   ② 单个量：`数字 + 单位`（20 分钟 / 1100 次 / 16 行 / 182px / 10 万），
 *      或小于 1 的纯小数（0.0176）。
 *
 * 前边界必须是「非字母数字」。它挡的不是 `D1`（D1 的 1 后面没有单位，本来就抽不到），
 * 而是字母紧贴的小版本号：`v0.9` 少了这条会被当成 0.9 的战果。单个小数额外要求 < 1：
 * `OAuth 2.0`、`HTTP 1.1` 是版本号不是成绩，将来标题里会碰到。
 *
 * 抽不到就返回 null —— 没有硬数字的文章，卡片保持原来的纯标题版式。
 * 宁可 32 张不放大，也不要把「D1」的 1 放大成版面主角。
 */

const UNIT = 'ms|px|%|秒|分钟|小时|天|行|条|篇|次|倍|万|亿|KB|MB|GB|K|B';
// 数字 + 可选单位（`549ms` / `20 分钟` / `1100 次`）；单位必须跟数字相邻（允许一个空格）
const QTY = `\\d+(?:\\.\\d+)?\\s*(?:${UNIT})?`;

const PAIR_RE = new RegExp(`(?<![A-Za-z0-9])(${QTY})\\s*(?:→|->|到)\\s*(${QTY})`);
const SINGLE_RE = new RegExp(`(?<![A-Za-z0-9])(\\d+\\.\\d+|\\d+\\s*(?:${UNIT}))(?![A-Za-z0-9])`);

const hasUnit = (s) => new RegExp(`(?:${UNIT})$`).test(s.replace(/\s+/g, ''));
const isFraction = (s) => /^\d+\.\d+$/.test(s.replace(/\s+/g, ''));

/** 把 `549ms` 拆成 { num:'549', unit:'ms' }，方便排版时只放大数字、单位缩一号。 */
export function splitQty(qty) {
  const m = String(qty).replace(/\s+/g, '').match(new RegExp(`^(\\d+(?:\\.\\d+)?)(?:(${UNIT}))?$`));
  return m ? { num: m[1], unit: m[2] || '' } : { num: String(qty), unit: '' };
}

/**
 * @returns {null | {kind:'pair', from:{num,unit}, to:{num,unit}} | {kind:'single', value:{num,unit}}}
 */
export function pickStat(title) {
  const text = String(title || '');
  // 逐个别看（不是只看第一个）：第一个候选可能是版本号 `OAuth 2.0`，
  // 直接 return null 会把后面真正的 `20 分钟` 一起漏掉。
  for (const pair of text.matchAll(new RegExp(PAIR_RE.source, 'g'))) {
    const from = pair[1].trim();
    const to = pair[2].trim();
    // 两端都是裸整数（页码区间之类）不算成绩
    if (hasUnit(from) || hasUnit(to) || isFraction(from) || isFraction(to)) {
      return { kind: 'pair', from: splitQty(from), to: splitQty(to) };
    }
  }
  for (const single of text.matchAll(new RegExp(SINGLE_RE.source, 'g'))) {
    const raw = single[1].trim();
    if (isFraction(raw) && Number(raw) >= 1) continue; // 2.0 / 1.1 这类版本号，不是成绩
    return { kind: 'single', value: splitQty(raw) };
  }
  return null;
}

/** 卡片上的一行展示文案：对比对保留箭头，单个量原样。 */
export function statText(stat) {
  if (!stat) return '';
  if (stat.kind === 'pair') {
    const a = `${stat.from.num}${stat.from.unit}`;
    const b = `${stat.to.num}${stat.to.unit}`;
    return `${a} → ${b}`;
  }
  return `${stat.value.num}${stat.value.unit}`;
}
