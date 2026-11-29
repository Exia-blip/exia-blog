/**
 * 主域读取的唯一一份（脚本侧）。
 *
 * 为什么要有这个文件：Worker 侧的主域只有 `wrangler.jsonc` 的 SITE_ORIGIN 一个真源，
 * 但脚本侧曾经在四处各写了一遍字面量（check-live / perf-vitals / admin-autologin /
 * package.json 的两个 npm script）。结果 2026-11-29 换主域时，代码一行没改就全站
 * 换了域，脚本还在打旧域 —— 体检报「不可达」，被当成 DNS 事故的第二现场查了半天。
 *
 * 换域名时仍然只改 wrangler.jsonc 那一行，这里的读取会自动跟上。
 * 读不到（比如仓库被单独拷出去）才退回硬编码值，宁可打一个可能过期的地址，
 * 也不要让整个体检脚本因为 ENOENT 直接崩掉。
 */
import { readFileSync } from 'node:fs';

const FALLBACK = 'https://exia.de5.net';

export function siteOriginFromConfig() {
  try {
    const raw = readFileSync(new URL('../wrangler.jsonc', import.meta.url), 'utf8');
    const m = raw.match(/"SITE_ORIGIN"\s*:\s*"([^"]+)"/);
    if (m && m[1]) return m[1].replace(/\/+$/, '');
  } catch {
    // 配置读不到就用兜底，不抛：脚本的价值在于把问题报出来，不是自己先挂
  }
  return FALLBACK;
}

export const SITE_ORIGIN = siteOriginFromConfig();
