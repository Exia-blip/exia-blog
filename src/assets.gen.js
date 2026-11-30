/* 自动生成，不要手改。改完 public 里的 js/css 跑一次：
 *   npm run build:sri
 * 测试里有一条会校验这份表与磁盘文件是否同步，忘了跑会被发版闸门拦下。 */
export const ASSET_HASH = {
  'accent-from-cover.js': { v: '942dd86c73', i: 'sha384-R0ZrPdDDTbWS+gE4Uc/zSt1mBoPAdRo4to6o1kHaPI2Js1FNHcm/wOKULGl5q3do' },
  'app.js': { v: '7234282ac7', i: 'sha384-Vi5TSRbe/3gQslWF2iB8qMB3g7V9TFWiLEybqxKtUp+lLXkcW7TDGtZTLNbwgiuG' },
  'avatar.js': { v: '13fb3a7d52', i: 'sha384-rXytu9LqUdAgLzs0wUtX3S00WHDVx4x6bQcHWKiyJ9LH1RAi4y9Eg55+Kl/yfQxE' },
  'boot.js': { v: '01956cba31', i: 'sha384-HBkR6v0RAqcZuzTEUq/AclQFoVoal510gO9NSk+rapSaAWZ+ZlxtycWK44pU8B7v' },
  'copy-notice.js': { v: '9244b7ce73', i: 'sha384-l5UVmwYDiWq68IRagkZJfz+I+EGGEWJR5keZkDJ0ZFqUbea2ojbOuUSLrNdgnxT3' },
  'cover.js': { v: 'df82152a9d', i: 'sha384-A3lOG3f+LLp59TfT44W10oVZGE+h+s9Yl5/xBZhE80fk8zuyMXhMOcpF+aMGpe8u' },
  'md.js': { v: 'b97e50f317', i: 'sha384-0FEo5f23AqHIRcIeFiT8ev0lD0o7s+LpUIdPRMnxLqe9wjGDOXSqtL1pjSlU2GiB' },
  'style.css': { v: '35a2d9686d', i: 'sha384-3aEVo97vy7TpUpBUyEwEGnjV6UE2P3qOccsv5Z87CGc5fwvNtlQRsLvHSGBLOH/O' },
  'theme.js': { v: '7b384fcaee', i: 'sha384-L63UBB9X5famJaSY4fokVL4AffIKSI3p2zTpSEuBPUNGe/BXYgwNXE3nEyhFp2a9' },
  'vendor/mermaid.min.js': { v: '07e37dfa97', i: 'sha384-o+g/BxPwhi0C3RK7oQBxQuNimeafQ3GE/ST4iT2BxVI4Wzt60SH4pq9iXVYujjaS' },
};

/* 各主题的 --bg，给 theme-color 与 PWA manifest 用（[P-055]）。
   构建期从 CSS 读出来，所以「改了主题底色但忘了改常量」这种漏法不存在了。 */
export const THEME_BG = {
  'anzhiyu': '#f7f9fe',
};

/* 各主题暗色模式的 --bg，给 SSR 首屏那条 media="(prefers-color-scheme: dark)" 用。
   同样从 CSS 派生：JS 未执行时就该有正确的顶栏色，不能等运行时再补。 */
export const THEME_BG_DARK = {
  'anzhiyu': '#18171d',
};
