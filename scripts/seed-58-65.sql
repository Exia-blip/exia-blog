-- 由 scripts/seed-58-65.mjs 生成，勿手改
-- 第 58~65 篇：每周两篇（周三 / 周六 09:00 北京时间 = 01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('dns-delegation-blind', '1.1.1.1 打得开，不代表站是活的：lame delegation 怎么把整站藏起来', '## 结论

站挂了，但只在别人那里挂。我这边浏览器打开 `https://miu.sryze.cc` 是 200，`curl` 也是 200，DevTools 里一切正常；同一时刻 Google 的解析器对这个域名返回 SERVFAIL，阿里 DNS 和腾讯 DNS 也是 SERVFAIL。四家公共解析器只有一家能拿到 A 记录，而那一家恰好是我托管站点的那一家。

原因写在注册局的委派记录里：`sryze.cc` 的 NS 被指向 `ns1/2/3.stackryze.com` 三台机器。这三台从我的网络能答出 SOA、能答出 `miu` 子域的 NS 委派、能答出 A 记录，唯独从 Google、阿里、腾讯的出口一个字节都收不到。父域的这一级断了，子域的委派再正确也传不出去。

判断这件事有一条硬判据，和 DNSSEC 无关，和 TTL 无关，和缓存也无关：**拿同一组问题去问四家公共解析器，数有几家给得出答案**。1 家不是「大部分正常」，1 家意味着除了自己几乎没人打得开。

这篇只有两件事：为什么「我能打开」构不成证据，以及怎么在五分钟内把这条链上的四级分开。

## 一、「我能打开」为什么不算证据

第一次看到告警时我的第一反应是查本站：Worker 版本、D1 连接、CSP、证书。全是绿的。第二反应是让报障的人清缓存——这一步错了两个小时。

真正的错误在于：**我用一个和被诊断对象同源的观察者去验证它。**

`miu.sryze.cc` 是 Cloudflare 上的一个 zone（Worker 自定义域挂在上面）。Cloudflare 的公共解析器 1.1.1.1 和 Cloudflare 的权威 DNS 在同一家公司内部，它查自家托管的 zone 时不必走公网那一圈：它知道这个 zone 就在自己机房里。于是父域委派断没断，对它没有影响。

这台机器的 ISP 解析器同理——它缓存着前几天委派还正确时的那条 A，TTL 300 秒一过本该重新问，但只要上游某一跳还能答，它就继续答。

所以「本机能打开」这件事，只证明**本机这条线路上有一份答案**。它不能证明：

- 权威服务器是否可达
- 父域委派是否指向活着的服务器
- 换了运营商、换了国家、换了搜索引擎爬虫，还能不能解析

这三件事只有换观察者才能测。

| 观察者 | 结果 | 能证明什么 |
|---|---|---|
| 本机 Chrome | 200 | 本机线路上有一份答案 |
| 本机 `curl` | 200，322ms | 同上，且走的是系统解析器 |
| `cloudflare-dns.com` DoH | A 两条：104.21.32.212 / 172.67.187.124 | Cloudflare 内部能解析自己的 zone |
| `dns.google` DoH | SERVFAIL，EDE 22 | 公网这条路断了 |
| `223.5.5.5`（阿里） | SERVFAIL | 国内一条线路也断了 |
| `doh.pub`（腾讯） | SERVFAIL | 再一条国内线路断了 |

四家里只有一家有答案，而那一家的答案来自内部捷径。把它当「1/4 正常」是错的，正确读法是**0/3 个外部观察者能解析**。

## 二、把链拆成四级，从最外面往里查

一个域名能不能打开，中间隔着四级，任何一级坏掉，症状都是「打不开」。混在一起查就会陷入「本机能开 / 别人不能开」的循环。这四级按从外到内的顺序：

1. **注册局**：`.cc` 的注册库里，这个域名的 NS 记录写了谁。这一级只有注册商能改。
2. **父域权威**：注册局写的那些 NS，是不是真的在对外提供这个 zone。答得出 SOA 才算活着。
3. **子域委派**：父域的 zone 里，`miu` 这条 NS 记录指向哪里。
4. **子域权威**：被指向的那两台（本站是 `carlane` / `duke.ns.cloudflare.com`）能不能答出 A。

第 4 级最容易查、最容易误判。我一开始就是从里往外查的：`dig miu.sryze.cc @carlane.ns.cloudflare.com` 答得好好的，于是认为 DNS 没问题。错在第 2 级——我在问一个**根本没人能走到**的服务器。

正确的顺序是从外往里，因为外层的错误会让内层的所有检查失去意义。

### 第一级：注册局到底写了什么

RDAP 是唯一能读到注册局原始记录的地方，不要用 `whois` 的输出猜：

```bash
curl -s https://rdap.verisign.com/cc/v1/domain/sryze.cc
```

四条关键字段：

| 字段 | 值 | 说明 |
|---|---|---|
| 注册商 | Porkbun LLC | 域名在这里，能改 NS 的只有它 |
| 到期 | 2028-02-16T08:00:12Z | 离到期还有一年多，不是欠费暂停 |
| status | client delete prohibited, client transfer prohibited | 只有两个保护性锁，没有 hold / pendingDelete |
| 注册局最后变更 | 2026-11-29T10:36:13Z | 委派就是这一刻被改的 |
| 委派 NS | ns1/2/3.stackryze.com | 三台，都不是 Cloudflare、不是 Porkbun |

「到期还有一年多」和「status 只有两个锁」这两条把三个常见假说直接排掉：域名没过期、没被注册商 hold、没进赎回期。

### 第二级：这三台 NS 到底活不活

三台的 A 分别是 `165.227.92.220`（DigitalOcean）、`45.142.178.25`、`152.67.176.100`（Oracle Cloud）——三台不同机房，不像同一台机器的三个别名。

从我这台机器上问，三台都答：

```text
$ dig +short SOA sryze.cc @165.227.92.220
ns1.stackryze.com. hostmaster.sryze.cc. 2026112830 10800 3600 604800 3600

$ dig +short NS miu.sryze.cc @165.227.92.220
carlane.ns.cloudflare.com.
duke.ns.cloudflare.com.
```

序列号 `2026112830`、刷新 10800、重试 3600、过期 604800、最小 TTL 3600，是一份格式完全正常、内容也完全正确的 zone。子域委派也对。

同一时刻 Google 的答案是这样的：

```json
{"Status":2,"Comment":"Name servers did not respond
 [152.67.176.100, 165.227.92.220, 45.142.178.25]",
 "extended_dns_errors":[{"info_code":22,
 "extra_text":"At delegation sryze.cc for miu.sryze.cc/a"}]}
```

`Status: 2` 就是 SERVFAIL。`info_code: 22` 是 EDE 22（No Reachable Authority），`extra_text` 明确写了「在 sryze.cc 这一级委派上」。三台 IP 全列出来了，一台都没回。

同一个问题、同一个时刻、两份相反的答案，差别只在**问的人从哪来**。这就是「本机探针只代表一条线路」的具体含义：它不是「可能不准」，是「已经不准，而且不准的方向刚好让你误以为没事」。

### 第三、四级：子域其实是对的

`miu` 的子域委派和 A 都对，这也是为什么最初的排查会跑偏：

| 查询 | 答案 |
|---|---|
| `miu.sryze.cc NS` | carlane.ns.cloudflare.com / duke.ns.cloudflare.com |
| `miu.sryze.cc A` | 104.21.32.212 / 172.67.187.124 |
| `miu.sryze.cc SOA` | carlane.ns.cloudflare.com. dns.cloudflare.com. 2418944169 10000 2400 604800 1800 |

从 Cloudflare 的解析器问，连 SOA 都给得出来。这份「全绿」是最坏的假象：它让排查停在「DNS 没问题」这一步，而真正坏的那一级在它上面。

## 三、三个看着像原因、其实不是的东西

### SERVFAIL 不等于 DNSSEC 验不过

DNSSEC 验签失败在多数递归上也是 SERVFAIL，所以看到 SERVFAIL 就往 DNSSEC 查是很自然的联想。但这个域名**没签**：RDAP 里 `secureDNS.delegationSigned: false`，父域也没有 DS 记录。没有签名就没有验签失败。

区分方法：看 EDE 的 `info_code`。验签失败一般是 6（DNSSEC Bogus）或 9（DNSKEY Missing）；22 是「权威不可达」，和签名无关。

### 「NXDOMAIN」是浏览器翻译的结果

报障的人看到的是 `DNS_PROBE_FINISHED_NXDOMAIN`，看起来像「域名不存在」。但解析器上游拿到的是 SERVFAIL，Chrome 在若干次重试后把它渲染成 NXDOMAIN 的文案。域名存在与否看 RDAP，不看浏览器那行字。

### 「过期」也排掉了

到期 2028-02-16，还有一年多。这条本来是最好排除的，但它是最常被当成结论的——因为「域名过期」能解释一切，而且一旦信了就会去续费，不做任何验证。

## 四、修法：注册局那一级只能从注册商改

这里有个容易被忽略的好消息：**zone 没丢，只是委派指错了。**

我去问 Porkbun 自己的权威服务器（这就是把 NS 改回去之后会被指向的那一批）：

| 探测对象 | 地址 | 结果 |
|---|---|---|
| ns1.porkbun.com | 54.190.240.24 | 权威答出 `sryze.cc` SOA，`miu.sryze.cc NS` 两条，A 两条 |
| curitiba.ns.porkbun.com | 173.245.58.37 | 同上 |
| fortaleza.ns.porkbun.com | 162.159.8.140 | 同上 |

三台的答案里，`miu` 的委派和 A 都在。也就是说：**把注册局的 NS 切回 Porkbun，子域立刻恢复，不需要重建任何记录，也不需要在 Cloudflare 建 apex zone。**

（这也是之前那次「路径 B：先建 apex zone 再改」为什么是多余的——apex 的 NS 从来不在 Cloudflare 手里，建了也不会有任何解析器来问它。）

修复动作按层级分：

| 层级 | 动作 | 谁能做 |
|---|---|---|
| 注册局 NS | 切回 Porkbun 默认 NS | 只有 Porkbun（控制台或 API） |
| 父域 NS 记录 | stackryze 那三台不可达，改不了 | 无法从本站修 |
| 子域委派 | 已经正确，不动 | — |
| 子域权威 | 已经正确，不动 | — |

保存后不是立刻生效。三层缓存叠加：注册局把 NS RRset 的 TTL 给的是 86400（一天），递归要等它过期；改之前那些解析器存过 SERVFAIL 的负缓存，也要等；浏览器自己还有一份。所以判断「改没改成功」不能用「现在我能不能打开」——那条判据会被自己的缓存骗。要用**注册局记录的最后变更时间**：它变了，才算真改了。

## 五、把这件事做成一条命令

手动查四级的问题是：你会漏级，而且漏的那一级通常就是坏的那一级。所以我把这套判断写成了一个脚本 `scripts/check-dns-delegation.mjs`，退出码就是结论：

| 退出码 | 含义 |
|---|---|
| 0 | 四级全通，公共解析器都给得出 A |
| 1 | 父域权威不应答（lame delegation） |
| 6 | 本机能解析，但四家公共解析器里少于四家有 A |

设计上踩过两个坑，都值得记：

**RDAP 只认注册域。** 一开始脚本直接拿 `miu.sryze.cc` 去查 RDAP，`.cc` 的 RDAP 服务对子域返回 404，脚本把 404 读成「域名未注册」，输出一句「域名可能已过期」。这就是典型的「判据只等价于一个更弱的东西」：404 的可能原因有几十种，能被当成结论的只有注册域的那一条路。改成逐级回退（`miu.sryze.cc` → `sryze.cc`）之后才对。

**四家解析器要并行问，而且要在报告里直接给分数。** 单条「SERVFAIL」看不出严重程度，`1/4 家有 A` 一眼就知道。脚本现在的输出是这样：

```text
公共解析器 A      1/4 家有 A　cloudflare=2 条  google=SERVFAIL  alidns=SERVFAIL  dnspod=SERVFAIL
```

另外加了 `--watch`，因为「等生效」这件事没法靠人守着：注册局 TTL 一天，负缓存不定，肉眼盯一小时什么都看不出来。`--watch` 每几分钟重跑一次，一旦 4/4 就停。

## 六、这条链上还有一个定时炸弹：证书

Cloudflare 给自定义域签的证书 `2027-01-29` 到期。自动续期需要在到期前几十天完成一次域名验证，验证本身要访问这个域名——委派坏着的时候，这一步必然失败。

也就是说这个故障有个延迟爆炸的形态：今天看起来只是「部分人打不开」，到 12 月底续期窗口打开、验证失败，到期当天所有人都会拿到证书错误。而那时候再修 DNS，还要额外等一次重签。

判断这件事不需要额外工具，看证书的 `notAfter` 就够了：

```bash
echo | openssl s_client -connect miu.sryze.cc:443 -servername miu.sryze.cc 2>/dev/null \
  | openssl x509 -noout -dates
```

## 怎么自己验一遍

| 要验的事 | 命令 | 期望 |
|---|---|---|
| 注册局写了哪三台 NS | `curl -s https://rdap.verisign.com/cc/v1/domain/sryze.cc` | 看 `nameservers` 与 `events` 里最后一条 `last changed` |
| 四家解析器几家有 A | `node scripts/check-dns-delegation.mjs` | 退出码 0，输出 `4/4 家有 A` |
| 父域权威是否应答 | `dig +short SOA sryze.cc @<其中一台NS的IP>` | 有 SOA 才叫活着；超时就是 lame |
| 子域委派是否正确 | `dig +short NS miu.sryze.cc @<父域NS的IP>` | 应该是 Cloudflare 那两台 |
| 改完是否真生效 | `node scripts/check-dns-delegation.mjs --watch` | 等 4/4；同时 RDAP 的 `last changed` 必须变 |
| 证书还剩多久 | `openssl s_client ... \| openssl x509 -noout -dates` | `notAfter` 早于下个季度就要先修 DNS |

最后一条判据是这篇里唯一我建议所有自建站的人都加进发版流程的：**别用「我这儿能打开」验收域名。** 用「四家里有几家能解析」。前者测的是你的网络，后者测的是互联网。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>站挂了，但只在别人那里挂。我这边浏览器打开 <code>https://miu.sryze.cc</code> 是 200，<code>curl</code> 也是 200，DevTools 里一切正常；同一时刻 Google 的解析器对这个域名返回 SERVFAIL，阿里 DNS 和腾讯 DNS 也是 SERVFAIL。四家公共解析器只有一家能拿到 A 记录，而那一家恰好是我托管站点的那一家。</p>
<p>原因写在注册局的委派记录里：<code>sryze.cc</code> 的 NS 被指向 <code>ns1/2/3.stackryze.com</code> 三台机器。这三台从我的网络能答出 SOA、能答出 <code>miu</code> 子域的 NS 委派、能答出 A 记录，唯独从 Google、阿里、腾讯的出口一个字节都收不到。父域的这一级断了，子域的委派再正确也传不出去。</p>
<p>判断这件事有一条硬判据，和 DNSSEC 无关，和 TTL 无关，和缓存也无关：<strong>拿同一组问题去问四家公共解析器，数有几家给得出答案</strong>。1 家不是「大部分正常」，1 家意味着除了自己几乎没人打得开。</p>
<p>这篇只有两件事：为什么「我能打开」构不成证据，以及怎么在五分钟内把这条链上的四级分开。</p>
<h2 id="一-我能打开-为什么不算证据"><a class="h-anchor" href="#一-我能打开-为什么不算证据">#</a>一、「我能打开」为什么不算证据</h2>
<p>第一次看到告警时我的第一反应是查本站：Worker 版本、D1 连接、CSP、证书。全是绿的。第二反应是让报障的人清缓存——这一步错了两个小时。</p>
<p>真正的错误在于：<strong>我用一个和被诊断对象同源的观察者去验证它。</strong></p>
<p><code>miu.sryze.cc</code> 是 Cloudflare 上的一个 zone（Worker 自定义域挂在上面）。Cloudflare 的公共解析器 1.1.1.1 和 Cloudflare 的权威 DNS 在同一家公司内部，它查自家托管的 zone 时不必走公网那一圈：它知道这个 zone 就在自己机房里。于是父域委派断没断，对它没有影响。</p>
<p>这台机器的 ISP 解析器同理——它缓存着前几天委派还正确时的那条 A，TTL 300 秒一过本该重新问，但只要上游某一跳还能答，它就继续答。</p>
<p>所以「本机能打开」这件事，只证明<strong>本机这条线路上有一份答案</strong>。它不能证明：</p>
<ul><li>权威服务器是否可达</li><li>父域委派是否指向活着的服务器</li><li>换了运营商、换了国家、换了搜索引擎爬虫，还能不能解析</li></ul>
<p>这三件事只有换观察者才能测。</p>
<div class="table-wrap"><table><thead><tr><th>观察者</th><th>结果</th><th>能证明什么</th></tr></thead><tbody><tr><td>本机 Chrome</td><td>200</td><td>本机线路上有一份答案</td></tr><tr><td>本机 <code>curl</code></td><td>200，322ms</td><td>同上，且走的是系统解析器</td></tr><tr><td><code>cloudflare-dns.com</code> DoH</td><td>A 两条：104.21.32.212 / 172.67.187.124</td><td>Cloudflare 内部能解析自己的 zone</td></tr><tr><td><code>dns.google</code> DoH</td><td>SERVFAIL，EDE 22</td><td>公网这条路断了</td></tr><tr><td><code>223.5.5.5</code>（阿里）</td><td>SERVFAIL</td><td>国内一条线路也断了</td></tr><tr><td><code>doh.pub</code>（腾讯）</td><td>SERVFAIL</td><td>再一条国内线路断了</td></tr></tbody></table></div>
<p>四家里只有一家有答案，而那一家的答案来自内部捷径。把它当「1/4 正常」是错的，正确读法是<strong>0/3 个外部观察者能解析</strong>。</p>
<h2 id="二-把链拆成四级-从最外面往里查"><a class="h-anchor" href="#二-把链拆成四级-从最外面往里查">#</a>二、把链拆成四级，从最外面往里查</h2>
<p>一个域名能不能打开，中间隔着四级，任何一级坏掉，症状都是「打不开」。混在一起查就会陷入「本机能开 / 别人不能开」的循环。这四级按从外到内的顺序：</p>
<ol><li><strong>注册局</strong>：<code>.cc</code> 的注册库里，这个域名的 NS 记录写了谁。这一级只有注册商能改。</li><li><strong>父域权威</strong>：注册局写的那些 NS，是不是真的在对外提供这个 zone。答得出 SOA 才算活着。</li><li><strong>子域委派</strong>：父域的 zone 里，<code>miu</code> 这条 NS 记录指向哪里。</li><li><strong>子域权威</strong>：被指向的那两台（本站是 <code>carlane</code> / <code>duke.ns.cloudflare.com</code>）能不能答出 A。</li></ol>
<p>第 4 级最容易查、最容易误判。我一开始就是从里往外查的：<code>dig miu.sryze.cc @carlane.ns.cloudflare.com</code> 答得好好的，于是认为 DNS 没问题。错在第 2 级——我在问一个<strong>根本没人能走到</strong>的服务器。</p>
<p>正确的顺序是从外往里，因为外层的错误会让内层的所有检查失去意义。</p>
<h3 id="第一级-注册局到底写了什么"><a class="h-anchor" href="#第一级-注册局到底写了什么">#</a>第一级：注册局到底写了什么</h3>
<p>RDAP 是唯一能读到注册局原始记录的地方，不要用 <code>whois</code> 的输出猜：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s https:<span class="tok-c">//rdap.verisign.com/cc/v1/domain/sryze.cc</span></code></pre></div>
<p>四条关键字段：</p>
<div class="table-wrap"><table><thead><tr><th>字段</th><th>值</th><th>说明</th></tr></thead><tbody><tr><td>注册商</td><td>Porkbun LLC</td><td>域名在这里，能改 NS 的只有它</td></tr><tr><td>到期</td><td>2028-02-16T08:00:12Z</td><td>离到期还有一年多，不是欠费暂停</td></tr><tr><td>status</td><td>client delete prohibited, client transfer prohibited</td><td>只有两个保护性锁，没有 hold / pendingDelete</td></tr><tr><td>注册局最后变更</td><td>2026-11-29T10:36:13Z</td><td>委派就是这一刻被改的</td></tr><tr><td>委派 NS</td><td>ns1/2/3.stackryze.com</td><td>三台，都不是 Cloudflare、不是 Porkbun</td></tr></tbody></table></div>
<p>「到期还有一年多」和「status 只有两个锁」这两条把三个常见假说直接排掉：域名没过期、没被注册商 hold、没进赎回期。</p>
<h3 id="第二级-这三台-ns-到底活不活"><a class="h-anchor" href="#第二级-这三台-ns-到底活不活">#</a>第二级：这三台 NS 到底活不活</h3>
<p>三台的 A 分别是 <code>165.227.92.220</code>（DigitalOcean）、<code>45.142.178.25</code>、<code>152.67.176.100</code>（Oracle Cloud）——三台不同机房，不像同一台机器的三个别名。</p>
<p>从我这台机器上问，三台都答：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ dig +short SOA sryze.cc @165.227.92.220
ns1.stackryze.com. hostmaster.sryze.cc. 2026112830 10800 3600 604800 3600

$ dig +short NS miu.sryze.cc @165.227.92.220
carlane.ns.cloudflare.com.
duke.ns.cloudflare.com.</code></pre></div>
<p>序列号 <code>2026112830</code>、刷新 10800、重试 3600、过期 604800、最小 TTL 3600，是一份格式完全正常、内容也完全正确的 zone。子域委派也对。</p>
<p>同一时刻 Google 的答案是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{<span class="tok-s">&quot;Status&quot;</span>:<span class="tok-n">2</span>,<span class="tok-s">&quot;Comment&quot;</span>:&quot;Name servers did not respond
 [<span class="tok-n">152.67.176.100</span>, <span class="tok-n">165.227.92.220</span>, <span class="tok-n">45.142.178.25</span>]&quot;,
 <span class="tok-s">&quot;extended_dns_errors&quot;</span>:[{<span class="tok-s">&quot;info_code&quot;</span>:<span class="tok-n">22</span>,
 <span class="tok-s">&quot;extra_text&quot;</span>:<span class="tok-s">&quot;At delegation sryze.cc for miu.sryze.cc/a&quot;</span>}]}</code></pre></div>
<p><code>Status: 2</code> 就是 SERVFAIL。<code>info_code: 22</code> 是 EDE 22（No Reachable Authority），<code>extra_text</code> 明确写了「在 sryze.cc 这一级委派上」。三台 IP 全列出来了，一台都没回。</p>
<p>同一个问题、同一个时刻、两份相反的答案，差别只在<strong>问的人从哪来</strong>。这就是「本机探针只代表一条线路」的具体含义：它不是「可能不准」，是「已经不准，而且不准的方向刚好让你误以为没事」。</p>
<h3 id="第三-四级-子域其实是对的"><a class="h-anchor" href="#第三-四级-子域其实是对的">#</a>第三、四级：子域其实是对的</h3>
<p><code>miu</code> 的子域委派和 A 都对，这也是为什么最初的排查会跑偏：</p>
<div class="table-wrap"><table><thead><tr><th>查询</th><th>答案</th></tr></thead><tbody><tr><td><code>miu.sryze.cc NS</code></td><td>carlane.ns.cloudflare.com / duke.ns.cloudflare.com</td></tr><tr><td><code>miu.sryze.cc A</code></td><td>104.21.32.212 / 172.67.187.124</td></tr><tr><td><code>miu.sryze.cc SOA</code></td><td>carlane.ns.cloudflare.com. dns.cloudflare.com. 2418944169 10000 2400 604800 1800</td></tr></tbody></table></div>
<p>从 Cloudflare 的解析器问，连 SOA 都给得出来。这份「全绿」是最坏的假象：它让排查停在「DNS 没问题」这一步，而真正坏的那一级在它上面。</p>
<h2 id="三-三个看着像原因-其实不是的东西"><a class="h-anchor" href="#三-三个看着像原因-其实不是的东西">#</a>三、三个看着像原因、其实不是的东西</h2>
<h3 id="servfail-不等于-dnssec-验不过"><a class="h-anchor" href="#servfail-不等于-dnssec-验不过">#</a>SERVFAIL 不等于 DNSSEC 验不过</h3>
<p>DNSSEC 验签失败在多数递归上也是 SERVFAIL，所以看到 SERVFAIL 就往 DNSSEC 查是很自然的联想。但这个域名<strong>没签</strong>：RDAP 里 <code>secureDNS.delegationSigned: false</code>，父域也没有 DS 记录。没有签名就没有验签失败。</p>
<p>区分方法：看 EDE 的 <code>info_code</code>。验签失败一般是 6（DNSSEC Bogus）或 9（DNSKEY Missing）；22 是「权威不可达」，和签名无关。</p>
<h3 id="nxdomain-是浏览器翻译的结果"><a class="h-anchor" href="#nxdomain-是浏览器翻译的结果">#</a>「NXDOMAIN」是浏览器翻译的结果</h3>
<p>报障的人看到的是 <code>DNS_PROBE_FINISHED_NXDOMAIN</code>，看起来像「域名不存在」。但解析器上游拿到的是 SERVFAIL，Chrome 在若干次重试后把它渲染成 NXDOMAIN 的文案。域名存在与否看 RDAP，不看浏览器那行字。</p>
<h3 id="过期-也排掉了"><a class="h-anchor" href="#过期-也排掉了">#</a>「过期」也排掉了</h3>
<p>到期 2028-02-16，还有一年多。这条本来是最好排除的，但它是最常被当成结论的——因为「域名过期」能解释一切，而且一旦信了就会去续费，不做任何验证。</p>
<h2 id="四-修法-注册局那一级只能从注册商改"><a class="h-anchor" href="#四-修法-注册局那一级只能从注册商改">#</a>四、修法：注册局那一级只能从注册商改</h2>
<p>这里有个容易被忽略的好消息：<strong>zone 没丢，只是委派指错了。</strong></p>
<p>我去问 Porkbun 自己的权威服务器（这就是把 NS 改回去之后会被指向的那一批）：</p>
<div class="table-wrap"><table><thead><tr><th>探测对象</th><th>地址</th><th>结果</th></tr></thead><tbody><tr><td>ns1.porkbun.com</td><td>54.190.240.24</td><td>权威答出 <code>sryze.cc</code> SOA，<code>miu.sryze.cc NS</code> 两条，A 两条</td></tr><tr><td>curitiba.ns.porkbun.com</td><td>173.245.58.37</td><td>同上</td></tr><tr><td>fortaleza.ns.porkbun.com</td><td>162.159.8.140</td><td>同上</td></tr></tbody></table></div>
<p>三台的答案里，<code>miu</code> 的委派和 A 都在。也就是说：<strong>把注册局的 NS 切回 Porkbun，子域立刻恢复，不需要重建任何记录，也不需要在 Cloudflare 建 apex zone。</strong></p>
<p>（这也是之前那次「路径 B：先建 apex zone 再改」为什么是多余的——apex 的 NS 从来不在 Cloudflare 手里，建了也不会有任何解析器来问它。）</p>
<p>修复动作按层级分：</p>
<div class="table-wrap"><table><thead><tr><th>层级</th><th>动作</th><th>谁能做</th></tr></thead><tbody><tr><td>注册局 NS</td><td>切回 Porkbun 默认 NS</td><td>只有 Porkbun（控制台或 API）</td></tr><tr><td>父域 NS 记录</td><td>stackryze 那三台不可达，改不了</td><td>无法从本站修</td></tr><tr><td>子域委派</td><td>已经正确，不动</td><td>—</td></tr><tr><td>子域权威</td><td>已经正确，不动</td><td>—</td></tr></tbody></table></div>
<p>保存后不是立刻生效。三层缓存叠加：注册局把 NS RRset 的 TTL 给的是 86400（一天），递归要等它过期；改之前那些解析器存过 SERVFAIL 的负缓存，也要等；浏览器自己还有一份。所以判断「改没改成功」不能用「现在我能不能打开」——那条判据会被自己的缓存骗。要用<strong>注册局记录的最后变更时间</strong>：它变了，才算真改了。</p>
<h2 id="五-把这件事做成一条命令"><a class="h-anchor" href="#五-把这件事做成一条命令">#</a>五、把这件事做成一条命令</h2>
<p>手动查四级的问题是：你会漏级，而且漏的那一级通常就是坏的那一级。所以我把这套判断写成了一个脚本 <code>scripts/check-dns-delegation.mjs</code>，退出码就是结论：</p>
<div class="table-wrap"><table><thead><tr><th>退出码</th><th>含义</th></tr></thead><tbody><tr><td>0</td><td>四级全通，公共解析器都给得出 A</td></tr><tr><td>1</td><td>父域权威不应答（lame delegation）</td></tr><tr><td>6</td><td>本机能解析，但四家公共解析器里少于四家有 A</td></tr></tbody></table></div>
<p>设计上踩过两个坑，都值得记：</p>
<p><strong>RDAP 只认注册域。</strong> 一开始脚本直接拿 <code>miu.sryze.cc</code> 去查 RDAP，<code>.cc</code> 的 RDAP 服务对子域返回 404，脚本把 404 读成「域名未注册」，输出一句「域名可能已过期」。这就是典型的「判据只等价于一个更弱的东西」：404 的可能原因有几十种，能被当成结论的只有注册域的那一条路。改成逐级回退（<code>miu.sryze.cc</code> → <code>sryze.cc</code>）之后才对。</p>
<p><strong>四家解析器要并行问，而且要在报告里直接给分数。</strong> 单条「SERVFAIL」看不出严重程度，<code>1/4 家有 A</code> 一眼就知道。脚本现在的输出是这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">公共解析器 A      1/4 家有 A　cloudflare=2 条  google=SERVFAIL  alidns=SERVFAIL  dnspod=SERVFAIL</code></pre></div>
<p>另外加了 <code>--watch</code>，因为「等生效」这件事没法靠人守着：注册局 TTL 一天，负缓存不定，肉眼盯一小时什么都看不出来。<code>--watch</code> 每几分钟重跑一次，一旦 4/4 就停。</p>
<h2 id="六-这条链上还有一个定时炸弹-证书"><a class="h-anchor" href="#六-这条链上还有一个定时炸弹-证书">#</a>六、这条链上还有一个定时炸弹：证书</h2>
<p>Cloudflare 给自定义域签的证书 <code>2027-01-29</code> 到期。自动续期需要在到期前几十天完成一次域名验证，验证本身要访问这个域名——委派坏着的时候，这一步必然失败。</p>
<p>也就是说这个故障有个延迟爆炸的形态：今天看起来只是「部分人打不开」，到 12 月底续期窗口打开、验证失败，到期当天所有人都会拿到证书错误。而那时候再修 DNS，还要额外等一次重签。</p>
<p>判断这件事不需要额外工具，看证书的 <code>notAfter</code> 就够了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">echo</span> | openssl s_client -connect miu.sryze.cc:<span class="tok-n">443</span> -servername miu.sryze.cc <span class="tok-n">2</span>&gt;/dev/null \
  | openssl x509 -noout -dates</code></pre></div>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令</th><th>期望</th></tr></thead><tbody><tr><td>注册局写了哪三台 NS</td><td><code>curl -s https://rdap.verisign.com/cc/v1/domain/sryze.cc</code></td><td>看 <code>nameservers</code> 与 <code>events</code> 里最后一条 <code>last changed</code></td></tr><tr><td>四家解析器几家有 A</td><td><code>node scripts/check-dns-delegation.mjs</code></td><td>退出码 0，输出 <code>4/4 家有 A</code></td></tr><tr><td>父域权威是否应答</td><td><code>dig +short SOA sryze.cc @&lt;其中一台NS的IP&gt;</code></td><td>有 SOA 才叫活着；超时就是 lame</td></tr><tr><td>子域委派是否正确</td><td><code>dig +short NS miu.sryze.cc @&lt;父域NS的IP&gt;</code></td><td>应该是 Cloudflare 那两台</td></tr><tr><td>改完是否真生效</td><td><code>node scripts/check-dns-delegation.mjs --watch</code></td><td>等 4/4；同时 RDAP 的 <code>last changed</code> 必须变</td></tr><tr><td>证书还剩多久</td><td>`openssl s_client ... \</td><td>openssl x509 -noout -dates`</td><td><code>notAfter</code> 早于下个季度就要先修 DNS</td></tr></tbody></table></div>
<p>最后一条判据是这篇里唯一我建议所有自建站的人都加进发版流程的：<strong>别用「我这儿能打开」验收域名。</strong> 用「四家里有几家能解析」。前者测的是你的网络，后者测的是互联网。</p>', '', 'teardown', '浏览器打得开、curl 也是 200，同一时刻 Google / 阿里 / 腾讯三家解析器全是 SERVFAIL，四家里只有 Cloudflare 一家能拿到 A —— 因为站点就托管在 Cloudflare，它的解析器走的是内部捷径。「我能打开」构不成证据。把链拆成注册局 / 父域权威 / 子域委派 / 子域权威四级逐层查，根因是注册局把 NS 改成了三台只有本机能问通的服务器。附 RDAP 读法、EDE 22 的含意、修法与「NS RRset TTL 一天」的等生效判据。',
        '', 0, 0, 0, 1, '2027-02-24 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '1.1.1.1 打得开，不代表站是活的：lame delegation 怎么把整站藏起来', content = '## 结论

站挂了，但只在别人那里挂。我这边浏览器打开 `https://miu.sryze.cc` 是 200，`curl` 也是 200，DevTools 里一切正常；同一时刻 Google 的解析器对这个域名返回 SERVFAIL，阿里 DNS 和腾讯 DNS 也是 SERVFAIL。四家公共解析器只有一家能拿到 A 记录，而那一家恰好是我托管站点的那一家。

原因写在注册局的委派记录里：`sryze.cc` 的 NS 被指向 `ns1/2/3.stackryze.com` 三台机器。这三台从我的网络能答出 SOA、能答出 `miu` 子域的 NS 委派、能答出 A 记录，唯独从 Google、阿里、腾讯的出口一个字节都收不到。父域的这一级断了，子域的委派再正确也传不出去。

判断这件事有一条硬判据，和 DNSSEC 无关，和 TTL 无关，和缓存也无关：**拿同一组问题去问四家公共解析器，数有几家给得出答案**。1 家不是「大部分正常」，1 家意味着除了自己几乎没人打得开。

这篇只有两件事：为什么「我能打开」构不成证据，以及怎么在五分钟内把这条链上的四级分开。

## 一、「我能打开」为什么不算证据

第一次看到告警时我的第一反应是查本站：Worker 版本、D1 连接、CSP、证书。全是绿的。第二反应是让报障的人清缓存——这一步错了两个小时。

真正的错误在于：**我用一个和被诊断对象同源的观察者去验证它。**

`miu.sryze.cc` 是 Cloudflare 上的一个 zone（Worker 自定义域挂在上面）。Cloudflare 的公共解析器 1.1.1.1 和 Cloudflare 的权威 DNS 在同一家公司内部，它查自家托管的 zone 时不必走公网那一圈：它知道这个 zone 就在自己机房里。于是父域委派断没断，对它没有影响。

这台机器的 ISP 解析器同理——它缓存着前几天委派还正确时的那条 A，TTL 300 秒一过本该重新问，但只要上游某一跳还能答，它就继续答。

所以「本机能打开」这件事，只证明**本机这条线路上有一份答案**。它不能证明：

- 权威服务器是否可达
- 父域委派是否指向活着的服务器
- 换了运营商、换了国家、换了搜索引擎爬虫，还能不能解析

这三件事只有换观察者才能测。

| 观察者 | 结果 | 能证明什么 |
|---|---|---|
| 本机 Chrome | 200 | 本机线路上有一份答案 |
| 本机 `curl` | 200，322ms | 同上，且走的是系统解析器 |
| `cloudflare-dns.com` DoH | A 两条：104.21.32.212 / 172.67.187.124 | Cloudflare 内部能解析自己的 zone |
| `dns.google` DoH | SERVFAIL，EDE 22 | 公网这条路断了 |
| `223.5.5.5`（阿里） | SERVFAIL | 国内一条线路也断了 |
| `doh.pub`（腾讯） | SERVFAIL | 再一条国内线路断了 |

四家里只有一家有答案，而那一家的答案来自内部捷径。把它当「1/4 正常」是错的，正确读法是**0/3 个外部观察者能解析**。

## 二、把链拆成四级，从最外面往里查

一个域名能不能打开，中间隔着四级，任何一级坏掉，症状都是「打不开」。混在一起查就会陷入「本机能开 / 别人不能开」的循环。这四级按从外到内的顺序：

1. **注册局**：`.cc` 的注册库里，这个域名的 NS 记录写了谁。这一级只有注册商能改。
2. **父域权威**：注册局写的那些 NS，是不是真的在对外提供这个 zone。答得出 SOA 才算活着。
3. **子域委派**：父域的 zone 里，`miu` 这条 NS 记录指向哪里。
4. **子域权威**：被指向的那两台（本站是 `carlane` / `duke.ns.cloudflare.com`）能不能答出 A。

第 4 级最容易查、最容易误判。我一开始就是从里往外查的：`dig miu.sryze.cc @carlane.ns.cloudflare.com` 答得好好的，于是认为 DNS 没问题。错在第 2 级——我在问一个**根本没人能走到**的服务器。

正确的顺序是从外往里，因为外层的错误会让内层的所有检查失去意义。

### 第一级：注册局到底写了什么

RDAP 是唯一能读到注册局原始记录的地方，不要用 `whois` 的输出猜：

```bash
curl -s https://rdap.verisign.com/cc/v1/domain/sryze.cc
```

四条关键字段：

| 字段 | 值 | 说明 |
|---|---|---|
| 注册商 | Porkbun LLC | 域名在这里，能改 NS 的只有它 |
| 到期 | 2028-02-16T08:00:12Z | 离到期还有一年多，不是欠费暂停 |
| status | client delete prohibited, client transfer prohibited | 只有两个保护性锁，没有 hold / pendingDelete |
| 注册局最后变更 | 2026-11-29T10:36:13Z | 委派就是这一刻被改的 |
| 委派 NS | ns1/2/3.stackryze.com | 三台，都不是 Cloudflare、不是 Porkbun |

「到期还有一年多」和「status 只有两个锁」这两条把三个常见假说直接排掉：域名没过期、没被注册商 hold、没进赎回期。

### 第二级：这三台 NS 到底活不活

三台的 A 分别是 `165.227.92.220`（DigitalOcean）、`45.142.178.25`、`152.67.176.100`（Oracle Cloud）——三台不同机房，不像同一台机器的三个别名。

从我这台机器上问，三台都答：

```text
$ dig +short SOA sryze.cc @165.227.92.220
ns1.stackryze.com. hostmaster.sryze.cc. 2026112830 10800 3600 604800 3600

$ dig +short NS miu.sryze.cc @165.227.92.220
carlane.ns.cloudflare.com.
duke.ns.cloudflare.com.
```

序列号 `2026112830`、刷新 10800、重试 3600、过期 604800、最小 TTL 3600，是一份格式完全正常、内容也完全正确的 zone。子域委派也对。

同一时刻 Google 的答案是这样的：

```json
{"Status":2,"Comment":"Name servers did not respond
 [152.67.176.100, 165.227.92.220, 45.142.178.25]",
 "extended_dns_errors":[{"info_code":22,
 "extra_text":"At delegation sryze.cc for miu.sryze.cc/a"}]}
```

`Status: 2` 就是 SERVFAIL。`info_code: 22` 是 EDE 22（No Reachable Authority），`extra_text` 明确写了「在 sryze.cc 这一级委派上」。三台 IP 全列出来了，一台都没回。

同一个问题、同一个时刻、两份相反的答案，差别只在**问的人从哪来**。这就是「本机探针只代表一条线路」的具体含义：它不是「可能不准」，是「已经不准，而且不准的方向刚好让你误以为没事」。

### 第三、四级：子域其实是对的

`miu` 的子域委派和 A 都对，这也是为什么最初的排查会跑偏：

| 查询 | 答案 |
|---|---|
| `miu.sryze.cc NS` | carlane.ns.cloudflare.com / duke.ns.cloudflare.com |
| `miu.sryze.cc A` | 104.21.32.212 / 172.67.187.124 |
| `miu.sryze.cc SOA` | carlane.ns.cloudflare.com. dns.cloudflare.com. 2418944169 10000 2400 604800 1800 |

从 Cloudflare 的解析器问，连 SOA 都给得出来。这份「全绿」是最坏的假象：它让排查停在「DNS 没问题」这一步，而真正坏的那一级在它上面。

## 三、三个看着像原因、其实不是的东西

### SERVFAIL 不等于 DNSSEC 验不过

DNSSEC 验签失败在多数递归上也是 SERVFAIL，所以看到 SERVFAIL 就往 DNSSEC 查是很自然的联想。但这个域名**没签**：RDAP 里 `secureDNS.delegationSigned: false`，父域也没有 DS 记录。没有签名就没有验签失败。

区分方法：看 EDE 的 `info_code`。验签失败一般是 6（DNSSEC Bogus）或 9（DNSKEY Missing）；22 是「权威不可达」，和签名无关。

### 「NXDOMAIN」是浏览器翻译的结果

报障的人看到的是 `DNS_PROBE_FINISHED_NXDOMAIN`，看起来像「域名不存在」。但解析器上游拿到的是 SERVFAIL，Chrome 在若干次重试后把它渲染成 NXDOMAIN 的文案。域名存在与否看 RDAP，不看浏览器那行字。

### 「过期」也排掉了

到期 2028-02-16，还有一年多。这条本来是最好排除的，但它是最常被当成结论的——因为「域名过期」能解释一切，而且一旦信了就会去续费，不做任何验证。

## 四、修法：注册局那一级只能从注册商改

这里有个容易被忽略的好消息：**zone 没丢，只是委派指错了。**

我去问 Porkbun 自己的权威服务器（这就是把 NS 改回去之后会被指向的那一批）：

| 探测对象 | 地址 | 结果 |
|---|---|---|
| ns1.porkbun.com | 54.190.240.24 | 权威答出 `sryze.cc` SOA，`miu.sryze.cc NS` 两条，A 两条 |
| curitiba.ns.porkbun.com | 173.245.58.37 | 同上 |
| fortaleza.ns.porkbun.com | 162.159.8.140 | 同上 |

三台的答案里，`miu` 的委派和 A 都在。也就是说：**把注册局的 NS 切回 Porkbun，子域立刻恢复，不需要重建任何记录，也不需要在 Cloudflare 建 apex zone。**

（这也是之前那次「路径 B：先建 apex zone 再改」为什么是多余的——apex 的 NS 从来不在 Cloudflare 手里，建了也不会有任何解析器来问它。）

修复动作按层级分：

| 层级 | 动作 | 谁能做 |
|---|---|---|
| 注册局 NS | 切回 Porkbun 默认 NS | 只有 Porkbun（控制台或 API） |
| 父域 NS 记录 | stackryze 那三台不可达，改不了 | 无法从本站修 |
| 子域委派 | 已经正确，不动 | — |
| 子域权威 | 已经正确，不动 | — |

保存后不是立刻生效。三层缓存叠加：注册局把 NS RRset 的 TTL 给的是 86400（一天），递归要等它过期；改之前那些解析器存过 SERVFAIL 的负缓存，也要等；浏览器自己还有一份。所以判断「改没改成功」不能用「现在我能不能打开」——那条判据会被自己的缓存骗。要用**注册局记录的最后变更时间**：它变了，才算真改了。

## 五、把这件事做成一条命令

手动查四级的问题是：你会漏级，而且漏的那一级通常就是坏的那一级。所以我把这套判断写成了一个脚本 `scripts/check-dns-delegation.mjs`，退出码就是结论：

| 退出码 | 含义 |
|---|---|
| 0 | 四级全通，公共解析器都给得出 A |
| 1 | 父域权威不应答（lame delegation） |
| 6 | 本机能解析，但四家公共解析器里少于四家有 A |

设计上踩过两个坑，都值得记：

**RDAP 只认注册域。** 一开始脚本直接拿 `miu.sryze.cc` 去查 RDAP，`.cc` 的 RDAP 服务对子域返回 404，脚本把 404 读成「域名未注册」，输出一句「域名可能已过期」。这就是典型的「判据只等价于一个更弱的东西」：404 的可能原因有几十种，能被当成结论的只有注册域的那一条路。改成逐级回退（`miu.sryze.cc` → `sryze.cc`）之后才对。

**四家解析器要并行问，而且要在报告里直接给分数。** 单条「SERVFAIL」看不出严重程度，`1/4 家有 A` 一眼就知道。脚本现在的输出是这样：

```text
公共解析器 A      1/4 家有 A　cloudflare=2 条  google=SERVFAIL  alidns=SERVFAIL  dnspod=SERVFAIL
```

另外加了 `--watch`，因为「等生效」这件事没法靠人守着：注册局 TTL 一天，负缓存不定，肉眼盯一小时什么都看不出来。`--watch` 每几分钟重跑一次，一旦 4/4 就停。

## 六、这条链上还有一个定时炸弹：证书

Cloudflare 给自定义域签的证书 `2027-01-29` 到期。自动续期需要在到期前几十天完成一次域名验证，验证本身要访问这个域名——委派坏着的时候，这一步必然失败。

也就是说这个故障有个延迟爆炸的形态：今天看起来只是「部分人打不开」，到 12 月底续期窗口打开、验证失败，到期当天所有人都会拿到证书错误。而那时候再修 DNS，还要额外等一次重签。

判断这件事不需要额外工具，看证书的 `notAfter` 就够了：

```bash
echo | openssl s_client -connect miu.sryze.cc:443 -servername miu.sryze.cc 2>/dev/null \
  | openssl x509 -noout -dates
```

## 怎么自己验一遍

| 要验的事 | 命令 | 期望 |
|---|---|---|
| 注册局写了哪三台 NS | `curl -s https://rdap.verisign.com/cc/v1/domain/sryze.cc` | 看 `nameservers` 与 `events` 里最后一条 `last changed` |
| 四家解析器几家有 A | `node scripts/check-dns-delegation.mjs` | 退出码 0，输出 `4/4 家有 A` |
| 父域权威是否应答 | `dig +short SOA sryze.cc @<其中一台NS的IP>` | 有 SOA 才叫活着；超时就是 lame |
| 子域委派是否正确 | `dig +short NS miu.sryze.cc @<父域NS的IP>` | 应该是 Cloudflare 那两台 |
| 改完是否真生效 | `node scripts/check-dns-delegation.mjs --watch` | 等 4/4；同时 RDAP 的 `last changed` 必须变 |
| 证书还剩多久 | `openssl s_client ... \| openssl x509 -noout -dates` | `notAfter` 早于下个季度就要先修 DNS |

最后一条判据是这篇里唯一我建议所有自建站的人都加进发版流程的：**别用「我这儿能打开」验收域名。** 用「四家里有几家能解析」。前者测的是你的网络，后者测的是互联网。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>站挂了，但只在别人那里挂。我这边浏览器打开 <code>https://miu.sryze.cc</code> 是 200，<code>curl</code> 也是 200，DevTools 里一切正常；同一时刻 Google 的解析器对这个域名返回 SERVFAIL，阿里 DNS 和腾讯 DNS 也是 SERVFAIL。四家公共解析器只有一家能拿到 A 记录，而那一家恰好是我托管站点的那一家。</p>
<p>原因写在注册局的委派记录里：<code>sryze.cc</code> 的 NS 被指向 <code>ns1/2/3.stackryze.com</code> 三台机器。这三台从我的网络能答出 SOA、能答出 <code>miu</code> 子域的 NS 委派、能答出 A 记录，唯独从 Google、阿里、腾讯的出口一个字节都收不到。父域的这一级断了，子域的委派再正确也传不出去。</p>
<p>判断这件事有一条硬判据，和 DNSSEC 无关，和 TTL 无关，和缓存也无关：<strong>拿同一组问题去问四家公共解析器，数有几家给得出答案</strong>。1 家不是「大部分正常」，1 家意味着除了自己几乎没人打得开。</p>
<p>这篇只有两件事：为什么「我能打开」构不成证据，以及怎么在五分钟内把这条链上的四级分开。</p>
<h2 id="一-我能打开-为什么不算证据"><a class="h-anchor" href="#一-我能打开-为什么不算证据">#</a>一、「我能打开」为什么不算证据</h2>
<p>第一次看到告警时我的第一反应是查本站：Worker 版本、D1 连接、CSP、证书。全是绿的。第二反应是让报障的人清缓存——这一步错了两个小时。</p>
<p>真正的错误在于：<strong>我用一个和被诊断对象同源的观察者去验证它。</strong></p>
<p><code>miu.sryze.cc</code> 是 Cloudflare 上的一个 zone（Worker 自定义域挂在上面）。Cloudflare 的公共解析器 1.1.1.1 和 Cloudflare 的权威 DNS 在同一家公司内部，它查自家托管的 zone 时不必走公网那一圈：它知道这个 zone 就在自己机房里。于是父域委派断没断，对它没有影响。</p>
<p>这台机器的 ISP 解析器同理——它缓存着前几天委派还正确时的那条 A，TTL 300 秒一过本该重新问，但只要上游某一跳还能答，它就继续答。</p>
<p>所以「本机能打开」这件事，只证明<strong>本机这条线路上有一份答案</strong>。它不能证明：</p>
<ul><li>权威服务器是否可达</li><li>父域委派是否指向活着的服务器</li><li>换了运营商、换了国家、换了搜索引擎爬虫，还能不能解析</li></ul>
<p>这三件事只有换观察者才能测。</p>
<div class="table-wrap"><table><thead><tr><th>观察者</th><th>结果</th><th>能证明什么</th></tr></thead><tbody><tr><td>本机 Chrome</td><td>200</td><td>本机线路上有一份答案</td></tr><tr><td>本机 <code>curl</code></td><td>200，322ms</td><td>同上，且走的是系统解析器</td></tr><tr><td><code>cloudflare-dns.com</code> DoH</td><td>A 两条：104.21.32.212 / 172.67.187.124</td><td>Cloudflare 内部能解析自己的 zone</td></tr><tr><td><code>dns.google</code> DoH</td><td>SERVFAIL，EDE 22</td><td>公网这条路断了</td></tr><tr><td><code>223.5.5.5</code>（阿里）</td><td>SERVFAIL</td><td>国内一条线路也断了</td></tr><tr><td><code>doh.pub</code>（腾讯）</td><td>SERVFAIL</td><td>再一条国内线路断了</td></tr></tbody></table></div>
<p>四家里只有一家有答案，而那一家的答案来自内部捷径。把它当「1/4 正常」是错的，正确读法是<strong>0/3 个外部观察者能解析</strong>。</p>
<h2 id="二-把链拆成四级-从最外面往里查"><a class="h-anchor" href="#二-把链拆成四级-从最外面往里查">#</a>二、把链拆成四级，从最外面往里查</h2>
<p>一个域名能不能打开，中间隔着四级，任何一级坏掉，症状都是「打不开」。混在一起查就会陷入「本机能开 / 别人不能开」的循环。这四级按从外到内的顺序：</p>
<ol><li><strong>注册局</strong>：<code>.cc</code> 的注册库里，这个域名的 NS 记录写了谁。这一级只有注册商能改。</li><li><strong>父域权威</strong>：注册局写的那些 NS，是不是真的在对外提供这个 zone。答得出 SOA 才算活着。</li><li><strong>子域委派</strong>：父域的 zone 里，<code>miu</code> 这条 NS 记录指向哪里。</li><li><strong>子域权威</strong>：被指向的那两台（本站是 <code>carlane</code> / <code>duke.ns.cloudflare.com</code>）能不能答出 A。</li></ol>
<p>第 4 级最容易查、最容易误判。我一开始就是从里往外查的：<code>dig miu.sryze.cc @carlane.ns.cloudflare.com</code> 答得好好的，于是认为 DNS 没问题。错在第 2 级——我在问一个<strong>根本没人能走到</strong>的服务器。</p>
<p>正确的顺序是从外往里，因为外层的错误会让内层的所有检查失去意义。</p>
<h3 id="第一级-注册局到底写了什么"><a class="h-anchor" href="#第一级-注册局到底写了什么">#</a>第一级：注册局到底写了什么</h3>
<p>RDAP 是唯一能读到注册局原始记录的地方，不要用 <code>whois</code> 的输出猜：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s https:<span class="tok-c">//rdap.verisign.com/cc/v1/domain/sryze.cc</span></code></pre></div>
<p>四条关键字段：</p>
<div class="table-wrap"><table><thead><tr><th>字段</th><th>值</th><th>说明</th></tr></thead><tbody><tr><td>注册商</td><td>Porkbun LLC</td><td>域名在这里，能改 NS 的只有它</td></tr><tr><td>到期</td><td>2028-02-16T08:00:12Z</td><td>离到期还有一年多，不是欠费暂停</td></tr><tr><td>status</td><td>client delete prohibited, client transfer prohibited</td><td>只有两个保护性锁，没有 hold / pendingDelete</td></tr><tr><td>注册局最后变更</td><td>2026-11-29T10:36:13Z</td><td>委派就是这一刻被改的</td></tr><tr><td>委派 NS</td><td>ns1/2/3.stackryze.com</td><td>三台，都不是 Cloudflare、不是 Porkbun</td></tr></tbody></table></div>
<p>「到期还有一年多」和「status 只有两个锁」这两条把三个常见假说直接排掉：域名没过期、没被注册商 hold、没进赎回期。</p>
<h3 id="第二级-这三台-ns-到底活不活"><a class="h-anchor" href="#第二级-这三台-ns-到底活不活">#</a>第二级：这三台 NS 到底活不活</h3>
<p>三台的 A 分别是 <code>165.227.92.220</code>（DigitalOcean）、<code>45.142.178.25</code>、<code>152.67.176.100</code>（Oracle Cloud）——三台不同机房，不像同一台机器的三个别名。</p>
<p>从我这台机器上问，三台都答：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ dig +short SOA sryze.cc @165.227.92.220
ns1.stackryze.com. hostmaster.sryze.cc. 2026112830 10800 3600 604800 3600

$ dig +short NS miu.sryze.cc @165.227.92.220
carlane.ns.cloudflare.com.
duke.ns.cloudflare.com.</code></pre></div>
<p>序列号 <code>2026112830</code>、刷新 10800、重试 3600、过期 604800、最小 TTL 3600，是一份格式完全正常、内容也完全正确的 zone。子域委派也对。</p>
<p>同一时刻 Google 的答案是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{<span class="tok-s">&quot;Status&quot;</span>:<span class="tok-n">2</span>,<span class="tok-s">&quot;Comment&quot;</span>:&quot;Name servers did not respond
 [<span class="tok-n">152.67.176.100</span>, <span class="tok-n">165.227.92.220</span>, <span class="tok-n">45.142.178.25</span>]&quot;,
 <span class="tok-s">&quot;extended_dns_errors&quot;</span>:[{<span class="tok-s">&quot;info_code&quot;</span>:<span class="tok-n">22</span>,
 <span class="tok-s">&quot;extra_text&quot;</span>:<span class="tok-s">&quot;At delegation sryze.cc for miu.sryze.cc/a&quot;</span>}]}</code></pre></div>
<p><code>Status: 2</code> 就是 SERVFAIL。<code>info_code: 22</code> 是 EDE 22（No Reachable Authority），<code>extra_text</code> 明确写了「在 sryze.cc 这一级委派上」。三台 IP 全列出来了，一台都没回。</p>
<p>同一个问题、同一个时刻、两份相反的答案，差别只在<strong>问的人从哪来</strong>。这就是「本机探针只代表一条线路」的具体含义：它不是「可能不准」，是「已经不准，而且不准的方向刚好让你误以为没事」。</p>
<h3 id="第三-四级-子域其实是对的"><a class="h-anchor" href="#第三-四级-子域其实是对的">#</a>第三、四级：子域其实是对的</h3>
<p><code>miu</code> 的子域委派和 A 都对，这也是为什么最初的排查会跑偏：</p>
<div class="table-wrap"><table><thead><tr><th>查询</th><th>答案</th></tr></thead><tbody><tr><td><code>miu.sryze.cc NS</code></td><td>carlane.ns.cloudflare.com / duke.ns.cloudflare.com</td></tr><tr><td><code>miu.sryze.cc A</code></td><td>104.21.32.212 / 172.67.187.124</td></tr><tr><td><code>miu.sryze.cc SOA</code></td><td>carlane.ns.cloudflare.com. dns.cloudflare.com. 2418944169 10000 2400 604800 1800</td></tr></tbody></table></div>
<p>从 Cloudflare 的解析器问，连 SOA 都给得出来。这份「全绿」是最坏的假象：它让排查停在「DNS 没问题」这一步，而真正坏的那一级在它上面。</p>
<h2 id="三-三个看着像原因-其实不是的东西"><a class="h-anchor" href="#三-三个看着像原因-其实不是的东西">#</a>三、三个看着像原因、其实不是的东西</h2>
<h3 id="servfail-不等于-dnssec-验不过"><a class="h-anchor" href="#servfail-不等于-dnssec-验不过">#</a>SERVFAIL 不等于 DNSSEC 验不过</h3>
<p>DNSSEC 验签失败在多数递归上也是 SERVFAIL，所以看到 SERVFAIL 就往 DNSSEC 查是很自然的联想。但这个域名<strong>没签</strong>：RDAP 里 <code>secureDNS.delegationSigned: false</code>，父域也没有 DS 记录。没有签名就没有验签失败。</p>
<p>区分方法：看 EDE 的 <code>info_code</code>。验签失败一般是 6（DNSSEC Bogus）或 9（DNSKEY Missing）；22 是「权威不可达」，和签名无关。</p>
<h3 id="nxdomain-是浏览器翻译的结果"><a class="h-anchor" href="#nxdomain-是浏览器翻译的结果">#</a>「NXDOMAIN」是浏览器翻译的结果</h3>
<p>报障的人看到的是 <code>DNS_PROBE_FINISHED_NXDOMAIN</code>，看起来像「域名不存在」。但解析器上游拿到的是 SERVFAIL，Chrome 在若干次重试后把它渲染成 NXDOMAIN 的文案。域名存在与否看 RDAP，不看浏览器那行字。</p>
<h3 id="过期-也排掉了"><a class="h-anchor" href="#过期-也排掉了">#</a>「过期」也排掉了</h3>
<p>到期 2028-02-16，还有一年多。这条本来是最好排除的，但它是最常被当成结论的——因为「域名过期」能解释一切，而且一旦信了就会去续费，不做任何验证。</p>
<h2 id="四-修法-注册局那一级只能从注册商改"><a class="h-anchor" href="#四-修法-注册局那一级只能从注册商改">#</a>四、修法：注册局那一级只能从注册商改</h2>
<p>这里有个容易被忽略的好消息：<strong>zone 没丢，只是委派指错了。</strong></p>
<p>我去问 Porkbun 自己的权威服务器（这就是把 NS 改回去之后会被指向的那一批）：</p>
<div class="table-wrap"><table><thead><tr><th>探测对象</th><th>地址</th><th>结果</th></tr></thead><tbody><tr><td>ns1.porkbun.com</td><td>54.190.240.24</td><td>权威答出 <code>sryze.cc</code> SOA，<code>miu.sryze.cc NS</code> 两条，A 两条</td></tr><tr><td>curitiba.ns.porkbun.com</td><td>173.245.58.37</td><td>同上</td></tr><tr><td>fortaleza.ns.porkbun.com</td><td>162.159.8.140</td><td>同上</td></tr></tbody></table></div>
<p>三台的答案里，<code>miu</code> 的委派和 A 都在。也就是说：<strong>把注册局的 NS 切回 Porkbun，子域立刻恢复，不需要重建任何记录，也不需要在 Cloudflare 建 apex zone。</strong></p>
<p>（这也是之前那次「路径 B：先建 apex zone 再改」为什么是多余的——apex 的 NS 从来不在 Cloudflare 手里，建了也不会有任何解析器来问它。）</p>
<p>修复动作按层级分：</p>
<div class="table-wrap"><table><thead><tr><th>层级</th><th>动作</th><th>谁能做</th></tr></thead><tbody><tr><td>注册局 NS</td><td>切回 Porkbun 默认 NS</td><td>只有 Porkbun（控制台或 API）</td></tr><tr><td>父域 NS 记录</td><td>stackryze 那三台不可达，改不了</td><td>无法从本站修</td></tr><tr><td>子域委派</td><td>已经正确，不动</td><td>—</td></tr><tr><td>子域权威</td><td>已经正确，不动</td><td>—</td></tr></tbody></table></div>
<p>保存后不是立刻生效。三层缓存叠加：注册局把 NS RRset 的 TTL 给的是 86400（一天），递归要等它过期；改之前那些解析器存过 SERVFAIL 的负缓存，也要等；浏览器自己还有一份。所以判断「改没改成功」不能用「现在我能不能打开」——那条判据会被自己的缓存骗。要用<strong>注册局记录的最后变更时间</strong>：它变了，才算真改了。</p>
<h2 id="五-把这件事做成一条命令"><a class="h-anchor" href="#五-把这件事做成一条命令">#</a>五、把这件事做成一条命令</h2>
<p>手动查四级的问题是：你会漏级，而且漏的那一级通常就是坏的那一级。所以我把这套判断写成了一个脚本 <code>scripts/check-dns-delegation.mjs</code>，退出码就是结论：</p>
<div class="table-wrap"><table><thead><tr><th>退出码</th><th>含义</th></tr></thead><tbody><tr><td>0</td><td>四级全通，公共解析器都给得出 A</td></tr><tr><td>1</td><td>父域权威不应答（lame delegation）</td></tr><tr><td>6</td><td>本机能解析，但四家公共解析器里少于四家有 A</td></tr></tbody></table></div>
<p>设计上踩过两个坑，都值得记：</p>
<p><strong>RDAP 只认注册域。</strong> 一开始脚本直接拿 <code>miu.sryze.cc</code> 去查 RDAP，<code>.cc</code> 的 RDAP 服务对子域返回 404，脚本把 404 读成「域名未注册」，输出一句「域名可能已过期」。这就是典型的「判据只等价于一个更弱的东西」：404 的可能原因有几十种，能被当成结论的只有注册域的那一条路。改成逐级回退（<code>miu.sryze.cc</code> → <code>sryze.cc</code>）之后才对。</p>
<p><strong>四家解析器要并行问，而且要在报告里直接给分数。</strong> 单条「SERVFAIL」看不出严重程度，<code>1/4 家有 A</code> 一眼就知道。脚本现在的输出是这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">公共解析器 A      1/4 家有 A　cloudflare=2 条  google=SERVFAIL  alidns=SERVFAIL  dnspod=SERVFAIL</code></pre></div>
<p>另外加了 <code>--watch</code>，因为「等生效」这件事没法靠人守着：注册局 TTL 一天，负缓存不定，肉眼盯一小时什么都看不出来。<code>--watch</code> 每几分钟重跑一次，一旦 4/4 就停。</p>
<h2 id="六-这条链上还有一个定时炸弹-证书"><a class="h-anchor" href="#六-这条链上还有一个定时炸弹-证书">#</a>六、这条链上还有一个定时炸弹：证书</h2>
<p>Cloudflare 给自定义域签的证书 <code>2027-01-29</code> 到期。自动续期需要在到期前几十天完成一次域名验证，验证本身要访问这个域名——委派坏着的时候，这一步必然失败。</p>
<p>也就是说这个故障有个延迟爆炸的形态：今天看起来只是「部分人打不开」，到 12 月底续期窗口打开、验证失败，到期当天所有人都会拿到证书错误。而那时候再修 DNS，还要额外等一次重签。</p>
<p>判断这件事不需要额外工具，看证书的 <code>notAfter</code> 就够了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">echo</span> | openssl s_client -connect miu.sryze.cc:<span class="tok-n">443</span> -servername miu.sryze.cc <span class="tok-n">2</span>&gt;/dev/null \
  | openssl x509 -noout -dates</code></pre></div>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令</th><th>期望</th></tr></thead><tbody><tr><td>注册局写了哪三台 NS</td><td><code>curl -s https://rdap.verisign.com/cc/v1/domain/sryze.cc</code></td><td>看 <code>nameservers</code> 与 <code>events</code> 里最后一条 <code>last changed</code></td></tr><tr><td>四家解析器几家有 A</td><td><code>node scripts/check-dns-delegation.mjs</code></td><td>退出码 0，输出 <code>4/4 家有 A</code></td></tr><tr><td>父域权威是否应答</td><td><code>dig +short SOA sryze.cc @&lt;其中一台NS的IP&gt;</code></td><td>有 SOA 才叫活着；超时就是 lame</td></tr><tr><td>子域委派是否正确</td><td><code>dig +short NS miu.sryze.cc @&lt;父域NS的IP&gt;</code></td><td>应该是 Cloudflare 那两台</td></tr><tr><td>改完是否真生效</td><td><code>node scripts/check-dns-delegation.mjs --watch</code></td><td>等 4/4；同时 RDAP 的 <code>last changed</code> 必须变</td></tr><tr><td>证书还剩多久</td><td>`openssl s_client ... \</td><td>openssl x509 -noout -dates`</td><td><code>notAfter</code> 早于下个季度就要先修 DNS</td></tr></tbody></table></div>
<p>最后一条判据是这篇里唯一我建议所有自建站的人都加进发版流程的：<strong>别用「我这儿能打开」验收域名。</strong> 用「四家里有几家能解析」。前者测的是你的网络，后者测的是互联网。</p>', cover_body = '',
                 summary = '浏览器打得开、curl 也是 200，同一时刻 Google / 阿里 / 腾讯三家解析器全是 SERVFAIL，四家里只有 Cloudflare 一家能拿到 A —— 因为站点就托管在 Cloudflare，它的解析器走的是内部捷径。「我能打开」构不成证据。把链拆成注册局 / 父域权威 / 子域委派 / 子域权威四级逐层查，根因是注册局把 NS 改成了三台只有本机能问通的服务器。附 RDAP 读法、EDE 22 的含意、修法与「NS RRset TTL 一天」的等生效判据。', category = 'teardown',
                 published_at = '2027-02-24 01:00:00', updated_at = datetime('now')
  WHERE slug = 'dns-delegation-blind';

INSERT INTO tags (name) VALUES ('dns') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'dns-delegation-blind' AND t.name = 'dns';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'dns-delegation-blind' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'dns-delegation-blind' AND t.name = 'debugging';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('details-default-open', 'CSS 关不掉 details 标签：手机侧栏默认收起，只能靠三行 JS', '## 结论

我想做的是「桌面展开、手机收起」。这件事在 CSS 里做不到——`<details>` 的开合状态只由 `open` 属性决定，而 CSS 没有「删属性」的能力。`::details-content` 是实验特性，`content-visibility` 管的是渲染不可见、不改开合状态，`display:none` 到正文上则会把内容一起藏掉。

所以只有一条路：模板里写 `<details open>`，然后用一段脚本在窄屏把 `open` 摘掉。三行就够：

```js
const foldEl = document.getElementById(''side-fold'');
if (foldEl) {
  const mq = matchMedia(''(max-width: 1079px)'');
  syncFold = () => { foldEl.open = !mq.matches; };
}
```

但「三行 JS」不是这件事的重点。重点是三个约束：为什么模板必须**带** `open` 而不是不带，为什么开合状态要读 `[open]` 属性而不是读高度，以及为什么断点必须和右侧栏下移用的是同一个数。

实测数据：390px 视口下，JS 开着时侧栏占 60px、页面总高 2511px；把 JS 关掉，`open` 回到模板里那个值，侧栏 710px、页面总高 3162px。差 651px，正好是三块内容（作者卡 / 标签 / 最近）加上折叠条之外的全部高度。

## 一、先确认 CSS 真的不行

这不是「CSS 不方便」，是「CSS 没有这个能力」。逐个排除：

| 方案 | 结果 |
|---|---|
| `details:not([open]) { display: none }` 加在 `<details>` 上 | 内容全没了。`display:none` 作用在 `details` 本身，连 `<summary>` 一起消失，等于整块删除 |
| 用 `::details-content` 控制 | 截至 2026 年仍是实验特性，Firefox 与 Safari 未跟进，且它管的是「内容是匿名盒」的渲染，不改开合语义 |
| `content-visibility: hidden` | 只是跳过渲染，内容仍在无障碍树里、`Ctrl+F` 仍能命中，读屏用户会读到一屏看不见的东西 |
| `details > :not(summary) { display: none }` | 缩略图/文本被藏了，但 `<details>` 仍然「开着」，`▾` 不会变成 `▸`，键盘焦点还能进到被藏的链接里 |

第四条最容易被当成答案：它看起来「视觉上收起了」。但它留下三种坏状态——焦点能进不可见区域、`open` 属性在手，任何读角标的逻辑都会判错、打印时内容消失却没有对应的打印规则。

真相很简单：**开合是 DOM 状态，不是样式状态。** CSS 能根据状态画不同的样子（`[open]` 选择器），但不能改状态本身。

## 二、模板必须带 `open`

这一点反直觉：既然手机要「收起」，为什么模板要写「展开」？

因为要照顾脚本没跑起来的那一半。脚本被拦的情况至少有四种，都真实发生过：CSP 配错把内联脚本挡掉、扩展拦了第三方脚本、网络中断只到 HTML、爬虫不执行 JS。

如果模板写成 `<details>`（不带 `open`），那么脚本没跑的时候，手机和桌面**都**是收起的——桌面用户会看到右边只剩一条 50px 的「站点信息」条，正文旁边一片空白，而且他没有任何理由怀疑这是脚本的锅。

如果模板写 `<details open>`，脚本没跑的时候退回的是**改版前的样子**：三块全部展开，长一点，但内容一个字不少。

所以判据不是「默认值该是收起还是展开」，而是「**脚本失效时，最坏的结果是哪一个**」。多滚 651px 是可用性问题，内容不见是内容问题。选前者。

```html
<aside class="home-side">
  <details class="side-fold" id="side-fold" open>
    <summary class="side-fold-bar">站点信息 <i>作者 · 标签 · 最近</i></summary>
    <div class="side-fold-body">
      <!-- 作者卡 / 标签云 / 最近更新 -->
    </div>
  </details>
</aside>
```

`<summary>` 里那行小字（`作者 · 标签 · 最近`）是收起后唯一的线索。没有它，收起状态就是一个写着「站点信息」的灰条，读者不知道里面有什么、也就不会点开。

## 三、断点必须和右侧栏下移共用同一个

本站的侧栏在 1080 以上是正文右边的 300px 列，1080 以下落到正文下方、并排两格。折叠的断点如果和它不一致，就会出现两种荒唐状态：

- 折叠断点写 768：769~1079 之间侧栏已经在正文下方，但仍然全部展开，读者要滚过三块内容才能看到下一页按钮
- 折叠断点写 1200：1080~1199 之间侧栏还在右边那一列里，却被收成一条 50px 的横条，右栏空出 300px

所以两边都用 `1079`。这个数字本身是「1080 减一」，来自容器宽度推导，不是拍出来的；换布局时两个地方要一起改。这条纪律后来写进了断言：侧栏折叠的 `matchMedia` 值和右栏下移的媒体查询必须是同一个数，改一个漏一个会红。

## 四、判据读 `[open]`，不读高度

改完要验证，最直觉的写法是量高度：

```js
// 别这么写
const h = document.querySelector(''.home-side'').getBoundingClientRect().height;
expect(h).toBeLessThan(100);
```

这条判据会在三种情况下给出错的绿灯：内容是空的时候高度本来就小；图片没加载完时高度是塌的；某个子元素 `position:absolute` 之后高度归零。它测的是「看上去矮」，不是「收起了」。

可靠的判据只有一个：

```js
expect(document.getElementById(''side-fold'').hasAttribute(''open'')).toBe(false);
```

`open` 是布尔属性，`el.open = false` 会把它删掉，`hasAttribute` 直接反映 DOM 状态，和布局、字体、图片加载都无关。

本站的折叠断言就是用这条判据做的，并且做了注入验证：

| 注入 | 期望 | 实际 |
|---|---|---|
| 注释掉 `syncFold()` 调用 | 「手机侧栏默认收起」红 | 红 |
| 把 `≤1079` 的 `display:none` 改成 `flex` | 「桌面侧栏不折叠」红 | 红 |
| 把 `foldEl.open = !mq.matches` 改成恒 `false` | 「桌面侧栏不折叠」红 | 红 |
| 断点改 1200（与右栏不一致） | 断点一致性断言红 | 红 |

第三条值得单独说：恒 `false` 在手机上是对的（收起），只有桌面能抓到它。所以一条「手机收起」的断言不够，必须配一条「桌面不收起」。**只测一侧的断言，等于只写了一半。**

## 五、桌面那一侧：`<summary>` 要藏起来

`<details>` 的 `<summary>` 是自带样式的，桌面如果不处理，会在作者卡上方多出一条 50px 的横条。做法是默认 `display:none`，只在窄屏打开：

```css
.side-fold-bar { display: none; list-style: none; }
.side-fold-bar::-webkit-details-marker { display: none; }

@media (max-width: 1079px) {
  .side-fold-bar {
    display: flex; align-items: center; justify-content: space-between;
    min-height: 50px; padding: 0 14px; margin-bottom: 10px;
    border: 1px solid var(--line); border-radius: 10px;
    background: var(--card); box-shadow: var(--shadow);
    font-size: 14px; font-weight: 700; cursor: pointer;
  }
  .side-fold-bar::after { content: "▾"; transition: transform 0.18s ease; }
  .side-fold[open] .side-fold-bar::after { transform: rotate(180deg); }
}
```

两个细节：

`list-style: none` 和 `::-webkit-details-marker` 要同时写。前者管现代浏览器，后者管老版 WebKit，只写一个会在某些 iOS 版本上多出一个小三角。

`cursor: pointer` 在 `<summary>` 上是必要的——桌面浏览器把它当普通文本，鼠标移上去没有手型，读者不会想到可以点。

`▾` 用 `::after` 生成而不是写进 HTML，是因为它纯装饰：`content` 里的字符不进无障碍树，读屏不会念「下三角」。旋转用 `transform` 而不是换字符，是为了让过渡能连起来。

## 六、开合状态还得跟窗口尺寸同步

只在小屏摘 `open` 是不够的。真机最常见的动作是「竖屏看一眼，转横屏接着看」——转过去宽度跨过 1079，`open` 却还停在摘掉的状态，于是桌面布局下侧栏被收成一条。反向同理：桌面缩窗口到手机宽度，三块内容全部摊开、把正文推得很远。

所以要监听：

```js
const mq = matchMedia(''(max-width: 1079px)'');
const syncFold = () => { foldEl.open = !mq.matches; };
syncFold();                                  // 首帧先对齐
if (mq.addEventListener) mq.addEventListener(''change'', syncFold);
```

`mq.addEventListener` 前的判断不是防守性编程，是 Safari 13 及更早只支持 `addListener` 的历史包袱。现在可以不加，但加了不会有副作用，成本一个字符。

`syncFold()` 在注册监听前先调一次是关键：`change` 只在**跨过**断点时触发，首帧不会触发。漏掉这一次，手机首屏会闪一下展开态再收起——因为它先按模板的 `open` 渲染，等脚本跑到这一行才收。

## 七、打印：别加第二段 `@media print`

侧栏在打印时本来就要消失，这条规则早在改版前就存在：

```css
@media print { .home-side { display: none !important; } }
```

改折叠时我一度想再加一段 `@media print { .side-fold-body { display: none } }`，理由是「折叠块在纸上也不该展开」。这是错的：`display:none` 已经作用在父级 `.home-side` 上，子元素根本不在渲染树里，再加一段是纯冗余，而且会让打印样式的层数从一段变成两段——下次谁要改打印，得先搞清楚这两段谁压谁。

本站有一条断言专门守这个：全站 `@media print` 段的数量。加第二段会红。

## 八、代价：一个 details 换来 651px

390px 视口下的实测：

| 状态 | `open` | 侧栏高度 | 页面总高 |
|---|---|---|---|
| JS 开 | false | 60px | 2511px |
| JS 关 | true | 710px | 3162px |

60px 里 50px 是折叠条本身，剩下 10px 是外边距。省下 651px，接近两屏。

代价有三个，都得认：

一是**多一次点击**。标签云和「最近更新」在手机上默认藏起来了。这两块在移动端的点击率本来就不高，但「最近更新」是回访读者最常用的入口，藏起来确实损失一点。

二是**多一段必须存在的脚本**。这段脚本是「桌面展开、手机收起」这个需求的唯一实现，删掉它功能就退回「全部展开」。

三是**`<details>` 的可访问性依赖浏览器实现**。`<summary>` 天然可聚焦、Enter/Space 可切换、屏读会念「已折叠/已展开」，这些都不用自己写。但反过来说，如果你的设计需要一个不能聚焦的标题栏，就得自己接管键盘事件——那时已经不该用 `<details>` 了。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| CSS 确实关不掉 | 在 DevTools 里给 `<details>` 加 `display:none` | 连 `<summary>` 一起消失，不是「收起」 |
| 模板带 `open` | `curl -s https://<你的站>/ \| grep -o ''<details[^>]*>''` | 看到 `class="side-fold" ... open` |
| 手机收起 | 390px 视口，控制台跑 `document.getElementById(''side-fold'').hasAttribute(''open'')` | `false`；侧栏高约 60px |
| 桌面不收起 | 1440px 视口重复上一条 | `true`；`<summary>` 计算值 `display: none` |
| 脚本失效的降级 | DevTools 里禁用 JS 再刷新（或 `curl` 后自己数三块内容） | 三块全展开，内容不缺 |
| 跨断点同步 | 从 390px 拖到 1440px | `open` 变 `true`，不需要刷新 |
| 打印不受影响 | 打印预览 | 侧栏整块消失，且 `@media print` 段没有变多 |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>我想做的是「桌面展开、手机收起」。这件事在 CSS 里做不到——<code>&lt;details&gt;</code> 的开合状态只由 <code>open</code> 属性决定，而 CSS 没有「删属性」的能力。<code>::details-content</code> 是实验特性，<code>content-visibility</code> 管的是渲染不可见、不改开合状态，<code>display:none</code> 到正文上则会把内容一起藏掉。</p>
<p>所以只有一条路：模板里写 <code>&lt;details open&gt;</code>，然后用一段脚本在窄屏把 <code>open</code> 摘掉。三行就够：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> foldEl = document.<span class="tok-f">getElementById</span>(<span class="tok-s">&#39;side-fold&#39;</span>);
<span class="tok-k">if</span> (foldEl) {
  <span class="tok-k">const</span> mq = <span class="tok-f">matchMedia</span>(<span class="tok-s">&#39;(max-width: 1079px)&#39;</span>);
  syncFold = () =&gt; { foldEl.open = !mq.matches; };
}</code></pre></div>
<p>但「三行 JS」不是这件事的重点。重点是三个约束：为什么模板必须<strong>带</strong> <code>open</code> 而不是不带，为什么开合状态要读 <code>[open]</code> 属性而不是读高度，以及为什么断点必须和右侧栏下移用的是同一个数。</p>
<p>实测数据：390px 视口下，JS 开着时侧栏占 60px、页面总高 2511px；把 JS 关掉，<code>open</code> 回到模板里那个值，侧栏 710px、页面总高 3162px。差 651px，正好是三块内容（作者卡 / 标签 / 最近）加上折叠条之外的全部高度。</p>
<h2 id="一-先确认-css-真的不行"><a class="h-anchor" href="#一-先确认-css-真的不行">#</a>一、先确认 CSS 真的不行</h2>
<p>这不是「CSS 不方便」，是「CSS 没有这个能力」。逐个排除：</p>
<div class="table-wrap"><table><thead><tr><th>方案</th><th>结果</th></tr></thead><tbody><tr><td><code>details:not([open]) { display: none }</code> 加在 <code>&lt;details&gt;</code> 上</td><td>内容全没了。<code>display:none</code> 作用在 <code>details</code> 本身，连 <code>&lt;summary&gt;</code> 一起消失，等于整块删除</td></tr><tr><td>用 <code>::details-content</code> 控制</td><td>截至 2026 年仍是实验特性，Firefox 与 Safari 未跟进，且它管的是「内容是匿名盒」的渲染，不改开合语义</td></tr><tr><td><code>content-visibility: hidden</code></td><td>只是跳过渲染，内容仍在无障碍树里、<code>Ctrl+F</code> 仍能命中，读屏用户会读到一屏看不见的东西</td></tr><tr><td><code>details &gt; :not(summary) { display: none }</code></td><td>缩略图/文本被藏了，但 <code>&lt;details&gt;</code> 仍然「开着」，<code>▾</code> 不会变成 <code>▸</code>，键盘焦点还能进到被藏的链接里</td></tr></tbody></table></div>
<p>第四条最容易被当成答案：它看起来「视觉上收起了」。但它留下三种坏状态——焦点能进不可见区域、<code>open</code> 属性在手，任何读角标的逻辑都会判错、打印时内容消失却没有对应的打印规则。</p>
<p>真相很简单：<strong>开合是 DOM 状态，不是样式状态。</strong> CSS 能根据状态画不同的样子（<code>[open]</code> 选择器），但不能改状态本身。</p>
<h2 id="二-模板必须带-open"><a class="h-anchor" href="#二-模板必须带-open">#</a>二、模板必须带 <code>open</code></h2>
<p>这一点反直觉：既然手机要「收起」，为什么模板要写「展开」？</p>
<p>因为要照顾脚本没跑起来的那一半。脚本被拦的情况至少有四种，都真实发生过：CSP 配错把内联脚本挡掉、扩展拦了第三方脚本、网络中断只到 HTML、爬虫不执行 JS。</p>
<p>如果模板写成 <code>&lt;details&gt;</code>（不带 <code>open</code>），那么脚本没跑的时候，手机和桌面<strong>都</strong>是收起的——桌面用户会看到右边只剩一条 50px 的「站点信息」条，正文旁边一片空白，而且他没有任何理由怀疑这是脚本的锅。</p>
<p>如果模板写 <code>&lt;details open&gt;</code>，脚本没跑的时候退回的是<strong>改版前的样子</strong>：三块全部展开，长一点，但内容一个字不少。</p>
<p>所以判据不是「默认值该是收起还是展开」，而是「<strong>脚本失效时，最坏的结果是哪一个</strong>」。多滚 651px 是可用性问题，内容不见是内容问题。选前者。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">html</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-html">&lt;aside class=<span class="tok-s">&quot;home-side&quot;</span>&gt;
  &lt;details class=<span class="tok-s">&quot;side-fold&quot;</span> id=<span class="tok-s">&quot;side-fold&quot;</span> open&gt;
    &lt;summary class=<span class="tok-s">&quot;side-fold-bar&quot;</span>&gt;站点信息 &lt;i&gt;作者 · 标签 · 最近&lt;/i&gt;&lt;/summary&gt;
    &lt;div class=<span class="tok-s">&quot;side-fold-body&quot;</span>&gt;
      &lt;!-- 作者卡 / 标签云 / 最近更新 --&gt;
    &lt;/div&gt;
  &lt;/details&gt;
&lt;/aside&gt;</code></pre></div>
<p><code>&lt;summary&gt;</code> 里那行小字（<code>作者 · 标签 · 最近</code>）是收起后唯一的线索。没有它，收起状态就是一个写着「站点信息」的灰条，读者不知道里面有什么、也就不会点开。</p>
<h2 id="三-断点必须和右侧栏下移共用同一个"><a class="h-anchor" href="#三-断点必须和右侧栏下移共用同一个">#</a>三、断点必须和右侧栏下移共用同一个</h2>
<p>本站的侧栏在 1080 以上是正文右边的 300px 列，1080 以下落到正文下方、并排两格。折叠的断点如果和它不一致，就会出现两种荒唐状态：</p>
<ul><li>折叠断点写 768：769~1079 之间侧栏已经在正文下方，但仍然全部展开，读者要滚过三块内容才能看到下一页按钮</li><li>折叠断点写 1200：1080~1199 之间侧栏还在右边那一列里，却被收成一条 50px 的横条，右栏空出 300px</li></ul>
<p>所以两边都用 <code>1079</code>。这个数字本身是「1080 减一」，来自容器宽度推导，不是拍出来的；换布局时两个地方要一起改。这条纪律后来写进了断言：侧栏折叠的 <code>matchMedia</code> 值和右栏下移的媒体查询必须是同一个数，改一个漏一个会红。</p>
<h2 id="四-判据读-open-不读高度"><a class="h-anchor" href="#四-判据读-open-不读高度">#</a>四、判据读 <code>[open]</code>，不读高度</h2>
<p>改完要验证，最直觉的写法是量高度：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 别这么写</span>
<span class="tok-k">const</span> h = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;.home-side&#39;</span>).<span class="tok-f">getBoundingClientRect</span>().height;
<span class="tok-f">expect</span>(h).<span class="tok-f">toBeLessThan</span>(<span class="tok-n">100</span>);</code></pre></div>
<p>这条判据会在三种情况下给出错的绿灯：内容是空的时候高度本来就小；图片没加载完时高度是塌的；某个子元素 <code>position:absolute</code> 之后高度归零。它测的是「看上去矮」，不是「收起了」。</p>
<p>可靠的判据只有一个：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">expect</span>(document.<span class="tok-f">getElementById</span>(<span class="tok-s">&#39;side-fold&#39;</span>).<span class="tok-f">hasAttribute</span>(<span class="tok-s">&#39;open&#39;</span>)).<span class="tok-f">toBe</span>(<span class="tok-k">false</span>);</code></pre></div>
<p><code>open</code> 是布尔属性，<code>el.open = false</code> 会把它删掉，<code>hasAttribute</code> 直接反映 DOM 状态，和布局、字体、图片加载都无关。</p>
<p>本站的折叠断言就是用这条判据做的，并且做了注入验证：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>期望</th><th>实际</th></tr></thead><tbody><tr><td>注释掉 <code>syncFold()</code> 调用</td><td>「手机侧栏默认收起」红</td><td>红</td></tr><tr><td>把 <code>≤1079</code> 的 <code>display:none</code> 改成 <code>flex</code></td><td>「桌面侧栏不折叠」红</td><td>红</td></tr><tr><td>把 <code>foldEl.open = !mq.matches</code> 改成恒 <code>false</code></td><td>「桌面侧栏不折叠」红</td><td>红</td></tr><tr><td>断点改 1200（与右栏不一致）</td><td>断点一致性断言红</td><td>红</td></tr></tbody></table></div>
<p>第三条值得单独说：恒 <code>false</code> 在手机上是对的（收起），只有桌面能抓到它。所以一条「手机收起」的断言不够，必须配一条「桌面不收起」。<strong>只测一侧的断言，等于只写了一半。</strong></p>
<h2 id="五-桌面那一侧-summary-要藏起来"><a class="h-anchor" href="#五-桌面那一侧-summary-要藏起来">#</a>五、桌面那一侧：<code>&lt;summary&gt;</code> 要藏起来</h2>
<p><code>&lt;details&gt;</code> 的 <code>&lt;summary&gt;</code> 是自带样式的，桌面如果不处理，会在作者卡上方多出一条 50px 的横条。做法是默认 <code>display:none</code>，只在窄屏打开：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.side-fold-bar { display: none; list-style: none; }
.side-fold-bar::-webkit-details-marker { display: none; }

@media (max-width: <span class="tok-n">1079px</span>) {
  .side-fold-bar {
    display: flex; align-items: center; justify-content: space-between;
    min-height: <span class="tok-n">50px</span>; padding: <span class="tok-n">0</span> <span class="tok-n">14px</span>; margin-bottom: <span class="tok-n">10px</span>;
    border: <span class="tok-n">1px</span> solid <span class="tok-f">var</span>(--line); border-radius: <span class="tok-n">10px</span>;
    background: <span class="tok-f">var</span>(--card); box-shadow: <span class="tok-f">var</span>(--shadow);
    font-size: <span class="tok-n">14px</span>; font-weight: <span class="tok-n">700</span>; cursor: pointer;
  }
  .side-fold-bar::after { content: <span class="tok-s">&quot;▾&quot;</span>; transition: transform <span class="tok-n">0.18s</span> ease; }
  .side-fold[open] .side-fold-bar::after { transform: <span class="tok-f">rotate</span>(<span class="tok-n">180deg</span>); }
}</code></pre></div>
<p>两个细节：</p>
<p><code>list-style: none</code> 和 <code>::-webkit-details-marker</code> 要同时写。前者管现代浏览器，后者管老版 WebKit，只写一个会在某些 iOS 版本上多出一个小三角。</p>
<p><code>cursor: pointer</code> 在 <code>&lt;summary&gt;</code> 上是必要的——桌面浏览器把它当普通文本，鼠标移上去没有手型，读者不会想到可以点。</p>
<p><code>▾</code> 用 <code>::after</code> 生成而不是写进 HTML，是因为它纯装饰：<code>content</code> 里的字符不进无障碍树，读屏不会念「下三角」。旋转用 <code>transform</code> 而不是换字符，是为了让过渡能连起来。</p>
<h2 id="六-开合状态还得跟窗口尺寸同步"><a class="h-anchor" href="#六-开合状态还得跟窗口尺寸同步">#</a>六、开合状态还得跟窗口尺寸同步</h2>
<p>只在小屏摘 <code>open</code> 是不够的。真机最常见的动作是「竖屏看一眼，转横屏接着看」——转过去宽度跨过 1079，<code>open</code> 却还停在摘掉的状态，于是桌面布局下侧栏被收成一条。反向同理：桌面缩窗口到手机宽度，三块内容全部摊开、把正文推得很远。</p>
<p>所以要监听：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> mq = <span class="tok-f">matchMedia</span>(<span class="tok-s">&#39;(max-width: 1079px)&#39;</span>);
<span class="tok-k">const</span> syncFold = () =&gt; { foldEl.open = !mq.matches; };
<span class="tok-f">syncFold</span>();                                  <span class="tok-c">// 首帧先对齐</span>
<span class="tok-k">if</span> (mq.addEventListener) mq.<span class="tok-f">addEventListener</span>(<span class="tok-s">&#39;change&#39;</span>, syncFold);</code></pre></div>
<p><code>mq.addEventListener</code> 前的判断不是防守性编程，是 Safari 13 及更早只支持 <code>addListener</code> 的历史包袱。现在可以不加，但加了不会有副作用，成本一个字符。</p>
<p><code>syncFold()</code> 在注册监听前先调一次是关键：<code>change</code> 只在<strong>跨过</strong>断点时触发，首帧不会触发。漏掉这一次，手机首屏会闪一下展开态再收起——因为它先按模板的 <code>open</code> 渲染，等脚本跑到这一行才收。</p>
<h2 id="七-打印-别加第二段-media-print"><a class="h-anchor" href="#七-打印-别加第二段-media-print">#</a>七、打印：别加第二段 <code>@media print</code></h2>
<p>侧栏在打印时本来就要消失，这条规则早在改版前就存在：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">@media print { .home-side { display: none !important; } }</code></pre></div>
<p>改折叠时我一度想再加一段 <code>@media print { .side-fold-body { display: none } }</code>，理由是「折叠块在纸上也不该展开」。这是错的：<code>display:none</code> 已经作用在父级 <code>.home-side</code> 上，子元素根本不在渲染树里，再加一段是纯冗余，而且会让打印样式的层数从一段变成两段——下次谁要改打印，得先搞清楚这两段谁压谁。</p>
<p>本站有一条断言专门守这个：全站 <code>@media print</code> 段的数量。加第二段会红。</p>
<h2 id="八-代价-一个-details-换来-651px"><a class="h-anchor" href="#八-代价-一个-details-换来-651px">#</a>八、代价：一个 details 换来 651px</h2>
<p>390px 视口下的实测：</p>
<div class="table-wrap"><table><thead><tr><th>状态</th><th><code>open</code></th><th>侧栏高度</th><th>页面总高</th></tr></thead><tbody><tr><td>JS 开</td><td>false</td><td>60px</td><td>2511px</td></tr><tr><td>JS 关</td><td>true</td><td>710px</td><td>3162px</td></tr></tbody></table></div>
<p>60px 里 50px 是折叠条本身，剩下 10px 是外边距。省下 651px，接近两屏。</p>
<p>代价有三个，都得认：</p>
<p>一是<strong>多一次点击</strong>。标签云和「最近更新」在手机上默认藏起来了。这两块在移动端的点击率本来就不高，但「最近更新」是回访读者最常用的入口，藏起来确实损失一点。</p>
<p>二是<strong>多一段必须存在的脚本</strong>。这段脚本是「桌面展开、手机收起」这个需求的唯一实现，删掉它功能就退回「全部展开」。</p>
<p>三是<strong><code>&lt;details&gt;</code> 的可访问性依赖浏览器实现</strong>。<code>&lt;summary&gt;</code> 天然可聚焦、Enter/Space 可切换、屏读会念「已折叠/已展开」，这些都不用自己写。但反过来说，如果你的设计需要一个不能聚焦的标题栏，就得自己接管键盘事件——那时已经不该用 <code>&lt;details&gt;</code> 了。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>怎么做</th><th>期望</th></tr></thead><tbody><tr><td>CSS 确实关不掉</td><td>在 DevTools 里给 <code>&lt;details&gt;</code> 加 <code>display:none</code></td><td>连 <code>&lt;summary&gt;</code> 一起消失，不是「收起」</td></tr><tr><td>模板带 <code>open</code></td><td>`curl -s <a href="https://&lt;你的站&gt;/" target="_blank" rel="noopener nofollow">https://&lt;你的站&gt;/</a> \</td><td>grep -o &#39;&lt;details[^&gt;]*&gt;&#39;`</td><td>看到 <code>class=&quot;side-fold&quot; ... open</code></td></tr><tr><td>手机收起</td><td>390px 视口，控制台跑 <code>document.getElementById(&#39;side-fold&#39;).hasAttribute(&#39;open&#39;)</code></td><td><code>false</code>；侧栏高约 60px</td></tr><tr><td>桌面不收起</td><td>1440px 视口重复上一条</td><td><code>true</code>；<code>&lt;summary&gt;</code> 计算值 <code>display: none</code></td></tr><tr><td>脚本失效的降级</td><td>DevTools 里禁用 JS 再刷新（或 <code>curl</code> 后自己数三块内容）</td><td>三块全展开，内容不缺</td></tr><tr><td>跨断点同步</td><td>从 390px 拖到 1440px</td><td><code>open</code> 变 <code>true</code>，不需要刷新</td></tr><tr><td>打印不受影响</td><td>打印预览</td><td>侧栏整块消失，且 <code>@media print</code> 段没有变多</td></tr></tbody></table></div>', '', 'tools', '「桌面展开、手机收起」在 CSS 里做不到：开合是 DOM 状态，`::details-content` 还是实验特性，`display:none` 会把内容一起删掉。模板必须写 `<details open>`（脚本被拦时退回展开，而不是让桌面只剩一条 50px 的灰条），再用 matchMedia 在 ≤1079 摘掉它。390px 实测：收起 60px / 页面 2511px，展开 710px / 3162px。判据读 `[open]` 属性，不读高度。',
        '', 0, 0, 0, 1, '2027-02-27 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = 'CSS 关不掉 details 标签：手机侧栏默认收起，只能靠三行 JS', content = '## 结论

我想做的是「桌面展开、手机收起」。这件事在 CSS 里做不到——`<details>` 的开合状态只由 `open` 属性决定，而 CSS 没有「删属性」的能力。`::details-content` 是实验特性，`content-visibility` 管的是渲染不可见、不改开合状态，`display:none` 到正文上则会把内容一起藏掉。

所以只有一条路：模板里写 `<details open>`，然后用一段脚本在窄屏把 `open` 摘掉。三行就够：

```js
const foldEl = document.getElementById(''side-fold'');
if (foldEl) {
  const mq = matchMedia(''(max-width: 1079px)'');
  syncFold = () => { foldEl.open = !mq.matches; };
}
```

但「三行 JS」不是这件事的重点。重点是三个约束：为什么模板必须**带** `open` 而不是不带，为什么开合状态要读 `[open]` 属性而不是读高度，以及为什么断点必须和右侧栏下移用的是同一个数。

实测数据：390px 视口下，JS 开着时侧栏占 60px、页面总高 2511px；把 JS 关掉，`open` 回到模板里那个值，侧栏 710px、页面总高 3162px。差 651px，正好是三块内容（作者卡 / 标签 / 最近）加上折叠条之外的全部高度。

## 一、先确认 CSS 真的不行

这不是「CSS 不方便」，是「CSS 没有这个能力」。逐个排除：

| 方案 | 结果 |
|---|---|
| `details:not([open]) { display: none }` 加在 `<details>` 上 | 内容全没了。`display:none` 作用在 `details` 本身，连 `<summary>` 一起消失，等于整块删除 |
| 用 `::details-content` 控制 | 截至 2026 年仍是实验特性，Firefox 与 Safari 未跟进，且它管的是「内容是匿名盒」的渲染，不改开合语义 |
| `content-visibility: hidden` | 只是跳过渲染，内容仍在无障碍树里、`Ctrl+F` 仍能命中，读屏用户会读到一屏看不见的东西 |
| `details > :not(summary) { display: none }` | 缩略图/文本被藏了，但 `<details>` 仍然「开着」，`▾` 不会变成 `▸`，键盘焦点还能进到被藏的链接里 |

第四条最容易被当成答案：它看起来「视觉上收起了」。但它留下三种坏状态——焦点能进不可见区域、`open` 属性在手，任何读角标的逻辑都会判错、打印时内容消失却没有对应的打印规则。

真相很简单：**开合是 DOM 状态，不是样式状态。** CSS 能根据状态画不同的样子（`[open]` 选择器），但不能改状态本身。

## 二、模板必须带 `open`

这一点反直觉：既然手机要「收起」，为什么模板要写「展开」？

因为要照顾脚本没跑起来的那一半。脚本被拦的情况至少有四种，都真实发生过：CSP 配错把内联脚本挡掉、扩展拦了第三方脚本、网络中断只到 HTML、爬虫不执行 JS。

如果模板写成 `<details>`（不带 `open`），那么脚本没跑的时候，手机和桌面**都**是收起的——桌面用户会看到右边只剩一条 50px 的「站点信息」条，正文旁边一片空白，而且他没有任何理由怀疑这是脚本的锅。

如果模板写 `<details open>`，脚本没跑的时候退回的是**改版前的样子**：三块全部展开，长一点，但内容一个字不少。

所以判据不是「默认值该是收起还是展开」，而是「**脚本失效时，最坏的结果是哪一个**」。多滚 651px 是可用性问题，内容不见是内容问题。选前者。

```html
<aside class="home-side">
  <details class="side-fold" id="side-fold" open>
    <summary class="side-fold-bar">站点信息 <i>作者 · 标签 · 最近</i></summary>
    <div class="side-fold-body">
      <!-- 作者卡 / 标签云 / 最近更新 -->
    </div>
  </details>
</aside>
```

`<summary>` 里那行小字（`作者 · 标签 · 最近`）是收起后唯一的线索。没有它，收起状态就是一个写着「站点信息」的灰条，读者不知道里面有什么、也就不会点开。

## 三、断点必须和右侧栏下移共用同一个

本站的侧栏在 1080 以上是正文右边的 300px 列，1080 以下落到正文下方、并排两格。折叠的断点如果和它不一致，就会出现两种荒唐状态：

- 折叠断点写 768：769~1079 之间侧栏已经在正文下方，但仍然全部展开，读者要滚过三块内容才能看到下一页按钮
- 折叠断点写 1200：1080~1199 之间侧栏还在右边那一列里，却被收成一条 50px 的横条，右栏空出 300px

所以两边都用 `1079`。这个数字本身是「1080 减一」，来自容器宽度推导，不是拍出来的；换布局时两个地方要一起改。这条纪律后来写进了断言：侧栏折叠的 `matchMedia` 值和右栏下移的媒体查询必须是同一个数，改一个漏一个会红。

## 四、判据读 `[open]`，不读高度

改完要验证，最直觉的写法是量高度：

```js
// 别这么写
const h = document.querySelector(''.home-side'').getBoundingClientRect().height;
expect(h).toBeLessThan(100);
```

这条判据会在三种情况下给出错的绿灯：内容是空的时候高度本来就小；图片没加载完时高度是塌的；某个子元素 `position:absolute` 之后高度归零。它测的是「看上去矮」，不是「收起了」。

可靠的判据只有一个：

```js
expect(document.getElementById(''side-fold'').hasAttribute(''open'')).toBe(false);
```

`open` 是布尔属性，`el.open = false` 会把它删掉，`hasAttribute` 直接反映 DOM 状态，和布局、字体、图片加载都无关。

本站的折叠断言就是用这条判据做的，并且做了注入验证：

| 注入 | 期望 | 实际 |
|---|---|---|
| 注释掉 `syncFold()` 调用 | 「手机侧栏默认收起」红 | 红 |
| 把 `≤1079` 的 `display:none` 改成 `flex` | 「桌面侧栏不折叠」红 | 红 |
| 把 `foldEl.open = !mq.matches` 改成恒 `false` | 「桌面侧栏不折叠」红 | 红 |
| 断点改 1200（与右栏不一致） | 断点一致性断言红 | 红 |

第三条值得单独说：恒 `false` 在手机上是对的（收起），只有桌面能抓到它。所以一条「手机收起」的断言不够，必须配一条「桌面不收起」。**只测一侧的断言，等于只写了一半。**

## 五、桌面那一侧：`<summary>` 要藏起来

`<details>` 的 `<summary>` 是自带样式的，桌面如果不处理，会在作者卡上方多出一条 50px 的横条。做法是默认 `display:none`，只在窄屏打开：

```css
.side-fold-bar { display: none; list-style: none; }
.side-fold-bar::-webkit-details-marker { display: none; }

@media (max-width: 1079px) {
  .side-fold-bar {
    display: flex; align-items: center; justify-content: space-between;
    min-height: 50px; padding: 0 14px; margin-bottom: 10px;
    border: 1px solid var(--line); border-radius: 10px;
    background: var(--card); box-shadow: var(--shadow);
    font-size: 14px; font-weight: 700; cursor: pointer;
  }
  .side-fold-bar::after { content: "▾"; transition: transform 0.18s ease; }
  .side-fold[open] .side-fold-bar::after { transform: rotate(180deg); }
}
```

两个细节：

`list-style: none` 和 `::-webkit-details-marker` 要同时写。前者管现代浏览器，后者管老版 WebKit，只写一个会在某些 iOS 版本上多出一个小三角。

`cursor: pointer` 在 `<summary>` 上是必要的——桌面浏览器把它当普通文本，鼠标移上去没有手型，读者不会想到可以点。

`▾` 用 `::after` 生成而不是写进 HTML，是因为它纯装饰：`content` 里的字符不进无障碍树，读屏不会念「下三角」。旋转用 `transform` 而不是换字符，是为了让过渡能连起来。

## 六、开合状态还得跟窗口尺寸同步

只在小屏摘 `open` 是不够的。真机最常见的动作是「竖屏看一眼，转横屏接着看」——转过去宽度跨过 1079，`open` 却还停在摘掉的状态，于是桌面布局下侧栏被收成一条。反向同理：桌面缩窗口到手机宽度，三块内容全部摊开、把正文推得很远。

所以要监听：

```js
const mq = matchMedia(''(max-width: 1079px)'');
const syncFold = () => { foldEl.open = !mq.matches; };
syncFold();                                  // 首帧先对齐
if (mq.addEventListener) mq.addEventListener(''change'', syncFold);
```

`mq.addEventListener` 前的判断不是防守性编程，是 Safari 13 及更早只支持 `addListener` 的历史包袱。现在可以不加，但加了不会有副作用，成本一个字符。

`syncFold()` 在注册监听前先调一次是关键：`change` 只在**跨过**断点时触发，首帧不会触发。漏掉这一次，手机首屏会闪一下展开态再收起——因为它先按模板的 `open` 渲染，等脚本跑到这一行才收。

## 七、打印：别加第二段 `@media print`

侧栏在打印时本来就要消失，这条规则早在改版前就存在：

```css
@media print { .home-side { display: none !important; } }
```

改折叠时我一度想再加一段 `@media print { .side-fold-body { display: none } }`，理由是「折叠块在纸上也不该展开」。这是错的：`display:none` 已经作用在父级 `.home-side` 上，子元素根本不在渲染树里，再加一段是纯冗余，而且会让打印样式的层数从一段变成两段——下次谁要改打印，得先搞清楚这两段谁压谁。

本站有一条断言专门守这个：全站 `@media print` 段的数量。加第二段会红。

## 八、代价：一个 details 换来 651px

390px 视口下的实测：

| 状态 | `open` | 侧栏高度 | 页面总高 |
|---|---|---|---|
| JS 开 | false | 60px | 2511px |
| JS 关 | true | 710px | 3162px |

60px 里 50px 是折叠条本身，剩下 10px 是外边距。省下 651px，接近两屏。

代价有三个，都得认：

一是**多一次点击**。标签云和「最近更新」在手机上默认藏起来了。这两块在移动端的点击率本来就不高，但「最近更新」是回访读者最常用的入口，藏起来确实损失一点。

二是**多一段必须存在的脚本**。这段脚本是「桌面展开、手机收起」这个需求的唯一实现，删掉它功能就退回「全部展开」。

三是**`<details>` 的可访问性依赖浏览器实现**。`<summary>` 天然可聚焦、Enter/Space 可切换、屏读会念「已折叠/已展开」，这些都不用自己写。但反过来说，如果你的设计需要一个不能聚焦的标题栏，就得自己接管键盘事件——那时已经不该用 `<details>` 了。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| CSS 确实关不掉 | 在 DevTools 里给 `<details>` 加 `display:none` | 连 `<summary>` 一起消失，不是「收起」 |
| 模板带 `open` | `curl -s https://<你的站>/ \| grep -o ''<details[^>]*>''` | 看到 `class="side-fold" ... open` |
| 手机收起 | 390px 视口，控制台跑 `document.getElementById(''side-fold'').hasAttribute(''open'')` | `false`；侧栏高约 60px |
| 桌面不收起 | 1440px 视口重复上一条 | `true`；`<summary>` 计算值 `display: none` |
| 脚本失效的降级 | DevTools 里禁用 JS 再刷新（或 `curl` 后自己数三块内容） | 三块全展开，内容不缺 |
| 跨断点同步 | 从 390px 拖到 1440px | `open` 变 `true`，不需要刷新 |
| 打印不受影响 | 打印预览 | 侧栏整块消失，且 `@media print` 段没有变多 |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>我想做的是「桌面展开、手机收起」。这件事在 CSS 里做不到——<code>&lt;details&gt;</code> 的开合状态只由 <code>open</code> 属性决定，而 CSS 没有「删属性」的能力。<code>::details-content</code> 是实验特性，<code>content-visibility</code> 管的是渲染不可见、不改开合状态，<code>display:none</code> 到正文上则会把内容一起藏掉。</p>
<p>所以只有一条路：模板里写 <code>&lt;details open&gt;</code>，然后用一段脚本在窄屏把 <code>open</code> 摘掉。三行就够：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> foldEl = document.<span class="tok-f">getElementById</span>(<span class="tok-s">&#39;side-fold&#39;</span>);
<span class="tok-k">if</span> (foldEl) {
  <span class="tok-k">const</span> mq = <span class="tok-f">matchMedia</span>(<span class="tok-s">&#39;(max-width: 1079px)&#39;</span>);
  syncFold = () =&gt; { foldEl.open = !mq.matches; };
}</code></pre></div>
<p>但「三行 JS」不是这件事的重点。重点是三个约束：为什么模板必须<strong>带</strong> <code>open</code> 而不是不带，为什么开合状态要读 <code>[open]</code> 属性而不是读高度，以及为什么断点必须和右侧栏下移用的是同一个数。</p>
<p>实测数据：390px 视口下，JS 开着时侧栏占 60px、页面总高 2511px；把 JS 关掉，<code>open</code> 回到模板里那个值，侧栏 710px、页面总高 3162px。差 651px，正好是三块内容（作者卡 / 标签 / 最近）加上折叠条之外的全部高度。</p>
<h2 id="一-先确认-css-真的不行"><a class="h-anchor" href="#一-先确认-css-真的不行">#</a>一、先确认 CSS 真的不行</h2>
<p>这不是「CSS 不方便」，是「CSS 没有这个能力」。逐个排除：</p>
<div class="table-wrap"><table><thead><tr><th>方案</th><th>结果</th></tr></thead><tbody><tr><td><code>details:not([open]) { display: none }</code> 加在 <code>&lt;details&gt;</code> 上</td><td>内容全没了。<code>display:none</code> 作用在 <code>details</code> 本身，连 <code>&lt;summary&gt;</code> 一起消失，等于整块删除</td></tr><tr><td>用 <code>::details-content</code> 控制</td><td>截至 2026 年仍是实验特性，Firefox 与 Safari 未跟进，且它管的是「内容是匿名盒」的渲染，不改开合语义</td></tr><tr><td><code>content-visibility: hidden</code></td><td>只是跳过渲染，内容仍在无障碍树里、<code>Ctrl+F</code> 仍能命中，读屏用户会读到一屏看不见的东西</td></tr><tr><td><code>details &gt; :not(summary) { display: none }</code></td><td>缩略图/文本被藏了，但 <code>&lt;details&gt;</code> 仍然「开着」，<code>▾</code> 不会变成 <code>▸</code>，键盘焦点还能进到被藏的链接里</td></tr></tbody></table></div>
<p>第四条最容易被当成答案：它看起来「视觉上收起了」。但它留下三种坏状态——焦点能进不可见区域、<code>open</code> 属性在手，任何读角标的逻辑都会判错、打印时内容消失却没有对应的打印规则。</p>
<p>真相很简单：<strong>开合是 DOM 状态，不是样式状态。</strong> CSS 能根据状态画不同的样子（<code>[open]</code> 选择器），但不能改状态本身。</p>
<h2 id="二-模板必须带-open"><a class="h-anchor" href="#二-模板必须带-open">#</a>二、模板必须带 <code>open</code></h2>
<p>这一点反直觉：既然手机要「收起」，为什么模板要写「展开」？</p>
<p>因为要照顾脚本没跑起来的那一半。脚本被拦的情况至少有四种，都真实发生过：CSP 配错把内联脚本挡掉、扩展拦了第三方脚本、网络中断只到 HTML、爬虫不执行 JS。</p>
<p>如果模板写成 <code>&lt;details&gt;</code>（不带 <code>open</code>），那么脚本没跑的时候，手机和桌面<strong>都</strong>是收起的——桌面用户会看到右边只剩一条 50px 的「站点信息」条，正文旁边一片空白，而且他没有任何理由怀疑这是脚本的锅。</p>
<p>如果模板写 <code>&lt;details open&gt;</code>，脚本没跑的时候退回的是<strong>改版前的样子</strong>：三块全部展开，长一点，但内容一个字不少。</p>
<p>所以判据不是「默认值该是收起还是展开」，而是「<strong>脚本失效时，最坏的结果是哪一个</strong>」。多滚 651px 是可用性问题，内容不见是内容问题。选前者。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">html</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-html">&lt;aside class=<span class="tok-s">&quot;home-side&quot;</span>&gt;
  &lt;details class=<span class="tok-s">&quot;side-fold&quot;</span> id=<span class="tok-s">&quot;side-fold&quot;</span> open&gt;
    &lt;summary class=<span class="tok-s">&quot;side-fold-bar&quot;</span>&gt;站点信息 &lt;i&gt;作者 · 标签 · 最近&lt;/i&gt;&lt;/summary&gt;
    &lt;div class=<span class="tok-s">&quot;side-fold-body&quot;</span>&gt;
      &lt;!-- 作者卡 / 标签云 / 最近更新 --&gt;
    &lt;/div&gt;
  &lt;/details&gt;
&lt;/aside&gt;</code></pre></div>
<p><code>&lt;summary&gt;</code> 里那行小字（<code>作者 · 标签 · 最近</code>）是收起后唯一的线索。没有它，收起状态就是一个写着「站点信息」的灰条，读者不知道里面有什么、也就不会点开。</p>
<h2 id="三-断点必须和右侧栏下移共用同一个"><a class="h-anchor" href="#三-断点必须和右侧栏下移共用同一个">#</a>三、断点必须和右侧栏下移共用同一个</h2>
<p>本站的侧栏在 1080 以上是正文右边的 300px 列，1080 以下落到正文下方、并排两格。折叠的断点如果和它不一致，就会出现两种荒唐状态：</p>
<ul><li>折叠断点写 768：769~1079 之间侧栏已经在正文下方，但仍然全部展开，读者要滚过三块内容才能看到下一页按钮</li><li>折叠断点写 1200：1080~1199 之间侧栏还在右边那一列里，却被收成一条 50px 的横条，右栏空出 300px</li></ul>
<p>所以两边都用 <code>1079</code>。这个数字本身是「1080 减一」，来自容器宽度推导，不是拍出来的；换布局时两个地方要一起改。这条纪律后来写进了断言：侧栏折叠的 <code>matchMedia</code> 值和右栏下移的媒体查询必须是同一个数，改一个漏一个会红。</p>
<h2 id="四-判据读-open-不读高度"><a class="h-anchor" href="#四-判据读-open-不读高度">#</a>四、判据读 <code>[open]</code>，不读高度</h2>
<p>改完要验证，最直觉的写法是量高度：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 别这么写</span>
<span class="tok-k">const</span> h = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;.home-side&#39;</span>).<span class="tok-f">getBoundingClientRect</span>().height;
<span class="tok-f">expect</span>(h).<span class="tok-f">toBeLessThan</span>(<span class="tok-n">100</span>);</code></pre></div>
<p>这条判据会在三种情况下给出错的绿灯：内容是空的时候高度本来就小；图片没加载完时高度是塌的；某个子元素 <code>position:absolute</code> 之后高度归零。它测的是「看上去矮」，不是「收起了」。</p>
<p>可靠的判据只有一个：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">expect</span>(document.<span class="tok-f">getElementById</span>(<span class="tok-s">&#39;side-fold&#39;</span>).<span class="tok-f">hasAttribute</span>(<span class="tok-s">&#39;open&#39;</span>)).<span class="tok-f">toBe</span>(<span class="tok-k">false</span>);</code></pre></div>
<p><code>open</code> 是布尔属性，<code>el.open = false</code> 会把它删掉，<code>hasAttribute</code> 直接反映 DOM 状态，和布局、字体、图片加载都无关。</p>
<p>本站的折叠断言就是用这条判据做的，并且做了注入验证：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>期望</th><th>实际</th></tr></thead><tbody><tr><td>注释掉 <code>syncFold()</code> 调用</td><td>「手机侧栏默认收起」红</td><td>红</td></tr><tr><td>把 <code>≤1079</code> 的 <code>display:none</code> 改成 <code>flex</code></td><td>「桌面侧栏不折叠」红</td><td>红</td></tr><tr><td>把 <code>foldEl.open = !mq.matches</code> 改成恒 <code>false</code></td><td>「桌面侧栏不折叠」红</td><td>红</td></tr><tr><td>断点改 1200（与右栏不一致）</td><td>断点一致性断言红</td><td>红</td></tr></tbody></table></div>
<p>第三条值得单独说：恒 <code>false</code> 在手机上是对的（收起），只有桌面能抓到它。所以一条「手机收起」的断言不够，必须配一条「桌面不收起」。<strong>只测一侧的断言，等于只写了一半。</strong></p>
<h2 id="五-桌面那一侧-summary-要藏起来"><a class="h-anchor" href="#五-桌面那一侧-summary-要藏起来">#</a>五、桌面那一侧：<code>&lt;summary&gt;</code> 要藏起来</h2>
<p><code>&lt;details&gt;</code> 的 <code>&lt;summary&gt;</code> 是自带样式的，桌面如果不处理，会在作者卡上方多出一条 50px 的横条。做法是默认 <code>display:none</code>，只在窄屏打开：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.side-fold-bar { display: none; list-style: none; }
.side-fold-bar::-webkit-details-marker { display: none; }

@media (max-width: <span class="tok-n">1079px</span>) {
  .side-fold-bar {
    display: flex; align-items: center; justify-content: space-between;
    min-height: <span class="tok-n">50px</span>; padding: <span class="tok-n">0</span> <span class="tok-n">14px</span>; margin-bottom: <span class="tok-n">10px</span>;
    border: <span class="tok-n">1px</span> solid <span class="tok-f">var</span>(--line); border-radius: <span class="tok-n">10px</span>;
    background: <span class="tok-f">var</span>(--card); box-shadow: <span class="tok-f">var</span>(--shadow);
    font-size: <span class="tok-n">14px</span>; font-weight: <span class="tok-n">700</span>; cursor: pointer;
  }
  .side-fold-bar::after { content: <span class="tok-s">&quot;▾&quot;</span>; transition: transform <span class="tok-n">0.18s</span> ease; }
  .side-fold[open] .side-fold-bar::after { transform: <span class="tok-f">rotate</span>(<span class="tok-n">180deg</span>); }
}</code></pre></div>
<p>两个细节：</p>
<p><code>list-style: none</code> 和 <code>::-webkit-details-marker</code> 要同时写。前者管现代浏览器，后者管老版 WebKit，只写一个会在某些 iOS 版本上多出一个小三角。</p>
<p><code>cursor: pointer</code> 在 <code>&lt;summary&gt;</code> 上是必要的——桌面浏览器把它当普通文本，鼠标移上去没有手型，读者不会想到可以点。</p>
<p><code>▾</code> 用 <code>::after</code> 生成而不是写进 HTML，是因为它纯装饰：<code>content</code> 里的字符不进无障碍树，读屏不会念「下三角」。旋转用 <code>transform</code> 而不是换字符，是为了让过渡能连起来。</p>
<h2 id="六-开合状态还得跟窗口尺寸同步"><a class="h-anchor" href="#六-开合状态还得跟窗口尺寸同步">#</a>六、开合状态还得跟窗口尺寸同步</h2>
<p>只在小屏摘 <code>open</code> 是不够的。真机最常见的动作是「竖屏看一眼，转横屏接着看」——转过去宽度跨过 1079，<code>open</code> 却还停在摘掉的状态，于是桌面布局下侧栏被收成一条。反向同理：桌面缩窗口到手机宽度，三块内容全部摊开、把正文推得很远。</p>
<p>所以要监听：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> mq = <span class="tok-f">matchMedia</span>(<span class="tok-s">&#39;(max-width: 1079px)&#39;</span>);
<span class="tok-k">const</span> syncFold = () =&gt; { foldEl.open = !mq.matches; };
<span class="tok-f">syncFold</span>();                                  <span class="tok-c">// 首帧先对齐</span>
<span class="tok-k">if</span> (mq.addEventListener) mq.<span class="tok-f">addEventListener</span>(<span class="tok-s">&#39;change&#39;</span>, syncFold);</code></pre></div>
<p><code>mq.addEventListener</code> 前的判断不是防守性编程，是 Safari 13 及更早只支持 <code>addListener</code> 的历史包袱。现在可以不加，但加了不会有副作用，成本一个字符。</p>
<p><code>syncFold()</code> 在注册监听前先调一次是关键：<code>change</code> 只在<strong>跨过</strong>断点时触发，首帧不会触发。漏掉这一次，手机首屏会闪一下展开态再收起——因为它先按模板的 <code>open</code> 渲染，等脚本跑到这一行才收。</p>
<h2 id="七-打印-别加第二段-media-print"><a class="h-anchor" href="#七-打印-别加第二段-media-print">#</a>七、打印：别加第二段 <code>@media print</code></h2>
<p>侧栏在打印时本来就要消失，这条规则早在改版前就存在：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">@media print { .home-side { display: none !important; } }</code></pre></div>
<p>改折叠时我一度想再加一段 <code>@media print { .side-fold-body { display: none } }</code>，理由是「折叠块在纸上也不该展开」。这是错的：<code>display:none</code> 已经作用在父级 <code>.home-side</code> 上，子元素根本不在渲染树里，再加一段是纯冗余，而且会让打印样式的层数从一段变成两段——下次谁要改打印，得先搞清楚这两段谁压谁。</p>
<p>本站有一条断言专门守这个：全站 <code>@media print</code> 段的数量。加第二段会红。</p>
<h2 id="八-代价-一个-details-换来-651px"><a class="h-anchor" href="#八-代价-一个-details-换来-651px">#</a>八、代价：一个 details 换来 651px</h2>
<p>390px 视口下的实测：</p>
<div class="table-wrap"><table><thead><tr><th>状态</th><th><code>open</code></th><th>侧栏高度</th><th>页面总高</th></tr></thead><tbody><tr><td>JS 开</td><td>false</td><td>60px</td><td>2511px</td></tr><tr><td>JS 关</td><td>true</td><td>710px</td><td>3162px</td></tr></tbody></table></div>
<p>60px 里 50px 是折叠条本身，剩下 10px 是外边距。省下 651px，接近两屏。</p>
<p>代价有三个，都得认：</p>
<p>一是<strong>多一次点击</strong>。标签云和「最近更新」在手机上默认藏起来了。这两块在移动端的点击率本来就不高，但「最近更新」是回访读者最常用的入口，藏起来确实损失一点。</p>
<p>二是<strong>多一段必须存在的脚本</strong>。这段脚本是「桌面展开、手机收起」这个需求的唯一实现，删掉它功能就退回「全部展开」。</p>
<p>三是<strong><code>&lt;details&gt;</code> 的可访问性依赖浏览器实现</strong>。<code>&lt;summary&gt;</code> 天然可聚焦、Enter/Space 可切换、屏读会念「已折叠/已展开」，这些都不用自己写。但反过来说，如果你的设计需要一个不能聚焦的标题栏，就得自己接管键盘事件——那时已经不该用 <code>&lt;details&gt;</code> 了。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>怎么做</th><th>期望</th></tr></thead><tbody><tr><td>CSS 确实关不掉</td><td>在 DevTools 里给 <code>&lt;details&gt;</code> 加 <code>display:none</code></td><td>连 <code>&lt;summary&gt;</code> 一起消失，不是「收起」</td></tr><tr><td>模板带 <code>open</code></td><td>`curl -s <a href="https://&lt;你的站&gt;/" target="_blank" rel="noopener nofollow">https://&lt;你的站&gt;/</a> \</td><td>grep -o &#39;&lt;details[^&gt;]*&gt;&#39;`</td><td>看到 <code>class=&quot;side-fold&quot; ... open</code></td></tr><tr><td>手机收起</td><td>390px 视口，控制台跑 <code>document.getElementById(&#39;side-fold&#39;).hasAttribute(&#39;open&#39;)</code></td><td><code>false</code>；侧栏高约 60px</td></tr><tr><td>桌面不收起</td><td>1440px 视口重复上一条</td><td><code>true</code>；<code>&lt;summary&gt;</code> 计算值 <code>display: none</code></td></tr><tr><td>脚本失效的降级</td><td>DevTools 里禁用 JS 再刷新（或 <code>curl</code> 后自己数三块内容）</td><td>三块全展开，内容不缺</td></tr><tr><td>跨断点同步</td><td>从 390px 拖到 1440px</td><td><code>open</code> 变 <code>true</code>，不需要刷新</td></tr><tr><td>打印不受影响</td><td>打印预览</td><td>侧栏整块消失，且 <code>@media print</code> 段没有变多</td></tr></tbody></table></div>', cover_body = '',
                 summary = '「桌面展开、手机收起」在 CSS 里做不到：开合是 DOM 状态，`::details-content` 还是实验特性，`display:none` 会把内容一起删掉。模板必须写 `<details open>`（脚本被拦时退回展开，而不是让桌面只剩一条 50px 的灰条），再用 matchMedia 在 ≤1079 摘掉它。390px 实测：收起 60px / 页面 2511px，展开 710px / 3162px。判据读 `[open]` 属性，不读高度。', category = 'tools',
                 published_at = '2027-02-27 01:00:00', updated_at = datetime('now')
  WHERE slug = 'details-default-open';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'details-default-open' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('javascript') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'details-default-open' AND t.name = 'javascript';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('theme-token-fallback', 'var(--brand) 在六套主题里整条声明作废：CSS 变量的失配比报错更难查', '## 结论

本站有八套主题。其中七套是独立文件，一套（paper）是内联的裸 `:root`。`--brand` 这个颜色只在两套里定义：`edge`（`#f6821f`）和 `editorial`（`#C6A77A`）。

我给首页横幅写了一条 `background: var(--brand);`。在 edge 和 editorial 上正常，在其余六套上**横幅整块背景消失**，而且不报错、DevTools 里那条声明显示为无效、控制台一个字都不打。

原因不是「变量是空的」这么简单。CSS 变量未定义时，声明在**计算值阶段**（computed-value time）被判定为无效，整条声明被丢弃，而不是把那个颜色当成透明。所以 `background: var(--brand);` 在 paper 上等于「这条 `background` 没写过」，元素退回透明，露出底下的页面底色。

修法是把降级写在变量里：

```css
background: var(--brand, var(--accent));
```

八处用法现在全部是这个形状。这篇文章讲三件事：为什么变量失配的破坏力是「整条声明」而不是「一个值」，为什么「把强调色当填充色」在深色态会翻车，以及一个可选 token 该用什么方式被断言守住。

## 一、CSS 变量失效的真实范围

先说清机制，因为「变量没定义就当作没写」和「变量没定义就当作空串」是两种完全不同的后果，很多排查卡在这里。

CSS 自定义属性参与替换的时机是**计算值阶段**，不是解析阶段。浏览器解析 `background: var(--brand);` 时语法完全合法，这条声明会被保留；等到算计算值，发现 `--brand` 在元素上取不到值，于是整条声明的值变成 *invalid at computed-value time*。

这一步的后果取决于属性类型：

| 属性 | 变量未定义时 |
|---|---|
| `background`（简写） | 整条声明被丢弃，退到继承值或初始值（透明） |
| `background-color` | 同上，退到透明 |
| `color` | 丢弃后**继承父级颜色**，看起来「正常」但颜色不对 |
| `border`（简写） | 整条丢弃，连 1px 的宽度和实线样式一起没有 |
| `transform` | 丢弃，元素不位移 |
| 自定义属性自身 | 值变成「保证无效」（guaranteed-invalid），传到子元素继续无效 |

注意 `color` 那一行：它在六套主题上的表现是「文字颜色变成了父级的颜色」，而不是「字看不见」。这是最坏的一种——看起来没坏，只是不太对，你不会去查。

`border` 那一行是本站在改版时真的踩过的：`border: 1px solid var(--brand);` 在 paper 上边框整条消失（不是变成黑色细线），卡片看起来「没有边框」，而同一份 CSS 在 edge 上有边框。当时以为是某个媒体查询覆盖掉了。

所以变量失配的三个特征：**不报错、不警告、不同属性坏得不一样。**

## 二、为什么会写成裸 `var(--brand)`

因为写的时候只在自己常用的那套主题上看。这是这类 bug 的标准成因，跟水平无关。

我的默认主题是 paper，而 `--brand` 是后来为横幅配色加的两个**可选** token 之一（另一个是 `--on-brand`，管填充上的文字色）。加到 edge 和 editorial 是因为这两套的强调色做填充时视觉代价太大：

- edge 的 `--accent` 是终端绿，拿它铺一整块横幅像告警条
- editorial 的 `--accent` 是深蓝，铺整块横幅像打印灰

于是给它们各配了一个「填充专用色」：edge 用 `#f6821f`，editorial 用 `#C6A77A`。其余六套没有这一层，直接用 `--accent` 当填充就够好看——问题在于「直接用」这句话在代码里被写成了 `var(--brand)`。

**可选 token 和必需 token 在语法上没有任何区别。** 这就是坑：`--accent` 是八套都必有的（契约里锁着），`--brand` 只有两套有，但两者写进 `var()` 长得一模一样，编辑器不会提醒，CSS 也不会。

正确的写法是把降级链写进调用处：

```css
/* 有 brand 用 brand，没有就退到 accent —— 八套主题都成立 */
background: var(--brand, var(--accent));
```

`var()` 的第二个参数是 fallback，只在第一个取不到值时使用。它不是「默认值」，不参与级联，也不能写成 `var(--brand, var(--accent, #ccc))` 这种多层嵌套去追求「更保险」——真需要三层，说明 token 的设计本身没收敛。

本站现在八处用法全部是这个形状，包括横幅渐变里的三个色标：

```css
background: linear-gradient(100deg,
  color-mix(in srgb, var(--brand, var(--accent)) 78%, #000) 0%,
  var(--brand, var(--accent)) 58%,
  color-mix(in srgb, var(--brand, var(--accent)) 88%, #fff) 100%);
```

## 三、填充色和文字色是两个角色

`--accent` 在本站承担两个角色：**当文字色**（链接、标签、导航当前项）和**当填充色**（横幅、按钮底色）。这两个角色对颜色的要求是相反的：

| 角色 | 要求 |
|---|---|
| 文字色 | 在背景上要够暗（浅色主题）或够亮（深色主题），对比度 ≥ 4.5:1 |
| 填充色 | 面积大，饱和度不能太高；上面的文字要能读 |

同一套主题里，一个颜色往往只能满足其中一个。这就是 `--brand` 存在的原因：它把「填充」这个角色拆出去，让 `--accent` 专心当文字色。

深色态把这个矛盾放大到不可调和。深色主题的 `--accent` 必须是「暗底上能当字读」的亮色——比如 `#f6821f` 那种橙，在 `#12161c` 上对比度够。但它直接当填充会亮成一块荧光板：整块横幅发光，上面的白字压不住，视觉上像施工警示牌。

处理办法是压暗，而不是换色：

```css
/* 深色态：拿 token 派生，不写死色值 */
--brand: color-mix(in srgb, var(--accent) 62%, #000);
```

`color-mix` 的好处是「换主题时它跟着换」——如果哪天 `--accent` 从橙改成红，压暗后的填充色自动变深红。写死 `#8a4a12` 就做不到，换到别的主题时那块颜色会变成外来色。

压暗之后还有第二个坑：**不能再配 `--on-brand`。**

`--on-brand` 是按「亮底」设计的深色字——edge 给的是 `#1f2733`，editorial 给的是 `#1C242B`。那是「橙底上放深蓝灰字」的搭配，对比度算下来是达标的。但压暗后的填充是深棕深橙，再放深色字，两者糊成一片，实测对比度掉到 2:1 以下。

深色态的规则因此是：**填充走压暗后的 token，文字一律白。** 不要试图给深色态也算一个 `--on-brand`，那不是配色问题，是「深底 + 深字」根本不成立。

| 场景 | 填充 | 文字 |
|---|---|---|
| 浅色态 + edge | `#f6821f` | `#1f2733`（`--on-brand`） |
| 浅色态 + editorial | `#C6A77A` | `#1C242B`（`--on-brand`） |
| 浅色态 + 其余六套 | `var(--accent)` | `#fff` |
| 深色态（全部八套） | `color-mix(accent 62%, #000)` | `#fff` |

### 白字为什么不总是够

「填充上放白字」听起来最保险，但白字在橙底上只有 2.58:1。WCAG AA 对大字号要求 3:1，正文要求 4.5:1，2.58 两条都不够。

这就是 `--on-brand` 存在的唯一理由：**某些品牌的橙色，白字读不清，必须换深色字。** 判断方法不是看眼睛，是算：

```js
// 相对亮度 → 对比度，标准公式，别自己简化
const lum = (hex) => {
  const [r, g, b] = hex.match(/\w\w/g).map((h) => {
    const v = parseInt(h, 16) / 255;
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const ratio = (a, b) => {
  const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m);
  return (x + 0.05) / (y + 0.05);
};
ratio(''#ffffff'', ''#f6821f''); // 2.58 —— 不合格
ratio(''#1f2733'', ''#f6821f''); // 6.05 —— 合格
```

第二行那个 6.05 就是 `--on-brand` 取 `#1f2733` 的依据。它不是审美选择，是算出来的最小值。

## 四、让失配在构建期就红

变量失配最难受的地方是「只有部分主题坏」。八套主题 × 十几处颜色 = 一百多个组合，人眼过一遍不现实。

本站的做法是把「什么必须有、什么可以没有」写成契约，然后双向对账：

**第一步，把 token 分成两类。** 必需 9 个（`--bg` / `--fg` / `--card` / `--accent` / `--line` 那一组），可选 14 个（`--brand` / `--on-brand` / `--hero-*` 那一组）。分类写在 `src/theme-contract.js`，是唯一事实来源。

**第二步，扫消费侧。** 扫描器把 `public/style.css` 里所有 `var(--x)` 抽出来，和契约表比：

- 必需 token 出现在 `var()` 里 → 必须八套都定义
- 可选 token 出现在 `var()` 里 → **调用处必须带 fallback**，否则红

第二条就是这次 bug 的判据。它不改任何样式，只检查「你写 `var(--brand)` 的时候有没有想过它是可选的」。

**第三步，算对比度。** 16 组前景/背景组合全部实算，不靠肉眼、不靠设计稿：

```text
[P-015] 16 组通过 / 0 组踩线
✓ 对比度全部达标
```

16 这个数字是「角色 × 主题态」的笛卡尔积里去重后的结果，不是「挑几组算了算」。

三条断言各守一个方向，缺一条就会漏：

| 断言 | 守什么 | 漏了会怎样 |
|---|---|---|
| 契约双向对账 | 写了 `var(--x)` 就得有定义或用 fallback | 六套主题静默失效 |
| 对比度实算 | 文字在背景上够不够 | 白字压在橙色上，看着能读，实测 2.58 |
| 皮肤文件体积 | 单文件 ≤ 2000 B | 主题开始堆装饰，八套各自漂移 |

第三条看起来和颜色无关，其实是防「用堆叠解决对比度」：一旦允许皮肤无限长，遇到读不清的地方就会加一层 `text-shadow` 或 `filter` 去糊，而不是把颜色算对。2000 字节逼着每次改动都先想「是不是该改 token 而不是加规则」。

### 还有两个构建期陷阱

**一是 `THEME_IDS` 是派生的，不是手写的。** 主题清单从资源哈希派生（`deriveThemeIds(ASSET_HASH)`），因为面板要知道每套主题的文件名带不带哈希。手写清单和实际文件漂移过一次，症状是后台提示「未知的风格」。

**二是改完 CSS 必须重跑 `build:sri` 并重启 dev。** 不重跑，页面里的 `integrity` 还是旧哈希，浏览器按 SRI 拒载新 CSS——症状是整站样式全丢、`--bg` 还是上一套的纸色、几十条断言同时红。这看起来像「主题坏了」，实际是「CSS 根本没加载」。而重跑之后不重启 dev server，旧进程还会把旧哈希吐给浏览器。

这两条我都在同一个下午踩到过，写进了 PITFALLS。

## 五、大色块一律从 token 派生

最后一条纪律，和变量失配是同一个病根的两个面。

项目里一度有一块紫色渐变（作者卡的头部背景），在 paper 上很好看。切到 forest（苔原绿）、plum（暮紫）、mono（终端黑白）之后，那块紫变成画面里唯一的彩色，像贴了个外来图。

规则因此是：**占大面积的颜色（横幅、作者卡头图）不许写死色值，必须从 token 派生。** 写死一组 `linear-gradient(#7c5cff, #4b2fd6)` 意味着「这块颜色和主题无关」——而设计上的意思恰好相反。

派生之后有个副作用要提前想：`--accent` 在八套主题里色相差异很大，同一个 `color-mix` 比例在不同主题上出来的明度不一样。60% 压在暮紫上可能还太亮，压在终端黑上可能已经没区别。所以压暗比例要在**最亮的那套**上标定，然后靠对比度断言兜住全部——不能每套单独调，那又回到「八份各自漂移」。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| 裸变量会不会失效 | 在 paper 主题下给某个块写 `background: var(--brand)` | 背景消失，DevTools 里该声明标为无效 |
| fallback 是否生效 | 同一处改成 `var(--brand, var(--accent))` | 八套主题都有背景，色相各不相同 |
| 白字在品牌橙上够不够 | 用上面的 `ratio()` 算 `#fff` 对 `#f6821f` | 2.58，不合格；换 `#1f2733` 得 6.05 |
| 深色态有没有糊 | 切到深色，看填充块上的字 | 应是白字；出现深色字就是配错了 `--on-brand` |
| 契约有没有漏 | `node scripts/test-theme-contract.mjs` | 全绿；把某处 fallback 删掉应变红 |
| 对比度 | `npm run check:a11y` | `16 组通过 / 0 组踩线` |
| 皮肤体积 | `node scripts/check-size.mjs` | 每个主题文件 ≤ 2000 B |
| 改了 CSS 之后 | `npm run build:sri` 再重启 dev | 不重启会看到旧哈希被 integrity 拦掉 |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>本站有八套主题。其中七套是独立文件，一套（paper）是内联的裸 <code>:root</code>。<code>--brand</code> 这个颜色只在两套里定义：<code>edge</code>（<code>#f6821f</code>）和 <code>editorial</code>（<code>#C6A77A</code>）。</p>
<p>我给首页横幅写了一条 <code>background: var(--brand);</code>。在 edge 和 editorial 上正常，在其余六套上<strong>横幅整块背景消失</strong>，而且不报错、DevTools 里那条声明显示为无效、控制台一个字都不打。</p>
<p>原因不是「变量是空的」这么简单。CSS 变量未定义时，声明在<strong>计算值阶段</strong>（computed-value time）被判定为无效，整条声明被丢弃，而不是把那个颜色当成透明。所以 <code>background: var(--brand);</code> 在 paper 上等于「这条 <code>background</code> 没写过」，元素退回透明，露出底下的页面底色。</p>
<p>修法是把降级写在变量里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">background: <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent));</code></pre></div>
<p>八处用法现在全部是这个形状。这篇文章讲三件事：为什么变量失配的破坏力是「整条声明」而不是「一个值」，为什么「把强调色当填充色」在深色态会翻车，以及一个可选 token 该用什么方式被断言守住。</p>
<h2 id="一-css-变量失效的真实范围"><a class="h-anchor" href="#一-css-变量失效的真实范围">#</a>一、CSS 变量失效的真实范围</h2>
<p>先说清机制，因为「变量没定义就当作没写」和「变量没定义就当作空串」是两种完全不同的后果，很多排查卡在这里。</p>
<p>CSS 自定义属性参与替换的时机是<strong>计算值阶段</strong>，不是解析阶段。浏览器解析 <code>background: var(--brand);</code> 时语法完全合法，这条声明会被保留；等到算计算值，发现 <code>--brand</code> 在元素上取不到值，于是整条声明的值变成 <em>invalid at computed-value time</em>。</p>
<p>这一步的后果取决于属性类型：</p>
<div class="table-wrap"><table><thead><tr><th>属性</th><th>变量未定义时</th></tr></thead><tbody><tr><td><code>background</code>（简写）</td><td>整条声明被丢弃，退到继承值或初始值（透明）</td></tr><tr><td><code>background-color</code></td><td>同上，退到透明</td></tr><tr><td><code>color</code></td><td>丢弃后<strong>继承父级颜色</strong>，看起来「正常」但颜色不对</td></tr><tr><td><code>border</code>（简写）</td><td>整条丢弃，连 1px 的宽度和实线样式一起没有</td></tr><tr><td><code>transform</code></td><td>丢弃，元素不位移</td></tr><tr><td>自定义属性自身</td><td>值变成「保证无效」（guaranteed-invalid），传到子元素继续无效</td></tr></tbody></table></div>
<p>注意 <code>color</code> 那一行：它在六套主题上的表现是「文字颜色变成了父级的颜色」，而不是「字看不见」。这是最坏的一种——看起来没坏，只是不太对，你不会去查。</p>
<p><code>border</code> 那一行是本站在改版时真的踩过的：<code>border: 1px solid var(--brand);</code> 在 paper 上边框整条消失（不是变成黑色细线），卡片看起来「没有边框」，而同一份 CSS 在 edge 上有边框。当时以为是某个媒体查询覆盖掉了。</p>
<p>所以变量失配的三个特征：<strong>不报错、不警告、不同属性坏得不一样。</strong></p>
<h2 id="二-为什么会写成裸-var-brand"><a class="h-anchor" href="#二-为什么会写成裸-var-brand">#</a>二、为什么会写成裸 <code>var(--brand)</code></h2>
<p>因为写的时候只在自己常用的那套主题上看。这是这类 bug 的标准成因，跟水平无关。</p>
<p>我的默认主题是 paper，而 <code>--brand</code> 是后来为横幅配色加的两个<strong>可选</strong> token 之一（另一个是 <code>--on-brand</code>，管填充上的文字色）。加到 edge 和 editorial 是因为这两套的强调色做填充时视觉代价太大：</p>
<ul><li>edge 的 <code>--accent</code> 是终端绿，拿它铺一整块横幅像告警条</li><li>editorial 的 <code>--accent</code> 是深蓝，铺整块横幅像打印灰</li></ul>
<p>于是给它们各配了一个「填充专用色」：edge 用 <code>#f6821f</code>，editorial 用 <code>#C6A77A</code>。其余六套没有这一层，直接用 <code>--accent</code> 当填充就够好看——问题在于「直接用」这句话在代码里被写成了 <code>var(--brand)</code>。</p>
<p><strong>可选 token 和必需 token 在语法上没有任何区别。</strong> 这就是坑：<code>--accent</code> 是八套都必有的（契约里锁着），<code>--brand</code> 只有两套有，但两者写进 <code>var()</code> 长得一模一样，编辑器不会提醒，CSS 也不会。</p>
<p>正确的写法是把降级链写进调用处：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 有 brand 用 brand，没有就退到 accent —— 八套主题都成立 */</span>
background: <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent));</code></pre></div>
<p><code>var()</code> 的第二个参数是 fallback，只在第一个取不到值时使用。它不是「默认值」，不参与级联，也不能写成 <code>var(--brand, var(--accent, #ccc))</code> 这种多层嵌套去追求「更保险」——真需要三层，说明 token 的设计本身没收敛。</p>
<p>本站现在八处用法全部是这个形状，包括横幅渐变里的三个色标：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">100deg</span>,
  color-<span class="tok-f">mix</span>(in srgb, <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent)) <span class="tok-n">78</span>%, #<span class="tok-n">000</span>) <span class="tok-n">0</span>%,
  <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent)) <span class="tok-n">58</span>%,
  color-<span class="tok-f">mix</span>(in srgb, <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent)) <span class="tok-n">88</span>%, #fff) <span class="tok-n">100</span>%);</code></pre></div>
<h2 id="三-填充色和文字色是两个角色"><a class="h-anchor" href="#三-填充色和文字色是两个角色">#</a>三、填充色和文字色是两个角色</h2>
<p><code>--accent</code> 在本站承担两个角色：<strong>当文字色</strong>（链接、标签、导航当前项）和<strong>当填充色</strong>（横幅、按钮底色）。这两个角色对颜色的要求是相反的：</p>
<div class="table-wrap"><table><thead><tr><th>角色</th><th>要求</th></tr></thead><tbody><tr><td>文字色</td><td>在背景上要够暗（浅色主题）或够亮（深色主题），对比度 ≥ 4.5:1</td></tr><tr><td>填充色</td><td>面积大，饱和度不能太高；上面的文字要能读</td></tr></tbody></table></div>
<p>同一套主题里，一个颜色往往只能满足其中一个。这就是 <code>--brand</code> 存在的原因：它把「填充」这个角色拆出去，让 <code>--accent</code> 专心当文字色。</p>
<p>深色态把这个矛盾放大到不可调和。深色主题的 <code>--accent</code> 必须是「暗底上能当字读」的亮色——比如 <code>#f6821f</code> 那种橙，在 <code>#12161c</code> 上对比度够。但它直接当填充会亮成一块荧光板：整块横幅发光，上面的白字压不住，视觉上像施工警示牌。</p>
<p>处理办法是压暗，而不是换色：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 深色态：拿 token 派生，不写死色值 */</span>
--brand: color-<span class="tok-f">mix</span>(in srgb, <span class="tok-f">var</span>(--accent) <span class="tok-n">62</span>%, #<span class="tok-n">000</span>);</code></pre></div>
<p><code>color-mix</code> 的好处是「换主题时它跟着换」——如果哪天 <code>--accent</code> 从橙改成红，压暗后的填充色自动变深红。写死 <code>#8a4a12</code> 就做不到，换到别的主题时那块颜色会变成外来色。</p>
<p>压暗之后还有第二个坑：<strong>不能再配 <code>--on-brand</code>。</strong></p>
<p><code>--on-brand</code> 是按「亮底」设计的深色字——edge 给的是 <code>#1f2733</code>，editorial 给的是 <code>#1C242B</code>。那是「橙底上放深蓝灰字」的搭配，对比度算下来是达标的。但压暗后的填充是深棕深橙，再放深色字，两者糊成一片，实测对比度掉到 2:1 以下。</p>
<p>深色态的规则因此是：<strong>填充走压暗后的 token，文字一律白。</strong> 不要试图给深色态也算一个 <code>--on-brand</code>，那不是配色问题，是「深底 + 深字」根本不成立。</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>填充</th><th>文字</th></tr></thead><tbody><tr><td>浅色态 + edge</td><td><code>#f6821f</code></td><td><code>#1f2733</code>（<code>--on-brand</code>）</td></tr><tr><td>浅色态 + editorial</td><td><code>#C6A77A</code></td><td><code>#1C242B</code>（<code>--on-brand</code>）</td></tr><tr><td>浅色态 + 其余六套</td><td><code>var(--accent)</code></td><td><code>#fff</code></td></tr><tr><td>深色态（全部八套）</td><td><code>color-mix(accent 62%, #000)</code></td><td><code>#fff</code></td></tr></tbody></table></div>
<h3 id="白字为什么不总是够"><a class="h-anchor" href="#白字为什么不总是够">#</a>白字为什么不总是够</h3>
<p>「填充上放白字」听起来最保险，但白字在橙底上只有 2.58:1。WCAG AA 对大字号要求 3:1，正文要求 4.5:1，2.58 两条都不够。</p>
<p>这就是 <code>--on-brand</code> 存在的唯一理由：<strong>某些品牌的橙色，白字读不清，必须换深色字。</strong> 判断方法不是看眼睛，是算：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 相对亮度 → 对比度，标准公式，别自己简化</span>
<span class="tok-k">const</span> lum = (hex) =&gt; {
  <span class="tok-k">const</span> [r, g, b] = hex.<span class="tok-f">match</span>(/\w\w/g).<span class="tok-f">map</span>((h) =&gt; {
    <span class="tok-k">const</span> v = <span class="tok-f">parseInt</span>(h, <span class="tok-n">16</span>) / <span class="tok-n">255</span>;
    <span class="tok-k">return</span> v &lt;= <span class="tok-n">0.03928</span> ? v / <span class="tok-n">12.92</span> : ((v + <span class="tok-n">0.055</span>) / <span class="tok-n">1.055</span>) ** <span class="tok-n">2.4</span>;
  });
  <span class="tok-k">return</span> <span class="tok-n">0.2126</span> * r + <span class="tok-n">0.7152</span> * g + <span class="tok-n">0.0722</span> * b;
};
<span class="tok-k">const</span> ratio = (a, b) =&gt; {
  <span class="tok-k">const</span> [x, y] = [<span class="tok-f">lum</span>(a), <span class="tok-f">lum</span>(b)].<span class="tok-f">sort</span>((m, n) =&gt; n - m);
  <span class="tok-k">return</span> (x + <span class="tok-n">0.05</span>) / (y + <span class="tok-n">0.05</span>);
};
<span class="tok-f">ratio</span>(<span class="tok-s">&#39;#ffffff&#39;</span>, <span class="tok-s">&#39;#f6821f&#39;</span>); <span class="tok-c">// 2.58 —— 不合格</span>
<span class="tok-f">ratio</span>(<span class="tok-s">&#39;#1f2733&#39;</span>, <span class="tok-s">&#39;#f6821f&#39;</span>); <span class="tok-c">// 6.05 —— 合格</span></code></pre></div>
<p>第二行那个 6.05 就是 <code>--on-brand</code> 取 <code>#1f2733</code> 的依据。它不是审美选择，是算出来的最小值。</p>
<h2 id="四-让失配在构建期就红"><a class="h-anchor" href="#四-让失配在构建期就红">#</a>四、让失配在构建期就红</h2>
<p>变量失配最难受的地方是「只有部分主题坏」。八套主题 × 十几处颜色 = 一百多个组合，人眼过一遍不现实。</p>
<p>本站的做法是把「什么必须有、什么可以没有」写成契约，然后双向对账：</p>
<p><strong>第一步，把 token 分成两类。</strong> 必需 9 个（<code>--bg</code> / <code>--fg</code> / <code>--card</code> / <code>--accent</code> / <code>--line</code> 那一组），可选 14 个（<code>--brand</code> / <code>--on-brand</code> / <code>--hero-*</code> 那一组）。分类写在 <code>src/theme-contract.js</code>，是唯一事实来源。</p>
<p><strong>第二步，扫消费侧。</strong> 扫描器把 <code>public/style.css</code> 里所有 <code>var(--x)</code> 抽出来，和契约表比：</p>
<ul><li>必需 token 出现在 <code>var()</code> 里 → 必须八套都定义</li><li>可选 token 出现在 <code>var()</code> 里 → <strong>调用处必须带 fallback</strong>，否则红</li></ul>
<p>第二条就是这次 bug 的判据。它不改任何样式，只检查「你写 <code>var(--brand)</code> 的时候有没有想过它是可选的」。</p>
<p><strong>第三步，算对比度。</strong> 16 组前景/背景组合全部实算，不靠肉眼、不靠设计稿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[P-015] 16 组通过 / 0 组踩线
✓ 对比度全部达标</code></pre></div>
<p>16 这个数字是「角色 × 主题态」的笛卡尔积里去重后的结果，不是「挑几组算了算」。</p>
<p>三条断言各守一个方向，缺一条就会漏：</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th><th>漏了会怎样</th></tr></thead><tbody><tr><td>契约双向对账</td><td>写了 <code>var(--x)</code> 就得有定义或用 fallback</td><td>六套主题静默失效</td></tr><tr><td>对比度实算</td><td>文字在背景上够不够</td><td>白字压在橙色上，看着能读，实测 2.58</td></tr><tr><td>皮肤文件体积</td><td>单文件 ≤ 2000 B</td><td>主题开始堆装饰，八套各自漂移</td></tr></tbody></table></div>
<p>第三条看起来和颜色无关，其实是防「用堆叠解决对比度」：一旦允许皮肤无限长，遇到读不清的地方就会加一层 <code>text-shadow</code> 或 <code>filter</code> 去糊，而不是把颜色算对。2000 字节逼着每次改动都先想「是不是该改 token 而不是加规则」。</p>
<h3 id="还有两个构建期陷阱"><a class="h-anchor" href="#还有两个构建期陷阱">#</a>还有两个构建期陷阱</h3>
<p><strong>一是 <code>THEME_IDS</code> 是派生的，不是手写的。</strong> 主题清单从资源哈希派生（<code>deriveThemeIds(ASSET_HASH)</code>），因为面板要知道每套主题的文件名带不带哈希。手写清单和实际文件漂移过一次，症状是后台提示「未知的风格」。</p>
<p><strong>二是改完 CSS 必须重跑 <code>build:sri</code> 并重启 dev。</strong> 不重跑，页面里的 <code>integrity</code> 还是旧哈希，浏览器按 SRI 拒载新 CSS——症状是整站样式全丢、<code>--bg</code> 还是上一套的纸色、几十条断言同时红。这看起来像「主题坏了」，实际是「CSS 根本没加载」。而重跑之后不重启 dev server，旧进程还会把旧哈希吐给浏览器。</p>
<p>这两条我都在同一个下午踩到过，写进了 PITFALLS。</p>
<h2 id="五-大色块一律从-token-派生"><a class="h-anchor" href="#五-大色块一律从-token-派生">#</a>五、大色块一律从 token 派生</h2>
<p>最后一条纪律，和变量失配是同一个病根的两个面。</p>
<p>项目里一度有一块紫色渐变（作者卡的头部背景），在 paper 上很好看。切到 forest（苔原绿）、plum（暮紫）、mono（终端黑白）之后，那块紫变成画面里唯一的彩色，像贴了个外来图。</p>
<p>规则因此是：<strong>占大面积的颜色（横幅、作者卡头图）不许写死色值，必须从 token 派生。</strong> 写死一组 <code>linear-gradient(#7c5cff, #4b2fd6)</code> 意味着「这块颜色和主题无关」——而设计上的意思恰好相反。</p>
<p>派生之后有个副作用要提前想：<code>--accent</code> 在八套主题里色相差异很大，同一个 <code>color-mix</code> 比例在不同主题上出来的明度不一样。60% 压在暮紫上可能还太亮，压在终端黑上可能已经没区别。所以压暗比例要在<strong>最亮的那套</strong>上标定，然后靠对比度断言兜住全部——不能每套单独调，那又回到「八份各自漂移」。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>怎么做</th><th>期望</th></tr></thead><tbody><tr><td>裸变量会不会失效</td><td>在 paper 主题下给某个块写 <code>background: var(--brand)</code></td><td>背景消失，DevTools 里该声明标为无效</td></tr><tr><td>fallback 是否生效</td><td>同一处改成 <code>var(--brand, var(--accent))</code></td><td>八套主题都有背景，色相各不相同</td></tr><tr><td>白字在品牌橙上够不够</td><td>用上面的 <code>ratio()</code> 算 <code>#fff</code> 对 <code>#f6821f</code></td><td>2.58，不合格；换 <code>#1f2733</code> 得 6.05</td></tr><tr><td>深色态有没有糊</td><td>切到深色，看填充块上的字</td><td>应是白字；出现深色字就是配错了 <code>--on-brand</code></td></tr><tr><td>契约有没有漏</td><td><code>node scripts/test-theme-contract.mjs</code></td><td>全绿；把某处 fallback 删掉应变红</td></tr><tr><td>对比度</td><td><code>npm run check:a11y</code></td><td><code>16 组通过 / 0 组踩线</code></td></tr><tr><td>皮肤体积</td><td><code>node scripts/check-size.mjs</code></td><td>每个主题文件 ≤ 2000 B</td></tr><tr><td>改了 CSS 之后</td><td><code>npm run build:sri</code> 再重启 dev</td><td>不重启会看到旧哈希被 integrity 拦掉</td></tr></tbody></table></div>', '', 'teardown', '`--brand` 只在两套主题里定义，写成裸 `var(--brand)` 后其余六套的 `background` 整条声明在计算值阶段被判无效——不报错、不警告，`color` 还会静默继承父级颜色。修法是把降级写进变量：`var(--brand, var(--accent))`。另记两个连带坑：深色态的 `--accent` 是「能当字读」的亮色，当填充会亮成荧光板，要 `color-mix` 压暗，且压暗后不能再配 `--on-brand`；白字压在品牌橙上只有 2.58:1。',
        '', 0, 0, 0, 1, '2027-03-03 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = 'var(--brand) 在六套主题里整条声明作废：CSS 变量的失配比报错更难查', content = '## 结论

本站有八套主题。其中七套是独立文件，一套（paper）是内联的裸 `:root`。`--brand` 这个颜色只在两套里定义：`edge`（`#f6821f`）和 `editorial`（`#C6A77A`）。

我给首页横幅写了一条 `background: var(--brand);`。在 edge 和 editorial 上正常，在其余六套上**横幅整块背景消失**，而且不报错、DevTools 里那条声明显示为无效、控制台一个字都不打。

原因不是「变量是空的」这么简单。CSS 变量未定义时，声明在**计算值阶段**（computed-value time）被判定为无效，整条声明被丢弃，而不是把那个颜色当成透明。所以 `background: var(--brand);` 在 paper 上等于「这条 `background` 没写过」，元素退回透明，露出底下的页面底色。

修法是把降级写在变量里：

```css
background: var(--brand, var(--accent));
```

八处用法现在全部是这个形状。这篇文章讲三件事：为什么变量失配的破坏力是「整条声明」而不是「一个值」，为什么「把强调色当填充色」在深色态会翻车，以及一个可选 token 该用什么方式被断言守住。

## 一、CSS 变量失效的真实范围

先说清机制，因为「变量没定义就当作没写」和「变量没定义就当作空串」是两种完全不同的后果，很多排查卡在这里。

CSS 自定义属性参与替换的时机是**计算值阶段**，不是解析阶段。浏览器解析 `background: var(--brand);` 时语法完全合法，这条声明会被保留；等到算计算值，发现 `--brand` 在元素上取不到值，于是整条声明的值变成 *invalid at computed-value time*。

这一步的后果取决于属性类型：

| 属性 | 变量未定义时 |
|---|---|
| `background`（简写） | 整条声明被丢弃，退到继承值或初始值（透明） |
| `background-color` | 同上，退到透明 |
| `color` | 丢弃后**继承父级颜色**，看起来「正常」但颜色不对 |
| `border`（简写） | 整条丢弃，连 1px 的宽度和实线样式一起没有 |
| `transform` | 丢弃，元素不位移 |
| 自定义属性自身 | 值变成「保证无效」（guaranteed-invalid），传到子元素继续无效 |

注意 `color` 那一行：它在六套主题上的表现是「文字颜色变成了父级的颜色」，而不是「字看不见」。这是最坏的一种——看起来没坏，只是不太对，你不会去查。

`border` 那一行是本站在改版时真的踩过的：`border: 1px solid var(--brand);` 在 paper 上边框整条消失（不是变成黑色细线），卡片看起来「没有边框」，而同一份 CSS 在 edge 上有边框。当时以为是某个媒体查询覆盖掉了。

所以变量失配的三个特征：**不报错、不警告、不同属性坏得不一样。**

## 二、为什么会写成裸 `var(--brand)`

因为写的时候只在自己常用的那套主题上看。这是这类 bug 的标准成因，跟水平无关。

我的默认主题是 paper，而 `--brand` 是后来为横幅配色加的两个**可选** token 之一（另一个是 `--on-brand`，管填充上的文字色）。加到 edge 和 editorial 是因为这两套的强调色做填充时视觉代价太大：

- edge 的 `--accent` 是终端绿，拿它铺一整块横幅像告警条
- editorial 的 `--accent` 是深蓝，铺整块横幅像打印灰

于是给它们各配了一个「填充专用色」：edge 用 `#f6821f`，editorial 用 `#C6A77A`。其余六套没有这一层，直接用 `--accent` 当填充就够好看——问题在于「直接用」这句话在代码里被写成了 `var(--brand)`。

**可选 token 和必需 token 在语法上没有任何区别。** 这就是坑：`--accent` 是八套都必有的（契约里锁着），`--brand` 只有两套有，但两者写进 `var()` 长得一模一样，编辑器不会提醒，CSS 也不会。

正确的写法是把降级链写进调用处：

```css
/* 有 brand 用 brand，没有就退到 accent —— 八套主题都成立 */
background: var(--brand, var(--accent));
```

`var()` 的第二个参数是 fallback，只在第一个取不到值时使用。它不是「默认值」，不参与级联，也不能写成 `var(--brand, var(--accent, #ccc))` 这种多层嵌套去追求「更保险」——真需要三层，说明 token 的设计本身没收敛。

本站现在八处用法全部是这个形状，包括横幅渐变里的三个色标：

```css
background: linear-gradient(100deg,
  color-mix(in srgb, var(--brand, var(--accent)) 78%, #000) 0%,
  var(--brand, var(--accent)) 58%,
  color-mix(in srgb, var(--brand, var(--accent)) 88%, #fff) 100%);
```

## 三、填充色和文字色是两个角色

`--accent` 在本站承担两个角色：**当文字色**（链接、标签、导航当前项）和**当填充色**（横幅、按钮底色）。这两个角色对颜色的要求是相反的：

| 角色 | 要求 |
|---|---|
| 文字色 | 在背景上要够暗（浅色主题）或够亮（深色主题），对比度 ≥ 4.5:1 |
| 填充色 | 面积大，饱和度不能太高；上面的文字要能读 |

同一套主题里，一个颜色往往只能满足其中一个。这就是 `--brand` 存在的原因：它把「填充」这个角色拆出去，让 `--accent` 专心当文字色。

深色态把这个矛盾放大到不可调和。深色主题的 `--accent` 必须是「暗底上能当字读」的亮色——比如 `#f6821f` 那种橙，在 `#12161c` 上对比度够。但它直接当填充会亮成一块荧光板：整块横幅发光，上面的白字压不住，视觉上像施工警示牌。

处理办法是压暗，而不是换色：

```css
/* 深色态：拿 token 派生，不写死色值 */
--brand: color-mix(in srgb, var(--accent) 62%, #000);
```

`color-mix` 的好处是「换主题时它跟着换」——如果哪天 `--accent` 从橙改成红，压暗后的填充色自动变深红。写死 `#8a4a12` 就做不到，换到别的主题时那块颜色会变成外来色。

压暗之后还有第二个坑：**不能再配 `--on-brand`。**

`--on-brand` 是按「亮底」设计的深色字——edge 给的是 `#1f2733`，editorial 给的是 `#1C242B`。那是「橙底上放深蓝灰字」的搭配，对比度算下来是达标的。但压暗后的填充是深棕深橙，再放深色字，两者糊成一片，实测对比度掉到 2:1 以下。

深色态的规则因此是：**填充走压暗后的 token，文字一律白。** 不要试图给深色态也算一个 `--on-brand`，那不是配色问题，是「深底 + 深字」根本不成立。

| 场景 | 填充 | 文字 |
|---|---|---|
| 浅色态 + edge | `#f6821f` | `#1f2733`（`--on-brand`） |
| 浅色态 + editorial | `#C6A77A` | `#1C242B`（`--on-brand`） |
| 浅色态 + 其余六套 | `var(--accent)` | `#fff` |
| 深色态（全部八套） | `color-mix(accent 62%, #000)` | `#fff` |

### 白字为什么不总是够

「填充上放白字」听起来最保险，但白字在橙底上只有 2.58:1。WCAG AA 对大字号要求 3:1，正文要求 4.5:1，2.58 两条都不够。

这就是 `--on-brand` 存在的唯一理由：**某些品牌的橙色，白字读不清，必须换深色字。** 判断方法不是看眼睛，是算：

```js
// 相对亮度 → 对比度，标准公式，别自己简化
const lum = (hex) => {
  const [r, g, b] = hex.match(/\w\w/g).map((h) => {
    const v = parseInt(h, 16) / 255;
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const ratio = (a, b) => {
  const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m);
  return (x + 0.05) / (y + 0.05);
};
ratio(''#ffffff'', ''#f6821f''); // 2.58 —— 不合格
ratio(''#1f2733'', ''#f6821f''); // 6.05 —— 合格
```

第二行那个 6.05 就是 `--on-brand` 取 `#1f2733` 的依据。它不是审美选择，是算出来的最小值。

## 四、让失配在构建期就红

变量失配最难受的地方是「只有部分主题坏」。八套主题 × 十几处颜色 = 一百多个组合，人眼过一遍不现实。

本站的做法是把「什么必须有、什么可以没有」写成契约，然后双向对账：

**第一步，把 token 分成两类。** 必需 9 个（`--bg` / `--fg` / `--card` / `--accent` / `--line` 那一组），可选 14 个（`--brand` / `--on-brand` / `--hero-*` 那一组）。分类写在 `src/theme-contract.js`，是唯一事实来源。

**第二步，扫消费侧。** 扫描器把 `public/style.css` 里所有 `var(--x)` 抽出来，和契约表比：

- 必需 token 出现在 `var()` 里 → 必须八套都定义
- 可选 token 出现在 `var()` 里 → **调用处必须带 fallback**，否则红

第二条就是这次 bug 的判据。它不改任何样式，只检查「你写 `var(--brand)` 的时候有没有想过它是可选的」。

**第三步，算对比度。** 16 组前景/背景组合全部实算，不靠肉眼、不靠设计稿：

```text
[P-015] 16 组通过 / 0 组踩线
✓ 对比度全部达标
```

16 这个数字是「角色 × 主题态」的笛卡尔积里去重后的结果，不是「挑几组算了算」。

三条断言各守一个方向，缺一条就会漏：

| 断言 | 守什么 | 漏了会怎样 |
|---|---|---|
| 契约双向对账 | 写了 `var(--x)` 就得有定义或用 fallback | 六套主题静默失效 |
| 对比度实算 | 文字在背景上够不够 | 白字压在橙色上，看着能读，实测 2.58 |
| 皮肤文件体积 | 单文件 ≤ 2000 B | 主题开始堆装饰，八套各自漂移 |

第三条看起来和颜色无关，其实是防「用堆叠解决对比度」：一旦允许皮肤无限长，遇到读不清的地方就会加一层 `text-shadow` 或 `filter` 去糊，而不是把颜色算对。2000 字节逼着每次改动都先想「是不是该改 token 而不是加规则」。

### 还有两个构建期陷阱

**一是 `THEME_IDS` 是派生的，不是手写的。** 主题清单从资源哈希派生（`deriveThemeIds(ASSET_HASH)`），因为面板要知道每套主题的文件名带不带哈希。手写清单和实际文件漂移过一次，症状是后台提示「未知的风格」。

**二是改完 CSS 必须重跑 `build:sri` 并重启 dev。** 不重跑，页面里的 `integrity` 还是旧哈希，浏览器按 SRI 拒载新 CSS——症状是整站样式全丢、`--bg` 还是上一套的纸色、几十条断言同时红。这看起来像「主题坏了」，实际是「CSS 根本没加载」。而重跑之后不重启 dev server，旧进程还会把旧哈希吐给浏览器。

这两条我都在同一个下午踩到过，写进了 PITFALLS。

## 五、大色块一律从 token 派生

最后一条纪律，和变量失配是同一个病根的两个面。

项目里一度有一块紫色渐变（作者卡的头部背景），在 paper 上很好看。切到 forest（苔原绿）、plum（暮紫）、mono（终端黑白）之后，那块紫变成画面里唯一的彩色，像贴了个外来图。

规则因此是：**占大面积的颜色（横幅、作者卡头图）不许写死色值，必须从 token 派生。** 写死一组 `linear-gradient(#7c5cff, #4b2fd6)` 意味着「这块颜色和主题无关」——而设计上的意思恰好相反。

派生之后有个副作用要提前想：`--accent` 在八套主题里色相差异很大，同一个 `color-mix` 比例在不同主题上出来的明度不一样。60% 压在暮紫上可能还太亮，压在终端黑上可能已经没区别。所以压暗比例要在**最亮的那套**上标定，然后靠对比度断言兜住全部——不能每套单独调，那又回到「八份各自漂移」。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| 裸变量会不会失效 | 在 paper 主题下给某个块写 `background: var(--brand)` | 背景消失，DevTools 里该声明标为无效 |
| fallback 是否生效 | 同一处改成 `var(--brand, var(--accent))` | 八套主题都有背景，色相各不相同 |
| 白字在品牌橙上够不够 | 用上面的 `ratio()` 算 `#fff` 对 `#f6821f` | 2.58，不合格；换 `#1f2733` 得 6.05 |
| 深色态有没有糊 | 切到深色，看填充块上的字 | 应是白字；出现深色字就是配错了 `--on-brand` |
| 契约有没有漏 | `node scripts/test-theme-contract.mjs` | 全绿；把某处 fallback 删掉应变红 |
| 对比度 | `npm run check:a11y` | `16 组通过 / 0 组踩线` |
| 皮肤体积 | `node scripts/check-size.mjs` | 每个主题文件 ≤ 2000 B |
| 改了 CSS 之后 | `npm run build:sri` 再重启 dev | 不重启会看到旧哈希被 integrity 拦掉 |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>本站有八套主题。其中七套是独立文件，一套（paper）是内联的裸 <code>:root</code>。<code>--brand</code> 这个颜色只在两套里定义：<code>edge</code>（<code>#f6821f</code>）和 <code>editorial</code>（<code>#C6A77A</code>）。</p>
<p>我给首页横幅写了一条 <code>background: var(--brand);</code>。在 edge 和 editorial 上正常，在其余六套上<strong>横幅整块背景消失</strong>，而且不报错、DevTools 里那条声明显示为无效、控制台一个字都不打。</p>
<p>原因不是「变量是空的」这么简单。CSS 变量未定义时，声明在<strong>计算值阶段</strong>（computed-value time）被判定为无效，整条声明被丢弃，而不是把那个颜色当成透明。所以 <code>background: var(--brand);</code> 在 paper 上等于「这条 <code>background</code> 没写过」，元素退回透明，露出底下的页面底色。</p>
<p>修法是把降级写在变量里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">background: <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent));</code></pre></div>
<p>八处用法现在全部是这个形状。这篇文章讲三件事：为什么变量失配的破坏力是「整条声明」而不是「一个值」，为什么「把强调色当填充色」在深色态会翻车，以及一个可选 token 该用什么方式被断言守住。</p>
<h2 id="一-css-变量失效的真实范围"><a class="h-anchor" href="#一-css-变量失效的真实范围">#</a>一、CSS 变量失效的真实范围</h2>
<p>先说清机制，因为「变量没定义就当作没写」和「变量没定义就当作空串」是两种完全不同的后果，很多排查卡在这里。</p>
<p>CSS 自定义属性参与替换的时机是<strong>计算值阶段</strong>，不是解析阶段。浏览器解析 <code>background: var(--brand);</code> 时语法完全合法，这条声明会被保留；等到算计算值，发现 <code>--brand</code> 在元素上取不到值，于是整条声明的值变成 <em>invalid at computed-value time</em>。</p>
<p>这一步的后果取决于属性类型：</p>
<div class="table-wrap"><table><thead><tr><th>属性</th><th>变量未定义时</th></tr></thead><tbody><tr><td><code>background</code>（简写）</td><td>整条声明被丢弃，退到继承值或初始值（透明）</td></tr><tr><td><code>background-color</code></td><td>同上，退到透明</td></tr><tr><td><code>color</code></td><td>丢弃后<strong>继承父级颜色</strong>，看起来「正常」但颜色不对</td></tr><tr><td><code>border</code>（简写）</td><td>整条丢弃，连 1px 的宽度和实线样式一起没有</td></tr><tr><td><code>transform</code></td><td>丢弃，元素不位移</td></tr><tr><td>自定义属性自身</td><td>值变成「保证无效」（guaranteed-invalid），传到子元素继续无效</td></tr></tbody></table></div>
<p>注意 <code>color</code> 那一行：它在六套主题上的表现是「文字颜色变成了父级的颜色」，而不是「字看不见」。这是最坏的一种——看起来没坏，只是不太对，你不会去查。</p>
<p><code>border</code> 那一行是本站在改版时真的踩过的：<code>border: 1px solid var(--brand);</code> 在 paper 上边框整条消失（不是变成黑色细线），卡片看起来「没有边框」，而同一份 CSS 在 edge 上有边框。当时以为是某个媒体查询覆盖掉了。</p>
<p>所以变量失配的三个特征：<strong>不报错、不警告、不同属性坏得不一样。</strong></p>
<h2 id="二-为什么会写成裸-var-brand"><a class="h-anchor" href="#二-为什么会写成裸-var-brand">#</a>二、为什么会写成裸 <code>var(--brand)</code></h2>
<p>因为写的时候只在自己常用的那套主题上看。这是这类 bug 的标准成因，跟水平无关。</p>
<p>我的默认主题是 paper，而 <code>--brand</code> 是后来为横幅配色加的两个<strong>可选</strong> token 之一（另一个是 <code>--on-brand</code>，管填充上的文字色）。加到 edge 和 editorial 是因为这两套的强调色做填充时视觉代价太大：</p>
<ul><li>edge 的 <code>--accent</code> 是终端绿，拿它铺一整块横幅像告警条</li><li>editorial 的 <code>--accent</code> 是深蓝，铺整块横幅像打印灰</li></ul>
<p>于是给它们各配了一个「填充专用色」：edge 用 <code>#f6821f</code>，editorial 用 <code>#C6A77A</code>。其余六套没有这一层，直接用 <code>--accent</code> 当填充就够好看——问题在于「直接用」这句话在代码里被写成了 <code>var(--brand)</code>。</p>
<p><strong>可选 token 和必需 token 在语法上没有任何区别。</strong> 这就是坑：<code>--accent</code> 是八套都必有的（契约里锁着），<code>--brand</code> 只有两套有，但两者写进 <code>var()</code> 长得一模一样，编辑器不会提醒，CSS 也不会。</p>
<p>正确的写法是把降级链写进调用处：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 有 brand 用 brand，没有就退到 accent —— 八套主题都成立 */</span>
background: <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent));</code></pre></div>
<p><code>var()</code> 的第二个参数是 fallback，只在第一个取不到值时使用。它不是「默认值」，不参与级联，也不能写成 <code>var(--brand, var(--accent, #ccc))</code> 这种多层嵌套去追求「更保险」——真需要三层，说明 token 的设计本身没收敛。</p>
<p>本站现在八处用法全部是这个形状，包括横幅渐变里的三个色标：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">100deg</span>,
  color-<span class="tok-f">mix</span>(in srgb, <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent)) <span class="tok-n">78</span>%, #<span class="tok-n">000</span>) <span class="tok-n">0</span>%,
  <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent)) <span class="tok-n">58</span>%,
  color-<span class="tok-f">mix</span>(in srgb, <span class="tok-f">var</span>(--brand, <span class="tok-f">var</span>(--accent)) <span class="tok-n">88</span>%, #fff) <span class="tok-n">100</span>%);</code></pre></div>
<h2 id="三-填充色和文字色是两个角色"><a class="h-anchor" href="#三-填充色和文字色是两个角色">#</a>三、填充色和文字色是两个角色</h2>
<p><code>--accent</code> 在本站承担两个角色：<strong>当文字色</strong>（链接、标签、导航当前项）和<strong>当填充色</strong>（横幅、按钮底色）。这两个角色对颜色的要求是相反的：</p>
<div class="table-wrap"><table><thead><tr><th>角色</th><th>要求</th></tr></thead><tbody><tr><td>文字色</td><td>在背景上要够暗（浅色主题）或够亮（深色主题），对比度 ≥ 4.5:1</td></tr><tr><td>填充色</td><td>面积大，饱和度不能太高；上面的文字要能读</td></tr></tbody></table></div>
<p>同一套主题里，一个颜色往往只能满足其中一个。这就是 <code>--brand</code> 存在的原因：它把「填充」这个角色拆出去，让 <code>--accent</code> 专心当文字色。</p>
<p>深色态把这个矛盾放大到不可调和。深色主题的 <code>--accent</code> 必须是「暗底上能当字读」的亮色——比如 <code>#f6821f</code> 那种橙，在 <code>#12161c</code> 上对比度够。但它直接当填充会亮成一块荧光板：整块横幅发光，上面的白字压不住，视觉上像施工警示牌。</p>
<p>处理办法是压暗，而不是换色：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 深色态：拿 token 派生，不写死色值 */</span>
--brand: color-<span class="tok-f">mix</span>(in srgb, <span class="tok-f">var</span>(--accent) <span class="tok-n">62</span>%, #<span class="tok-n">000</span>);</code></pre></div>
<p><code>color-mix</code> 的好处是「换主题时它跟着换」——如果哪天 <code>--accent</code> 从橙改成红，压暗后的填充色自动变深红。写死 <code>#8a4a12</code> 就做不到，换到别的主题时那块颜色会变成外来色。</p>
<p>压暗之后还有第二个坑：<strong>不能再配 <code>--on-brand</code>。</strong></p>
<p><code>--on-brand</code> 是按「亮底」设计的深色字——edge 给的是 <code>#1f2733</code>，editorial 给的是 <code>#1C242B</code>。那是「橙底上放深蓝灰字」的搭配，对比度算下来是达标的。但压暗后的填充是深棕深橙，再放深色字，两者糊成一片，实测对比度掉到 2:1 以下。</p>
<p>深色态的规则因此是：<strong>填充走压暗后的 token，文字一律白。</strong> 不要试图给深色态也算一个 <code>--on-brand</code>，那不是配色问题，是「深底 + 深字」根本不成立。</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>填充</th><th>文字</th></tr></thead><tbody><tr><td>浅色态 + edge</td><td><code>#f6821f</code></td><td><code>#1f2733</code>（<code>--on-brand</code>）</td></tr><tr><td>浅色态 + editorial</td><td><code>#C6A77A</code></td><td><code>#1C242B</code>（<code>--on-brand</code>）</td></tr><tr><td>浅色态 + 其余六套</td><td><code>var(--accent)</code></td><td><code>#fff</code></td></tr><tr><td>深色态（全部八套）</td><td><code>color-mix(accent 62%, #000)</code></td><td><code>#fff</code></td></tr></tbody></table></div>
<h3 id="白字为什么不总是够"><a class="h-anchor" href="#白字为什么不总是够">#</a>白字为什么不总是够</h3>
<p>「填充上放白字」听起来最保险，但白字在橙底上只有 2.58:1。WCAG AA 对大字号要求 3:1，正文要求 4.5:1，2.58 两条都不够。</p>
<p>这就是 <code>--on-brand</code> 存在的唯一理由：<strong>某些品牌的橙色，白字读不清，必须换深色字。</strong> 判断方法不是看眼睛，是算：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 相对亮度 → 对比度，标准公式，别自己简化</span>
<span class="tok-k">const</span> lum = (hex) =&gt; {
  <span class="tok-k">const</span> [r, g, b] = hex.<span class="tok-f">match</span>(/\w\w/g).<span class="tok-f">map</span>((h) =&gt; {
    <span class="tok-k">const</span> v = <span class="tok-f">parseInt</span>(h, <span class="tok-n">16</span>) / <span class="tok-n">255</span>;
    <span class="tok-k">return</span> v &lt;= <span class="tok-n">0.03928</span> ? v / <span class="tok-n">12.92</span> : ((v + <span class="tok-n">0.055</span>) / <span class="tok-n">1.055</span>) ** <span class="tok-n">2.4</span>;
  });
  <span class="tok-k">return</span> <span class="tok-n">0.2126</span> * r + <span class="tok-n">0.7152</span> * g + <span class="tok-n">0.0722</span> * b;
};
<span class="tok-k">const</span> ratio = (a, b) =&gt; {
  <span class="tok-k">const</span> [x, y] = [<span class="tok-f">lum</span>(a), <span class="tok-f">lum</span>(b)].<span class="tok-f">sort</span>((m, n) =&gt; n - m);
  <span class="tok-k">return</span> (x + <span class="tok-n">0.05</span>) / (y + <span class="tok-n">0.05</span>);
};
<span class="tok-f">ratio</span>(<span class="tok-s">&#39;#ffffff&#39;</span>, <span class="tok-s">&#39;#f6821f&#39;</span>); <span class="tok-c">// 2.58 —— 不合格</span>
<span class="tok-f">ratio</span>(<span class="tok-s">&#39;#1f2733&#39;</span>, <span class="tok-s">&#39;#f6821f&#39;</span>); <span class="tok-c">// 6.05 —— 合格</span></code></pre></div>
<p>第二行那个 6.05 就是 <code>--on-brand</code> 取 <code>#1f2733</code> 的依据。它不是审美选择，是算出来的最小值。</p>
<h2 id="四-让失配在构建期就红"><a class="h-anchor" href="#四-让失配在构建期就红">#</a>四、让失配在构建期就红</h2>
<p>变量失配最难受的地方是「只有部分主题坏」。八套主题 × 十几处颜色 = 一百多个组合，人眼过一遍不现实。</p>
<p>本站的做法是把「什么必须有、什么可以没有」写成契约，然后双向对账：</p>
<p><strong>第一步，把 token 分成两类。</strong> 必需 9 个（<code>--bg</code> / <code>--fg</code> / <code>--card</code> / <code>--accent</code> / <code>--line</code> 那一组），可选 14 个（<code>--brand</code> / <code>--on-brand</code> / <code>--hero-*</code> 那一组）。分类写在 <code>src/theme-contract.js</code>，是唯一事实来源。</p>
<p><strong>第二步，扫消费侧。</strong> 扫描器把 <code>public/style.css</code> 里所有 <code>var(--x)</code> 抽出来，和契约表比：</p>
<ul><li>必需 token 出现在 <code>var()</code> 里 → 必须八套都定义</li><li>可选 token 出现在 <code>var()</code> 里 → <strong>调用处必须带 fallback</strong>，否则红</li></ul>
<p>第二条就是这次 bug 的判据。它不改任何样式，只检查「你写 <code>var(--brand)</code> 的时候有没有想过它是可选的」。</p>
<p><strong>第三步，算对比度。</strong> 16 组前景/背景组合全部实算，不靠肉眼、不靠设计稿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[P-015] 16 组通过 / 0 组踩线
✓ 对比度全部达标</code></pre></div>
<p>16 这个数字是「角色 × 主题态」的笛卡尔积里去重后的结果，不是「挑几组算了算」。</p>
<p>三条断言各守一个方向，缺一条就会漏：</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th><th>漏了会怎样</th></tr></thead><tbody><tr><td>契约双向对账</td><td>写了 <code>var(--x)</code> 就得有定义或用 fallback</td><td>六套主题静默失效</td></tr><tr><td>对比度实算</td><td>文字在背景上够不够</td><td>白字压在橙色上，看着能读，实测 2.58</td></tr><tr><td>皮肤文件体积</td><td>单文件 ≤ 2000 B</td><td>主题开始堆装饰，八套各自漂移</td></tr></tbody></table></div>
<p>第三条看起来和颜色无关，其实是防「用堆叠解决对比度」：一旦允许皮肤无限长，遇到读不清的地方就会加一层 <code>text-shadow</code> 或 <code>filter</code> 去糊，而不是把颜色算对。2000 字节逼着每次改动都先想「是不是该改 token 而不是加规则」。</p>
<h3 id="还有两个构建期陷阱"><a class="h-anchor" href="#还有两个构建期陷阱">#</a>还有两个构建期陷阱</h3>
<p><strong>一是 <code>THEME_IDS</code> 是派生的，不是手写的。</strong> 主题清单从资源哈希派生（<code>deriveThemeIds(ASSET_HASH)</code>），因为面板要知道每套主题的文件名带不带哈希。手写清单和实际文件漂移过一次，症状是后台提示「未知的风格」。</p>
<p><strong>二是改完 CSS 必须重跑 <code>build:sri</code> 并重启 dev。</strong> 不重跑，页面里的 <code>integrity</code> 还是旧哈希，浏览器按 SRI 拒载新 CSS——症状是整站样式全丢、<code>--bg</code> 还是上一套的纸色、几十条断言同时红。这看起来像「主题坏了」，实际是「CSS 根本没加载」。而重跑之后不重启 dev server，旧进程还会把旧哈希吐给浏览器。</p>
<p>这两条我都在同一个下午踩到过，写进了 PITFALLS。</p>
<h2 id="五-大色块一律从-token-派生"><a class="h-anchor" href="#五-大色块一律从-token-派生">#</a>五、大色块一律从 token 派生</h2>
<p>最后一条纪律，和变量失配是同一个病根的两个面。</p>
<p>项目里一度有一块紫色渐变（作者卡的头部背景），在 paper 上很好看。切到 forest（苔原绿）、plum（暮紫）、mono（终端黑白）之后，那块紫变成画面里唯一的彩色，像贴了个外来图。</p>
<p>规则因此是：<strong>占大面积的颜色（横幅、作者卡头图）不许写死色值，必须从 token 派生。</strong> 写死一组 <code>linear-gradient(#7c5cff, #4b2fd6)</code> 意味着「这块颜色和主题无关」——而设计上的意思恰好相反。</p>
<p>派生之后有个副作用要提前想：<code>--accent</code> 在八套主题里色相差异很大，同一个 <code>color-mix</code> 比例在不同主题上出来的明度不一样。60% 压在暮紫上可能还太亮，压在终端黑上可能已经没区别。所以压暗比例要在<strong>最亮的那套</strong>上标定，然后靠对比度断言兜住全部——不能每套单独调，那又回到「八份各自漂移」。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>怎么做</th><th>期望</th></tr></thead><tbody><tr><td>裸变量会不会失效</td><td>在 paper 主题下给某个块写 <code>background: var(--brand)</code></td><td>背景消失，DevTools 里该声明标为无效</td></tr><tr><td>fallback 是否生效</td><td>同一处改成 <code>var(--brand, var(--accent))</code></td><td>八套主题都有背景，色相各不相同</td></tr><tr><td>白字在品牌橙上够不够</td><td>用上面的 <code>ratio()</code> 算 <code>#fff</code> 对 <code>#f6821f</code></td><td>2.58，不合格；换 <code>#1f2733</code> 得 6.05</td></tr><tr><td>深色态有没有糊</td><td>切到深色，看填充块上的字</td><td>应是白字；出现深色字就是配错了 <code>--on-brand</code></td></tr><tr><td>契约有没有漏</td><td><code>node scripts/test-theme-contract.mjs</code></td><td>全绿；把某处 fallback 删掉应变红</td></tr><tr><td>对比度</td><td><code>npm run check:a11y</code></td><td><code>16 组通过 / 0 组踩线</code></td></tr><tr><td>皮肤体积</td><td><code>node scripts/check-size.mjs</code></td><td>每个主题文件 ≤ 2000 B</td></tr><tr><td>改了 CSS 之后</td><td><code>npm run build:sri</code> 再重启 dev</td><td>不重启会看到旧哈希被 integrity 拦掉</td></tr></tbody></table></div>', cover_body = '',
                 summary = '`--brand` 只在两套主题里定义，写成裸 `var(--brand)` 后其余六套的 `background` 整条声明在计算值阶段被判无效——不报错、不警告，`color` 还会静默继承父级颜色。修法是把降级写进变量：`var(--brand, var(--accent))`。另记两个连带坑：深色态的 `--accent` 是「能当字读」的亮色，当填充会亮成荧光板，要 `color-mix` 压暗，且压暗后不能再配 `--on-brand`；白字压在品牌橙上只有 2.58:1。', category = 'teardown',
                 published_at = '2027-03-03 01:00:00', updated_at = datetime('now')
  WHERE slug = 'theme-token-fallback';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'theme-token-fallback' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'theme-token-fallback' AND t.name = 'testing';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('placeholder-svg-200', '返回 200 的坏图片：一个正则少写一位，头像全变成 459 字节的占位图', '## 结论

站内有一处 `<img>` 请求返回了 200、`content-type: image/svg+xml`、响应体 459 字节，页面上显示的是一个灰色圆角方块。它不裂图、不进控制台、不触发 `onerror`——因为这个「坏图片」是**服务端主动返的**：图片变体取不到时，服务端回一张占位 SVG，状态码依旧是 200。

根因是一行正则：

```js
/^(.*\.(?:png|jpe?g|webp))(?:\.w(\d{3,4}))?\.(avif|webp)$/i
```

宽度段限定 **3 到 4 位数字**。而移动端头像按 32px × DPR3 算出来是 `.w96`——两位数字，整条正则不匹配，`imgVariantChain()` 返回 `null`，调用方落到 `missingImage()`。于是每张头像都变成了占位图。

三条判据能在一秒内区分「真图」和「占位图」，都不需要看图：

| 判据 | 真图 | 占位图 |
|---|---|---|
| `content-length` | 几 KB 到几十 KB | 459 |
| `content-type` | `image/webp` / `image/jpeg` | `image/svg+xml` |
| `x-img-missing` | 无 | `1` |

第三条是我们自己加的头。没有它，这一层错误只能靠体积猜。

## 一、为什么坏图片要返回 200

先把设计说清，否则「为什么不用 404」这个问题会绕回来。

图片来源有三种：R2 里的原图、按需生成的变体（`.w480.webp`）、外链。任何一环失败，浏览器拿到的都是「一个空 `<img>`」，结果是裂图图标 + 页面布局跳动（`<img>` 有宽高时才不跳，而宽高恰恰是拿不到图时最容易缺的信息）。

所以服务端选择返回一张**已知尺寸的占位图**：

```js
function missingImage(reason = ''missing'') {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="480">…</svg>`;
  return new Response(svg, {
    headers: {
      ''content-type'': ''image/svg+xml; charset=utf-8'',
      ''cache-control'': ''no-store'',
      ''x-img-missing'': ''1'',
      ''x-robots-tag'': ''noindex'',
    },
  });
}
```

三个头各有分工：`cache-control: no-store` 防止这张占位图被边缘缓存顶上几小时（修好之后用户还看到灰块）；`x-robots-tag: noindex` 防止搜索引擎把占位图收进图片索引；`x-img-missing: 1` 是给人和脚本看的，状态码 200 说明不了任何事。

这个设计本身是对的。代价是**排错时少了一个信号**：浏览器、CDN、日志都看到 200，谁都不会报警。

## 二、459 这个数字是怎么暴露问题的

发现过程很偶然：我在看一个页面的传输体积，发现某个 32px 的头像请求占了 459 字节，`content-type` 是 SVG。

如果只看「页面有没有图」，永远发现不了——占位图也是图。如果只看状态码，也发现不了。真正让我起疑的是**同一个页面里所有头像都是 459 字节**，一个字节都不差。真图的体积不会这么整齐。

复现只要一条命令，用任意不存在的 key：

```bash
curl -sD - -o /tmp/x "https://<你的站>/img/nonexistent-key.webp"
```

```text
HTTP/1.1 200 OK
Content-Type: image/svg+xml; charset=utf-8
Content-Length: 459
x-img-missing: 1
cf-cache-status: DYNAMIC
```

`cf-cache-status: DYNAMIC` 是 `no-store` 的直接后果——它连边缘缓存都不进，每次回源。所以这张占位图还会在 `Server-Timing` 里额外算一次 Worker 时间；页面上有二十张头像时，那是二十次回源。

## 三、正则少一位，坏在「整条不匹配」

`imgVariantChain()` 的职责是把一个请求路径拆成「降级链」：浏览器要 avif，先把 webp 排进候选；宽度不匹配时退到全尺寸。拆不出来就返回 `null`。

```js
export function imgVariantChain(path) {
  const m = /^(.*\.(?:png|jpe?g|webp))(?:\.w(\d{3,4}))?\.(avif|webp)$/i.exec(path);
  if (!m) return null;   // ← .w96 在这里就被判死
  const base = m[1];
  const width = m[2] || '''';
  const want = m[3].toLowerCase();
  …
}
```

`.w(\d{3,4})` 的意思是「w 后面跟 3 位或 4 位数字」。这是按当时已知的变体宽度写的：480 / 768 / 1024 / 1440。四档全是 3 到 4 位。

后来头像改成按显示尺寸生成变体，`32 × DPR3 = 96`，两位。整条正则从 `\.w96` 那里就不匹配了——不是「宽度取不到」，是**整个 `exec` 返回 `null`**。所以后续所有降级逻辑（换格式、退全尺寸）全部没有机会跑。

这里有个容易被忽略的层级问题：如果当时写成「取不到宽度就退到全尺寸原图」，`.w96` 最多表现为「多传了一张大图」。但代码走的是「拆不出来 → 返回 null → 调用方认作图片缺失」，一步跳到最坏结果。

两种失败的差别值得记住：

| 失败位置 | 表现 | 严重度 |
|---|---|---|
| 宽度段不匹配，但能识别出基础路径 | 退到全尺寸原图，体积大 | 性能问题 |
| 整个正则不匹配，返回 null | 占位图，图片「没了」 | 功能问题 |

第二种是我实际写出来的。

## 四、两种失败长得一模一样

现在回到最麻烦的部分。占位图有两条触发路径：

| 路径 | 触发条件 | 真实原因 |
|---|---|---|
| `missingImage(''r2-error'')` | R2 读取出错 | 存储侧故障、绑定配错 |
| `missingImage()` | 变体链为 null，或对象不存在 | URL 拼错、正则不匹配、变体没生成 |

两者返回**完全相同**的 459 字节 SVG、相同的头。线上日志里只有 200 和 459，看不出是哪一条。

这就是「同类错误必须带可区分的信号」的具体案例。加 `x-img-missing` 的时候我只想着「标出这是占位图」，没想到下一步：**占位图的原因也需要编码**。现在要补的方向是把 reason 写进头（`x-img-missing: r2-error` / `chain-null` / `no-object`），一行改动，把三种原因分开。

## 五、断言为什么没抓到

比 bug 更值得记的是：图片相关的断言有几十条，全绿，没有一条发现所有头像都变成了占位图。原因很朴素——那些断言检查的是**属性存在**：

```js
// 当时的断言形状（大意）
ok(''正文图有 srcset'', /<img[^>]+srcset=/.test(html));
ok(''正文图有 alt'', /<img[^>]+alt="/.test(html));
ok(''正文图有 width/height'', /<img[^>]+\bwidth="\d+"/.test(html));
```

三条都能在「图片是占位图」的情况下通过：占位图也是 `<img>`，也有 `srcset`（由调用方拼的）、也有 `alt`、也有宽高。断言守的是「HTML 结构对不对」，不是「服务端返的字节对不对」。

这是最标准的假绿形态之一：**判据只等价于一个更弱的东西。** 「有 srcset 属性」不等于「变体链能解析」，而后者才是这次坏掉的东西。

补法不是把这三条改长，是加一条独立判据：**对任意一张站内图发一次请求，读 `content-length` 与 `x-img-missing`**。

```js
const r = await fetch(`${ORIGIN}/img/${key}`);
const len = Number(r.headers.get(''content-length''));
ok(''站内图不是占位图'', r.headers.get(''x-img-missing'') === null && len > 2000);
```

`len > 2000` 这个阈值不是拍的：最小的真实变体是 96px 宽的头像，webp 编码后约 1.4 KB；459 那张占位 SVG 是 0.45 KB。取 2000 留了足够间隙，又不可能被占位图蒙过。两个条件一起用是因为任意单个都可能被将来的形态绕过——只看头，某天有人删了那个头就失效；只看体积，某天占位图加上说明文字就变大了。

## 六、顺带发现的第二件事：`avatarSrc` 的尺寸参数对本站图无效

查这个问题时顺手量了头像的真实体积：一张 256×256 的 PNG 原图 **14.2 KB**，显示尺寸 32×32。

调用处写的是 `avatarSrc(url, 32)`，语义是「给我一张 32px 的」。它对 GitHub 头像有效——那个函数会把 `?s=32` 拼进 URL，GitHub 返回 32×32。但对本站 `/img/` 下的图**完全无效**：`avatarSrc` 不参与本站图的分支，服务端也没有转码能力，直接把原图吐出来。

于是同一行代码在两种来源上语义不同，没有任何提示。这类「参数在某些分支上被静默忽略」的函数，比抛错的函数更难查。

当时的选项有两个：

| 方案 | 代价 |
|---|---|
| 给 `/img/` 补一层按需转码 | 要引入图像处理依赖，Worker 里跑 sharp 不现实，得靠排队或外部服务 |
| 把 20px 的圆形头像换成首字母砖 | 丢掉作者头像，视觉上损失 |

最后选了中间路线：头像改 32px 显示（原 48），加 `fetchpriority="low"`，先把首屏影响降下来；14.2 KB 那张原图的问题挂起。这条「没解决」必须写在正文里——它是这轮改动里唯一明确的欠账。

## 七、修复顺序

如果只做一件事，做第三节那条正则：`\d{3,4}` → `\d{2,4}`。一行，把所有头像变回真图。

但正确的顺序是先加观测再改：

1. 先给 `missingImage()` 加 reason 头，让占位图自己说明原因
2. 再加「站内图不是占位图」这条断言，跑一次，确认它现在红
3. 然后改正则，看着它绿

顺序颠倒的后果是「改完不知道是不是真的好了」——没有观测时，你只能靠刷新页面看头像有没有出来，而移动端 96px 那档在桌面根本不会请求。

## 怎么自己验一遍

| 要验的事 | 命令 / 动作 | 期望 |
|---|---|---|
| 占位图的三个特征 | `curl -sD - -o /tmp/x https://<站>/img/nonexistent.webp` | 200 + `image/svg+xml` + `459` + `x-img-missing: 1` |
| 真实变体链是否通 | 取页面上一张真图的 `srcset`，逐个请求 | 每个都 `content-type: image/webp` 且体积 > 2 KB |
| 两位宽度的变体 | 直接请求 `/img/<key>.w96.webp` | 修好后应是 webp 真图，不再是 459 |
| 断言是否真能抓 | 把 `\d{2,4}` 改回 `\d{3,4}` | 「站内图不是占位图」必须红 |
| 占位图不进缓存 | 连打两次看 `cf-cache-status` | 都是 `DYNAMIC`，不是 `HIT` |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>站内有一处 <code>&lt;img&gt;</code> 请求返回了 200、<code>content-type: image/svg+xml</code>、响应体 459 字节，页面上显示的是一个灰色圆角方块。它不裂图、不进控制台、不触发 <code>onerror</code>——因为这个「坏图片」是<strong>服务端主动返的</strong>：图片变体取不到时，服务端回一张占位 SVG，状态码依旧是 200。</p>
<p>根因是一行正则：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">/^(.*\.(?:png|jpe?g|webp))(?:\.<span class="tok-f">w</span>(\d{<span class="tok-n">3</span>,<span class="tok-n">4</span>}))?\.(avif|webp)$/i</code></pre></div>
<p>宽度段限定 <strong>3 到 4 位数字</strong>。而移动端头像按 32px × DPR3 算出来是 <code>.w96</code>——两位数字，整条正则不匹配，<code>imgVariantChain()</code> 返回 <code>null</code>，调用方落到 <code>missingImage()</code>。于是每张头像都变成了占位图。</p>
<p>三条判据能在一秒内区分「真图」和「占位图」，都不需要看图：</p>
<div class="table-wrap"><table><thead><tr><th>判据</th><th>真图</th><th>占位图</th></tr></thead><tbody><tr><td><code>content-length</code></td><td>几 KB 到几十 KB</td><td>459</td></tr><tr><td><code>content-type</code></td><td><code>image/webp</code> / <code>image/jpeg</code></td><td><code>image/svg+xml</code></td></tr><tr><td><code>x-img-missing</code></td><td>无</td><td><code>1</code></td></tr></tbody></table></div>
<p>第三条是我们自己加的头。没有它，这一层错误只能靠体积猜。</p>
<h2 id="一-为什么坏图片要返回-200"><a class="h-anchor" href="#一-为什么坏图片要返回-200">#</a>一、为什么坏图片要返回 200</h2>
<p>先把设计说清，否则「为什么不用 404」这个问题会绕回来。</p>
<p>图片来源有三种：R2 里的原图、按需生成的变体（<code>.w480.webp</code>）、外链。任何一环失败，浏览器拿到的都是「一个空 <code>&lt;img&gt;</code>」，结果是裂图图标 + 页面布局跳动（<code>&lt;img&gt;</code> 有宽高时才不跳，而宽高恰恰是拿不到图时最容易缺的信息）。</p>
<p>所以服务端选择返回一张<strong>已知尺寸的占位图</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">missingImage</span>(reason = <span class="tok-s">&#39;missing&#39;</span>) {
  <span class="tok-k">const</span> svg = <span class="tok-s">`&lt;svg xmlns=&quot;http://www.w3.org/2000/svg&quot; width=&quot;480&quot; height=&quot;480&quot;&gt;…&lt;/svg&gt;`</span>;
  <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(svg, {
    headers: {
      <span class="tok-s">&#39;content-type&#39;</span>: <span class="tok-s">&#39;image/svg+xml; charset=utf-8&#39;</span>,
      <span class="tok-s">&#39;cache-control&#39;</span>: <span class="tok-s">&#39;no-store&#39;</span>,
      <span class="tok-s">&#39;x-img-missing&#39;</span>: <span class="tok-s">&#39;1&#39;</span>,
      <span class="tok-s">&#39;x-robots-tag&#39;</span>: <span class="tok-s">&#39;noindex&#39;</span>,
    },
  });
}</code></pre></div>
<p>三个头各有分工：<code>cache-control: no-store</code> 防止这张占位图被边缘缓存顶上几小时（修好之后用户还看到灰块）；<code>x-robots-tag: noindex</code> 防止搜索引擎把占位图收进图片索引；<code>x-img-missing: 1</code> 是给人和脚本看的，状态码 200 说明不了任何事。</p>
<p>这个设计本身是对的。代价是<strong>排错时少了一个信号</strong>：浏览器、CDN、日志都看到 200，谁都不会报警。</p>
<h2 id="二-459-这个数字是怎么暴露问题的"><a class="h-anchor" href="#二-459-这个数字是怎么暴露问题的">#</a>二、459 这个数字是怎么暴露问题的</h2>
<p>发现过程很偶然：我在看一个页面的传输体积，发现某个 32px 的头像请求占了 459 字节，<code>content-type</code> 是 SVG。</p>
<p>如果只看「页面有没有图」，永远发现不了——占位图也是图。如果只看状态码，也发现不了。真正让我起疑的是<strong>同一个页面里所有头像都是 459 字节</strong>，一个字节都不差。真图的体积不会这么整齐。</p>
<p>复现只要一条命令，用任意不存在的 key：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -sD - -o /tmp/x <span class="tok-s">&quot;https://&lt;你的站&gt;/img/nonexistent-key.webp&quot;</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">HTTP/1.1 200 OK
Content-Type: image/svg+xml; charset=utf-8
Content-Length: 459
x-img-missing: 1
cf-cache-status: DYNAMIC</code></pre></div>
<p><code>cf-cache-status: DYNAMIC</code> 是 <code>no-store</code> 的直接后果——它连边缘缓存都不进，每次回源。所以这张占位图还会在 <code>Server-Timing</code> 里额外算一次 Worker 时间；页面上有二十张头像时，那是二十次回源。</p>
<h2 id="三-正则少一位-坏在-整条不匹配"><a class="h-anchor" href="#三-正则少一位-坏在-整条不匹配">#</a>三、正则少一位，坏在「整条不匹配」</h2>
<p><code>imgVariantChain()</code> 的职责是把一个请求路径拆成「降级链」：浏览器要 avif，先把 webp 排进候选；宽度不匹配时退到全尺寸。拆不出来就返回 <code>null</code>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">imgVariantChain</span>(path) {
  <span class="tok-k">const</span> m = /^(.*\.(?:png|jpe?g|webp))(?:\.<span class="tok-f">w</span>(\d{<span class="tok-n">3</span>,<span class="tok-n">4</span>}))?\.(avif|webp)$/i.<span class="tok-f">exec</span>(path);
  <span class="tok-k">if</span> (!m) <span class="tok-k">return</span> <span class="tok-k">null</span>;   <span class="tok-c">// ← .w96 在这里就被判死</span>
  <span class="tok-k">const</span> base = m[<span class="tok-n">1</span>];
  <span class="tok-k">const</span> width = m[<span class="tok-n">2</span>] || <span class="tok-s">&#39;&#39;</span>;
  <span class="tok-k">const</span> want = m[<span class="tok-n">3</span>].<span class="tok-f">toLowerCase</span>();
  …
}</code></pre></div>
<p><code>.w(\d{3,4})</code> 的意思是「w 后面跟 3 位或 4 位数字」。这是按当时已知的变体宽度写的：480 / 768 / 1024 / 1440。四档全是 3 到 4 位。</p>
<p>后来头像改成按显示尺寸生成变体，<code>32 × DPR3 = 96</code>，两位。整条正则从 <code>\.w96</code> 那里就不匹配了——不是「宽度取不到」，是<strong>整个 <code>exec</code> 返回 <code>null</code></strong>。所以后续所有降级逻辑（换格式、退全尺寸）全部没有机会跑。</p>
<p>这里有个容易被忽略的层级问题：如果当时写成「取不到宽度就退到全尺寸原图」，<code>.w96</code> 最多表现为「多传了一张大图」。但代码走的是「拆不出来 → 返回 null → 调用方认作图片缺失」，一步跳到最坏结果。</p>
<p>两种失败的差别值得记住：</p>
<div class="table-wrap"><table><thead><tr><th>失败位置</th><th>表现</th><th>严重度</th></tr></thead><tbody><tr><td>宽度段不匹配，但能识别出基础路径</td><td>退到全尺寸原图，体积大</td><td>性能问题</td></tr><tr><td>整个正则不匹配，返回 null</td><td>占位图，图片「没了」</td><td>功能问题</td></tr></tbody></table></div>
<p>第二种是我实际写出来的。</p>
<h2 id="四-两种失败长得一模一样"><a class="h-anchor" href="#四-两种失败长得一模一样">#</a>四、两种失败长得一模一样</h2>
<p>现在回到最麻烦的部分。占位图有两条触发路径：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>触发条件</th><th>真实原因</th></tr></thead><tbody><tr><td><code>missingImage(&#39;r2-error&#39;)</code></td><td>R2 读取出错</td><td>存储侧故障、绑定配错</td></tr><tr><td><code>missingImage()</code></td><td>变体链为 null，或对象不存在</td><td>URL 拼错、正则不匹配、变体没生成</td></tr></tbody></table></div>
<p>两者返回<strong>完全相同</strong>的 459 字节 SVG、相同的头。线上日志里只有 200 和 459，看不出是哪一条。</p>
<p>这就是「同类错误必须带可区分的信号」的具体案例。加 <code>x-img-missing</code> 的时候我只想着「标出这是占位图」，没想到下一步：<strong>占位图的原因也需要编码</strong>。现在要补的方向是把 reason 写进头（<code>x-img-missing: r2-error</code> / <code>chain-null</code> / <code>no-object</code>），一行改动，把三种原因分开。</p>
<h2 id="五-断言为什么没抓到"><a class="h-anchor" href="#五-断言为什么没抓到">#</a>五、断言为什么没抓到</h2>
<p>比 bug 更值得记的是：图片相关的断言有几十条，全绿，没有一条发现所有头像都变成了占位图。原因很朴素——那些断言检查的是<strong>属性存在</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 当时的断言形状（大意）</span>
<span class="tok-f">ok</span>(<span class="tok-s">&#39;正文图有 srcset&#39;</span>, /&lt;img[^&gt;]+srcset=/.<span class="tok-f">test</span>(html));
<span class="tok-f">ok</span>(<span class="tok-s">&#39;正文图有 alt&#39;</span>, /&lt;img[^&gt;]+alt=&quot;/.<span class="tok-f">test</span>(html));
<span class="tok-f">ok</span>(<span class="tok-s">&#39;正文图有 width/height&#39;</span>, /&lt;img[^&gt;]+\bwidth=<span class="tok-s">&quot;\d+&quot;</span>/.<span class="tok-f">test</span>(html));</code></pre></div>
<p>三条都能在「图片是占位图」的情况下通过：占位图也是 <code>&lt;img&gt;</code>，也有 <code>srcset</code>（由调用方拼的）、也有 <code>alt</code>、也有宽高。断言守的是「HTML 结构对不对」，不是「服务端返的字节对不对」。</p>
<p>这是最标准的假绿形态之一：<strong>判据只等价于一个更弱的东西。</strong> 「有 srcset 属性」不等于「变体链能解析」，而后者才是这次坏掉的东西。</p>
<p>补法不是把这三条改长，是加一条独立判据：<strong>对任意一张站内图发一次请求，读 <code>content-length</code> 与 <code>x-img-missing</code></strong>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> r = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">`${ORIGIN}/img/${key}`</span>);
<span class="tok-k">const</span> len = <span class="tok-f">Number</span>(r.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;content-length&#39;</span>));
<span class="tok-f">ok</span>(<span class="tok-s">&#39;站内图不是占位图&#39;</span>, r.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;x-img-missing&#39;</span>) === <span class="tok-k">null</span> &amp;&amp; len &gt; <span class="tok-n">2000</span>);</code></pre></div>
<p><code>len &gt; 2000</code> 这个阈值不是拍的：最小的真实变体是 96px 宽的头像，webp 编码后约 1.4 KB；459 那张占位 SVG 是 0.45 KB。取 2000 留了足够间隙，又不可能被占位图蒙过。两个条件一起用是因为任意单个都可能被将来的形态绕过——只看头，某天有人删了那个头就失效；只看体积，某天占位图加上说明文字就变大了。</p>
<h2 id="六-顺带发现的第二件事-avatarsrc-的尺寸参数对本站图无效"><a class="h-anchor" href="#六-顺带发现的第二件事-avatarsrc-的尺寸参数对本站图无效">#</a>六、顺带发现的第二件事：<code>avatarSrc</code> 的尺寸参数对本站图无效</h2>
<p>查这个问题时顺手量了头像的真实体积：一张 256×256 的 PNG 原图 <strong>14.2 KB</strong>，显示尺寸 32×32。</p>
<p>调用处写的是 <code>avatarSrc(url, 32)</code>，语义是「给我一张 32px 的」。它对 GitHub 头像有效——那个函数会把 <code>?s=32</code> 拼进 URL，GitHub 返回 32×32。但对本站 <code>/img/</code> 下的图<strong>完全无效</strong>：<code>avatarSrc</code> 不参与本站图的分支，服务端也没有转码能力，直接把原图吐出来。</p>
<p>于是同一行代码在两种来源上语义不同，没有任何提示。这类「参数在某些分支上被静默忽略」的函数，比抛错的函数更难查。</p>
<p>当时的选项有两个：</p>
<div class="table-wrap"><table><thead><tr><th>方案</th><th>代价</th></tr></thead><tbody><tr><td>给 <code>/img/</code> 补一层按需转码</td><td>要引入图像处理依赖，Worker 里跑 sharp 不现实，得靠排队或外部服务</td></tr><tr><td>把 20px 的圆形头像换成首字母砖</td><td>丢掉作者头像，视觉上损失</td></tr></tbody></table></div>
<p>最后选了中间路线：头像改 32px 显示（原 48），加 <code>fetchpriority=&quot;low&quot;</code>，先把首屏影响降下来；14.2 KB 那张原图的问题挂起。这条「没解决」必须写在正文里——它是这轮改动里唯一明确的欠账。</p>
<h2 id="七-修复顺序"><a class="h-anchor" href="#七-修复顺序">#</a>七、修复顺序</h2>
<p>如果只做一件事，做第三节那条正则：<code>\d{3,4}</code> → <code>\d{2,4}</code>。一行，把所有头像变回真图。</p>
<p>但正确的顺序是先加观测再改：</p>
<ol><li>先给 <code>missingImage()</code> 加 reason 头，让占位图自己说明原因</li><li>再加「站内图不是占位图」这条断言，跑一次，确认它现在红</li><li>然后改正则，看着它绿</li></ol>
<p>顺序颠倒的后果是「改完不知道是不是真的好了」——没有观测时，你只能靠刷新页面看头像有没有出来，而移动端 96px 那档在桌面根本不会请求。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令 / 动作</th><th>期望</th></tr></thead><tbody><tr><td>占位图的三个特征</td><td><code>curl -sD - -o /tmp/x https://&lt;站&gt;/img/nonexistent.webp</code></td><td>200 + <code>image/svg+xml</code> + <code>459</code> + <code>x-img-missing: 1</code></td></tr><tr><td>真实变体链是否通</td><td>取页面上一张真图的 <code>srcset</code>，逐个请求</td><td>每个都 <code>content-type: image/webp</code> 且体积 &gt; 2 KB</td></tr><tr><td>两位宽度的变体</td><td>直接请求 <code>/img/&lt;key&gt;.w96.webp</code></td><td>修好后应是 webp 真图，不再是 459</td></tr><tr><td>断言是否真能抓</td><td>把 <code>\d{2,4}</code> 改回 <code>\d{3,4}</code></td><td>「站内图不是占位图」必须红</td></tr><tr><td>占位图不进缓存</td><td>连打两次看 <code>cf-cache-status</code></td><td>都是 <code>DYNAMIC</code>，不是 <code>HIT</code></td></tr></tbody></table></div>', '', 'log', '宽变体的正则写成 `\.w(\d{3,4})`，而 32px × DPR3 算出的是 `.w96` —— 整条正则不匹配，`imgVariantChain()` 返回 null，服务端按「图片缺失」回了占位 SVG：状态码 200、459 字节、`x-img-missing: 1`。不裂图、不进控制台，几十条图片断言全绿（它们只查 srcset 属性在不在）。附三条一秒分辨真图的判据、两种失败同形的观测缺口，以及 14.2KB 原图这笔没还的账。',
        '', 0, 0, 0, 1, '2027-03-06 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '返回 200 的坏图片：一个正则少写一位，头像全变成 459 字节的占位图', content = '## 结论

站内有一处 `<img>` 请求返回了 200、`content-type: image/svg+xml`、响应体 459 字节，页面上显示的是一个灰色圆角方块。它不裂图、不进控制台、不触发 `onerror`——因为这个「坏图片」是**服务端主动返的**：图片变体取不到时，服务端回一张占位 SVG，状态码依旧是 200。

根因是一行正则：

```js
/^(.*\.(?:png|jpe?g|webp))(?:\.w(\d{3,4}))?\.(avif|webp)$/i
```

宽度段限定 **3 到 4 位数字**。而移动端头像按 32px × DPR3 算出来是 `.w96`——两位数字，整条正则不匹配，`imgVariantChain()` 返回 `null`，调用方落到 `missingImage()`。于是每张头像都变成了占位图。

三条判据能在一秒内区分「真图」和「占位图」，都不需要看图：

| 判据 | 真图 | 占位图 |
|---|---|---|
| `content-length` | 几 KB 到几十 KB | 459 |
| `content-type` | `image/webp` / `image/jpeg` | `image/svg+xml` |
| `x-img-missing` | 无 | `1` |

第三条是我们自己加的头。没有它，这一层错误只能靠体积猜。

## 一、为什么坏图片要返回 200

先把设计说清，否则「为什么不用 404」这个问题会绕回来。

图片来源有三种：R2 里的原图、按需生成的变体（`.w480.webp`）、外链。任何一环失败，浏览器拿到的都是「一个空 `<img>`」，结果是裂图图标 + 页面布局跳动（`<img>` 有宽高时才不跳，而宽高恰恰是拿不到图时最容易缺的信息）。

所以服务端选择返回一张**已知尺寸的占位图**：

```js
function missingImage(reason = ''missing'') {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="480">…</svg>`;
  return new Response(svg, {
    headers: {
      ''content-type'': ''image/svg+xml; charset=utf-8'',
      ''cache-control'': ''no-store'',
      ''x-img-missing'': ''1'',
      ''x-robots-tag'': ''noindex'',
    },
  });
}
```

三个头各有分工：`cache-control: no-store` 防止这张占位图被边缘缓存顶上几小时（修好之后用户还看到灰块）；`x-robots-tag: noindex` 防止搜索引擎把占位图收进图片索引；`x-img-missing: 1` 是给人和脚本看的，状态码 200 说明不了任何事。

这个设计本身是对的。代价是**排错时少了一个信号**：浏览器、CDN、日志都看到 200，谁都不会报警。

## 二、459 这个数字是怎么暴露问题的

发现过程很偶然：我在看一个页面的传输体积，发现某个 32px 的头像请求占了 459 字节，`content-type` 是 SVG。

如果只看「页面有没有图」，永远发现不了——占位图也是图。如果只看状态码，也发现不了。真正让我起疑的是**同一个页面里所有头像都是 459 字节**，一个字节都不差。真图的体积不会这么整齐。

复现只要一条命令，用任意不存在的 key：

```bash
curl -sD - -o /tmp/x "https://<你的站>/img/nonexistent-key.webp"
```

```text
HTTP/1.1 200 OK
Content-Type: image/svg+xml; charset=utf-8
Content-Length: 459
x-img-missing: 1
cf-cache-status: DYNAMIC
```

`cf-cache-status: DYNAMIC` 是 `no-store` 的直接后果——它连边缘缓存都不进，每次回源。所以这张占位图还会在 `Server-Timing` 里额外算一次 Worker 时间；页面上有二十张头像时，那是二十次回源。

## 三、正则少一位，坏在「整条不匹配」

`imgVariantChain()` 的职责是把一个请求路径拆成「降级链」：浏览器要 avif，先把 webp 排进候选；宽度不匹配时退到全尺寸。拆不出来就返回 `null`。

```js
export function imgVariantChain(path) {
  const m = /^(.*\.(?:png|jpe?g|webp))(?:\.w(\d{3,4}))?\.(avif|webp)$/i.exec(path);
  if (!m) return null;   // ← .w96 在这里就被判死
  const base = m[1];
  const width = m[2] || '''';
  const want = m[3].toLowerCase();
  …
}
```

`.w(\d{3,4})` 的意思是「w 后面跟 3 位或 4 位数字」。这是按当时已知的变体宽度写的：480 / 768 / 1024 / 1440。四档全是 3 到 4 位。

后来头像改成按显示尺寸生成变体，`32 × DPR3 = 96`，两位。整条正则从 `\.w96` 那里就不匹配了——不是「宽度取不到」，是**整个 `exec` 返回 `null`**。所以后续所有降级逻辑（换格式、退全尺寸）全部没有机会跑。

这里有个容易被忽略的层级问题：如果当时写成「取不到宽度就退到全尺寸原图」，`.w96` 最多表现为「多传了一张大图」。但代码走的是「拆不出来 → 返回 null → 调用方认作图片缺失」，一步跳到最坏结果。

两种失败的差别值得记住：

| 失败位置 | 表现 | 严重度 |
|---|---|---|
| 宽度段不匹配，但能识别出基础路径 | 退到全尺寸原图，体积大 | 性能问题 |
| 整个正则不匹配，返回 null | 占位图，图片「没了」 | 功能问题 |

第二种是我实际写出来的。

## 四、两种失败长得一模一样

现在回到最麻烦的部分。占位图有两条触发路径：

| 路径 | 触发条件 | 真实原因 |
|---|---|---|
| `missingImage(''r2-error'')` | R2 读取出错 | 存储侧故障、绑定配错 |
| `missingImage()` | 变体链为 null，或对象不存在 | URL 拼错、正则不匹配、变体没生成 |

两者返回**完全相同**的 459 字节 SVG、相同的头。线上日志里只有 200 和 459，看不出是哪一条。

这就是「同类错误必须带可区分的信号」的具体案例。加 `x-img-missing` 的时候我只想着「标出这是占位图」，没想到下一步：**占位图的原因也需要编码**。现在要补的方向是把 reason 写进头（`x-img-missing: r2-error` / `chain-null` / `no-object`），一行改动，把三种原因分开。

## 五、断言为什么没抓到

比 bug 更值得记的是：图片相关的断言有几十条，全绿，没有一条发现所有头像都变成了占位图。原因很朴素——那些断言检查的是**属性存在**：

```js
// 当时的断言形状（大意）
ok(''正文图有 srcset'', /<img[^>]+srcset=/.test(html));
ok(''正文图有 alt'', /<img[^>]+alt="/.test(html));
ok(''正文图有 width/height'', /<img[^>]+\bwidth="\d+"/.test(html));
```

三条都能在「图片是占位图」的情况下通过：占位图也是 `<img>`，也有 `srcset`（由调用方拼的）、也有 `alt`、也有宽高。断言守的是「HTML 结构对不对」，不是「服务端返的字节对不对」。

这是最标准的假绿形态之一：**判据只等价于一个更弱的东西。** 「有 srcset 属性」不等于「变体链能解析」，而后者才是这次坏掉的东西。

补法不是把这三条改长，是加一条独立判据：**对任意一张站内图发一次请求，读 `content-length` 与 `x-img-missing`**。

```js
const r = await fetch(`${ORIGIN}/img/${key}`);
const len = Number(r.headers.get(''content-length''));
ok(''站内图不是占位图'', r.headers.get(''x-img-missing'') === null && len > 2000);
```

`len > 2000` 这个阈值不是拍的：最小的真实变体是 96px 宽的头像，webp 编码后约 1.4 KB；459 那张占位 SVG 是 0.45 KB。取 2000 留了足够间隙，又不可能被占位图蒙过。两个条件一起用是因为任意单个都可能被将来的形态绕过——只看头，某天有人删了那个头就失效；只看体积，某天占位图加上说明文字就变大了。

## 六、顺带发现的第二件事：`avatarSrc` 的尺寸参数对本站图无效

查这个问题时顺手量了头像的真实体积：一张 256×256 的 PNG 原图 **14.2 KB**，显示尺寸 32×32。

调用处写的是 `avatarSrc(url, 32)`，语义是「给我一张 32px 的」。它对 GitHub 头像有效——那个函数会把 `?s=32` 拼进 URL，GitHub 返回 32×32。但对本站 `/img/` 下的图**完全无效**：`avatarSrc` 不参与本站图的分支，服务端也没有转码能力，直接把原图吐出来。

于是同一行代码在两种来源上语义不同，没有任何提示。这类「参数在某些分支上被静默忽略」的函数，比抛错的函数更难查。

当时的选项有两个：

| 方案 | 代价 |
|---|---|
| 给 `/img/` 补一层按需转码 | 要引入图像处理依赖，Worker 里跑 sharp 不现实，得靠排队或外部服务 |
| 把 20px 的圆形头像换成首字母砖 | 丢掉作者头像，视觉上损失 |

最后选了中间路线：头像改 32px 显示（原 48），加 `fetchpriority="low"`，先把首屏影响降下来；14.2 KB 那张原图的问题挂起。这条「没解决」必须写在正文里——它是这轮改动里唯一明确的欠账。

## 七、修复顺序

如果只做一件事，做第三节那条正则：`\d{3,4}` → `\d{2,4}`。一行，把所有头像变回真图。

但正确的顺序是先加观测再改：

1. 先给 `missingImage()` 加 reason 头，让占位图自己说明原因
2. 再加「站内图不是占位图」这条断言，跑一次，确认它现在红
3. 然后改正则，看着它绿

顺序颠倒的后果是「改完不知道是不是真的好了」——没有观测时，你只能靠刷新页面看头像有没有出来，而移动端 96px 那档在桌面根本不会请求。

## 怎么自己验一遍

| 要验的事 | 命令 / 动作 | 期望 |
|---|---|---|
| 占位图的三个特征 | `curl -sD - -o /tmp/x https://<站>/img/nonexistent.webp` | 200 + `image/svg+xml` + `459` + `x-img-missing: 1` |
| 真实变体链是否通 | 取页面上一张真图的 `srcset`，逐个请求 | 每个都 `content-type: image/webp` 且体积 > 2 KB |
| 两位宽度的变体 | 直接请求 `/img/<key>.w96.webp` | 修好后应是 webp 真图，不再是 459 |
| 断言是否真能抓 | 把 `\d{2,4}` 改回 `\d{3,4}` | 「站内图不是占位图」必须红 |
| 占位图不进缓存 | 连打两次看 `cf-cache-status` | 都是 `DYNAMIC`，不是 `HIT` |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>站内有一处 <code>&lt;img&gt;</code> 请求返回了 200、<code>content-type: image/svg+xml</code>、响应体 459 字节，页面上显示的是一个灰色圆角方块。它不裂图、不进控制台、不触发 <code>onerror</code>——因为这个「坏图片」是<strong>服务端主动返的</strong>：图片变体取不到时，服务端回一张占位 SVG，状态码依旧是 200。</p>
<p>根因是一行正则：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">/^(.*\.(?:png|jpe?g|webp))(?:\.<span class="tok-f">w</span>(\d{<span class="tok-n">3</span>,<span class="tok-n">4</span>}))?\.(avif|webp)$/i</code></pre></div>
<p>宽度段限定 <strong>3 到 4 位数字</strong>。而移动端头像按 32px × DPR3 算出来是 <code>.w96</code>——两位数字，整条正则不匹配，<code>imgVariantChain()</code> 返回 <code>null</code>，调用方落到 <code>missingImage()</code>。于是每张头像都变成了占位图。</p>
<p>三条判据能在一秒内区分「真图」和「占位图」，都不需要看图：</p>
<div class="table-wrap"><table><thead><tr><th>判据</th><th>真图</th><th>占位图</th></tr></thead><tbody><tr><td><code>content-length</code></td><td>几 KB 到几十 KB</td><td>459</td></tr><tr><td><code>content-type</code></td><td><code>image/webp</code> / <code>image/jpeg</code></td><td><code>image/svg+xml</code></td></tr><tr><td><code>x-img-missing</code></td><td>无</td><td><code>1</code></td></tr></tbody></table></div>
<p>第三条是我们自己加的头。没有它，这一层错误只能靠体积猜。</p>
<h2 id="一-为什么坏图片要返回-200"><a class="h-anchor" href="#一-为什么坏图片要返回-200">#</a>一、为什么坏图片要返回 200</h2>
<p>先把设计说清，否则「为什么不用 404」这个问题会绕回来。</p>
<p>图片来源有三种：R2 里的原图、按需生成的变体（<code>.w480.webp</code>）、外链。任何一环失败，浏览器拿到的都是「一个空 <code>&lt;img&gt;</code>」，结果是裂图图标 + 页面布局跳动（<code>&lt;img&gt;</code> 有宽高时才不跳，而宽高恰恰是拿不到图时最容易缺的信息）。</p>
<p>所以服务端选择返回一张<strong>已知尺寸的占位图</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">missingImage</span>(reason = <span class="tok-s">&#39;missing&#39;</span>) {
  <span class="tok-k">const</span> svg = <span class="tok-s">`&lt;svg xmlns=&quot;http://www.w3.org/2000/svg&quot; width=&quot;480&quot; height=&quot;480&quot;&gt;…&lt;/svg&gt;`</span>;
  <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(svg, {
    headers: {
      <span class="tok-s">&#39;content-type&#39;</span>: <span class="tok-s">&#39;image/svg+xml; charset=utf-8&#39;</span>,
      <span class="tok-s">&#39;cache-control&#39;</span>: <span class="tok-s">&#39;no-store&#39;</span>,
      <span class="tok-s">&#39;x-img-missing&#39;</span>: <span class="tok-s">&#39;1&#39;</span>,
      <span class="tok-s">&#39;x-robots-tag&#39;</span>: <span class="tok-s">&#39;noindex&#39;</span>,
    },
  });
}</code></pre></div>
<p>三个头各有分工：<code>cache-control: no-store</code> 防止这张占位图被边缘缓存顶上几小时（修好之后用户还看到灰块）；<code>x-robots-tag: noindex</code> 防止搜索引擎把占位图收进图片索引；<code>x-img-missing: 1</code> 是给人和脚本看的，状态码 200 说明不了任何事。</p>
<p>这个设计本身是对的。代价是<strong>排错时少了一个信号</strong>：浏览器、CDN、日志都看到 200，谁都不会报警。</p>
<h2 id="二-459-这个数字是怎么暴露问题的"><a class="h-anchor" href="#二-459-这个数字是怎么暴露问题的">#</a>二、459 这个数字是怎么暴露问题的</h2>
<p>发现过程很偶然：我在看一个页面的传输体积，发现某个 32px 的头像请求占了 459 字节，<code>content-type</code> 是 SVG。</p>
<p>如果只看「页面有没有图」，永远发现不了——占位图也是图。如果只看状态码，也发现不了。真正让我起疑的是<strong>同一个页面里所有头像都是 459 字节</strong>，一个字节都不差。真图的体积不会这么整齐。</p>
<p>复现只要一条命令，用任意不存在的 key：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -sD - -o /tmp/x <span class="tok-s">&quot;https://&lt;你的站&gt;/img/nonexistent-key.webp&quot;</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">HTTP/1.1 200 OK
Content-Type: image/svg+xml; charset=utf-8
Content-Length: 459
x-img-missing: 1
cf-cache-status: DYNAMIC</code></pre></div>
<p><code>cf-cache-status: DYNAMIC</code> 是 <code>no-store</code> 的直接后果——它连边缘缓存都不进，每次回源。所以这张占位图还会在 <code>Server-Timing</code> 里额外算一次 Worker 时间；页面上有二十张头像时，那是二十次回源。</p>
<h2 id="三-正则少一位-坏在-整条不匹配"><a class="h-anchor" href="#三-正则少一位-坏在-整条不匹配">#</a>三、正则少一位，坏在「整条不匹配」</h2>
<p><code>imgVariantChain()</code> 的职责是把一个请求路径拆成「降级链」：浏览器要 avif，先把 webp 排进候选；宽度不匹配时退到全尺寸。拆不出来就返回 <code>null</code>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">imgVariantChain</span>(path) {
  <span class="tok-k">const</span> m = /^(.*\.(?:png|jpe?g|webp))(?:\.<span class="tok-f">w</span>(\d{<span class="tok-n">3</span>,<span class="tok-n">4</span>}))?\.(avif|webp)$/i.<span class="tok-f">exec</span>(path);
  <span class="tok-k">if</span> (!m) <span class="tok-k">return</span> <span class="tok-k">null</span>;   <span class="tok-c">// ← .w96 在这里就被判死</span>
  <span class="tok-k">const</span> base = m[<span class="tok-n">1</span>];
  <span class="tok-k">const</span> width = m[<span class="tok-n">2</span>] || <span class="tok-s">&#39;&#39;</span>;
  <span class="tok-k">const</span> want = m[<span class="tok-n">3</span>].<span class="tok-f">toLowerCase</span>();
  …
}</code></pre></div>
<p><code>.w(\d{3,4})</code> 的意思是「w 后面跟 3 位或 4 位数字」。这是按当时已知的变体宽度写的：480 / 768 / 1024 / 1440。四档全是 3 到 4 位。</p>
<p>后来头像改成按显示尺寸生成变体，<code>32 × DPR3 = 96</code>，两位。整条正则从 <code>\.w96</code> 那里就不匹配了——不是「宽度取不到」，是<strong>整个 <code>exec</code> 返回 <code>null</code></strong>。所以后续所有降级逻辑（换格式、退全尺寸）全部没有机会跑。</p>
<p>这里有个容易被忽略的层级问题：如果当时写成「取不到宽度就退到全尺寸原图」，<code>.w96</code> 最多表现为「多传了一张大图」。但代码走的是「拆不出来 → 返回 null → 调用方认作图片缺失」，一步跳到最坏结果。</p>
<p>两种失败的差别值得记住：</p>
<div class="table-wrap"><table><thead><tr><th>失败位置</th><th>表现</th><th>严重度</th></tr></thead><tbody><tr><td>宽度段不匹配，但能识别出基础路径</td><td>退到全尺寸原图，体积大</td><td>性能问题</td></tr><tr><td>整个正则不匹配，返回 null</td><td>占位图，图片「没了」</td><td>功能问题</td></tr></tbody></table></div>
<p>第二种是我实际写出来的。</p>
<h2 id="四-两种失败长得一模一样"><a class="h-anchor" href="#四-两种失败长得一模一样">#</a>四、两种失败长得一模一样</h2>
<p>现在回到最麻烦的部分。占位图有两条触发路径：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>触发条件</th><th>真实原因</th></tr></thead><tbody><tr><td><code>missingImage(&#39;r2-error&#39;)</code></td><td>R2 读取出错</td><td>存储侧故障、绑定配错</td></tr><tr><td><code>missingImage()</code></td><td>变体链为 null，或对象不存在</td><td>URL 拼错、正则不匹配、变体没生成</td></tr></tbody></table></div>
<p>两者返回<strong>完全相同</strong>的 459 字节 SVG、相同的头。线上日志里只有 200 和 459，看不出是哪一条。</p>
<p>这就是「同类错误必须带可区分的信号」的具体案例。加 <code>x-img-missing</code> 的时候我只想着「标出这是占位图」，没想到下一步：<strong>占位图的原因也需要编码</strong>。现在要补的方向是把 reason 写进头（<code>x-img-missing: r2-error</code> / <code>chain-null</code> / <code>no-object</code>），一行改动，把三种原因分开。</p>
<h2 id="五-断言为什么没抓到"><a class="h-anchor" href="#五-断言为什么没抓到">#</a>五、断言为什么没抓到</h2>
<p>比 bug 更值得记的是：图片相关的断言有几十条，全绿，没有一条发现所有头像都变成了占位图。原因很朴素——那些断言检查的是<strong>属性存在</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 当时的断言形状（大意）</span>
<span class="tok-f">ok</span>(<span class="tok-s">&#39;正文图有 srcset&#39;</span>, /&lt;img[^&gt;]+srcset=/.<span class="tok-f">test</span>(html));
<span class="tok-f">ok</span>(<span class="tok-s">&#39;正文图有 alt&#39;</span>, /&lt;img[^&gt;]+alt=&quot;/.<span class="tok-f">test</span>(html));
<span class="tok-f">ok</span>(<span class="tok-s">&#39;正文图有 width/height&#39;</span>, /&lt;img[^&gt;]+\bwidth=<span class="tok-s">&quot;\d+&quot;</span>/.<span class="tok-f">test</span>(html));</code></pre></div>
<p>三条都能在「图片是占位图」的情况下通过：占位图也是 <code>&lt;img&gt;</code>，也有 <code>srcset</code>（由调用方拼的）、也有 <code>alt</code>、也有宽高。断言守的是「HTML 结构对不对」，不是「服务端返的字节对不对」。</p>
<p>这是最标准的假绿形态之一：<strong>判据只等价于一个更弱的东西。</strong> 「有 srcset 属性」不等于「变体链能解析」，而后者才是这次坏掉的东西。</p>
<p>补法不是把这三条改长，是加一条独立判据：<strong>对任意一张站内图发一次请求，读 <code>content-length</code> 与 <code>x-img-missing</code></strong>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> r = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">`${ORIGIN}/img/${key}`</span>);
<span class="tok-k">const</span> len = <span class="tok-f">Number</span>(r.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;content-length&#39;</span>));
<span class="tok-f">ok</span>(<span class="tok-s">&#39;站内图不是占位图&#39;</span>, r.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;x-img-missing&#39;</span>) === <span class="tok-k">null</span> &amp;&amp; len &gt; <span class="tok-n">2000</span>);</code></pre></div>
<p><code>len &gt; 2000</code> 这个阈值不是拍的：最小的真实变体是 96px 宽的头像，webp 编码后约 1.4 KB；459 那张占位 SVG 是 0.45 KB。取 2000 留了足够间隙，又不可能被占位图蒙过。两个条件一起用是因为任意单个都可能被将来的形态绕过——只看头，某天有人删了那个头就失效；只看体积，某天占位图加上说明文字就变大了。</p>
<h2 id="六-顺带发现的第二件事-avatarsrc-的尺寸参数对本站图无效"><a class="h-anchor" href="#六-顺带发现的第二件事-avatarsrc-的尺寸参数对本站图无效">#</a>六、顺带发现的第二件事：<code>avatarSrc</code> 的尺寸参数对本站图无效</h2>
<p>查这个问题时顺手量了头像的真实体积：一张 256×256 的 PNG 原图 <strong>14.2 KB</strong>，显示尺寸 32×32。</p>
<p>调用处写的是 <code>avatarSrc(url, 32)</code>，语义是「给我一张 32px 的」。它对 GitHub 头像有效——那个函数会把 <code>?s=32</code> 拼进 URL，GitHub 返回 32×32。但对本站 <code>/img/</code> 下的图<strong>完全无效</strong>：<code>avatarSrc</code> 不参与本站图的分支，服务端也没有转码能力，直接把原图吐出来。</p>
<p>于是同一行代码在两种来源上语义不同，没有任何提示。这类「参数在某些分支上被静默忽略」的函数，比抛错的函数更难查。</p>
<p>当时的选项有两个：</p>
<div class="table-wrap"><table><thead><tr><th>方案</th><th>代价</th></tr></thead><tbody><tr><td>给 <code>/img/</code> 补一层按需转码</td><td>要引入图像处理依赖，Worker 里跑 sharp 不现实，得靠排队或外部服务</td></tr><tr><td>把 20px 的圆形头像换成首字母砖</td><td>丢掉作者头像，视觉上损失</td></tr></tbody></table></div>
<p>最后选了中间路线：头像改 32px 显示（原 48），加 <code>fetchpriority=&quot;low&quot;</code>，先把首屏影响降下来；14.2 KB 那张原图的问题挂起。这条「没解决」必须写在正文里——它是这轮改动里唯一明确的欠账。</p>
<h2 id="七-修复顺序"><a class="h-anchor" href="#七-修复顺序">#</a>七、修复顺序</h2>
<p>如果只做一件事，做第三节那条正则：<code>\d{3,4}</code> → <code>\d{2,4}</code>。一行，把所有头像变回真图。</p>
<p>但正确的顺序是先加观测再改：</p>
<ol><li>先给 <code>missingImage()</code> 加 reason 头，让占位图自己说明原因</li><li>再加「站内图不是占位图」这条断言，跑一次，确认它现在红</li><li>然后改正则，看着它绿</li></ol>
<p>顺序颠倒的后果是「改完不知道是不是真的好了」——没有观测时，你只能靠刷新页面看头像有没有出来，而移动端 96px 那档在桌面根本不会请求。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令 / 动作</th><th>期望</th></tr></thead><tbody><tr><td>占位图的三个特征</td><td><code>curl -sD - -o /tmp/x https://&lt;站&gt;/img/nonexistent.webp</code></td><td>200 + <code>image/svg+xml</code> + <code>459</code> + <code>x-img-missing: 1</code></td></tr><tr><td>真实变体链是否通</td><td>取页面上一张真图的 <code>srcset</code>，逐个请求</td><td>每个都 <code>content-type: image/webp</code> 且体积 &gt; 2 KB</td></tr><tr><td>两位宽度的变体</td><td>直接请求 <code>/img/&lt;key&gt;.w96.webp</code></td><td>修好后应是 webp 真图，不再是 459</td></tr><tr><td>断言是否真能抓</td><td>把 <code>\d{2,4}</code> 改回 <code>\d{3,4}</code></td><td>「站内图不是占位图」必须红</td></tr><tr><td>占位图不进缓存</td><td>连打两次看 <code>cf-cache-status</code></td><td>都是 <code>DYNAMIC</code>，不是 <code>HIT</code></td></tr></tbody></table></div>', cover_body = '',
                 summary = '宽变体的正则写成 `\.w(\d{3,4})`，而 32px × DPR3 算出的是 `.w96` —— 整条正则不匹配，`imgVariantChain()` 返回 null，服务端按「图片缺失」回了占位 SVG：状态码 200、459 字节、`x-img-missing: 1`。不裂图、不进控制台，几十条图片断言全绿（它们只查 srcset 属性在不在）。附三条一秒分辨真图的判据、两种失败同形的观测缺口，以及 14.2KB 原图这笔没还的账。', category = 'log',
                 published_at = '2027-03-06 01:00:00', updated_at = datetime('now')
  WHERE slug = 'placeholder-svg-200';

INSERT INTO tags (name) VALUES ('r2') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'placeholder-svg-200' AND t.name = 'r2';
INSERT INTO tags (name) VALUES ('regex') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'placeholder-svg-200' AND t.name = 'regex';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'placeholder-svg-200' AND t.name = 'debugging';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('mobile-card-judgment', '「横排」的判据不是图占卡宽多少：手机卡片改版里三次假绿', '## 结论

给手机做卡片横排（左图右文），我写了三条断言：

1. 缩略图宽度占卡宽 25%~42%
2. 卡片高度不超过 160px
3. 图有 `object-fit: cover`

三条全绿，改版上线。第二天看真机截图：图和卡片一样高，但文字区只有一行的宽度，标题被切成三行，日期掉到卡片外——**图确实在左边，卡片也确实「横排」了，只是文字区被挤成了细条。**

原因是第 1 条判据只约束了图的宽度，没约束文字区还剩多少；而 `flex` 布局下，图有 `max-width` 时卡片会先满足图的需求，剩下的全给文字——只剩 148px。

对的做法只有一个判据：**图的高度约等于卡片高度**。它同时约束了两件事：图确实占满左侧整条，且卡片只因图而高。

这一版最后落在三个断点上，赔进去的 CSS 是 gzip 47,696 字节（当时上限 48,000），也是那次改动之后立刻动手把 CSS 拆成「源 / 产物」的直接原因。

## 一、三个断点是量出来的，不是选的

断点只有三个：`<720`、`720–1079`、`≥1080`。这三个数字各自有一个具体约束，不是「常见设备宽度」的对齐。

**1079 来自右侧栏。** 1080 以上正文右边有 300px 侧栏，主列 1048；1080 以下侧栏落到正文下方，单列铺满。这个断点是全站共用的，手机卡片必须跟它对齐，否则会出现「侧栏已经下来了、卡片还是桌面双列」的中间态。

**720 来自卡片最小可用宽度。** 双列布局下，每张卡的宽度是 `(容器 - 间距) / 2`。容器在 720 时约 676，去掉 16 的间距，每张 330。再窄下去，横排卡的缩略图只能分到 110 左右，标题只能放五六个字——不如直接单列。

**<720 之后还有一层：不是把卡片缩小，是换结构。** 横幅从 310px 压到 252px，主按钮从和副按钮并排改成独占一行，右栏的「推荐」卡片整块隐藏。这三处都不是「按比例缩」，是「这个宽度下这个东西不该存在」。

| 视口 | 布局 | 关键实测 |
|---|---|---|
| 390 | 单列横排 | 横幅 252px，主按钮 42px 独占行，卡片 10 张 |
| 768 | 两列横排 | 每张卡约 330px 宽 |
| 1024 | 单列（侧栏已下移） | 容器放宽到 1024，不再卡在 704 |
| 1440 | 双列 + 右栏 | 卡片 452×450，横幅 1236×310 |

## 二、第一次假绿：25%~42% 这个区间

最初那版横排是这么写的：

```css
.card-cover { flex: 0 0 34%; max-width: 34%; }
```

34% 落在 25%~42% 中间，断言通过。真机的问题是：34% 是 `flex-basis`，在 `flex` 容器里它只是**起点**，最终宽度由 `flex-grow/shrink` 和内容最小宽度共同决定。图有 `max-width: 34%` 封顶，所以图不会超过 34%；但文字区没有下限，长中文标题会把文字区压到 min-content，卡片总宽不变，于是图相对变宽——比例反而更接近 42%，断言更绿了。

这就是「判据等价于一个更弱的东西」：**比例是结果，不是意图。** 意图是「图和卡片一样高，形成一条清晰的左右分栏」，比例只是它在某个特定宽度下的副产品。

改成高度判据：

```js
const card = await page.$(''.post-card'');
const img = await card.$(''.card-cover'');
const c = await card.boundingBox();
const i = await img.boundingBox();
ok(''横排：图高≈卡高'', Math.abs(c.height - i.height) < 4);
```

这条判据抓的是 `align-items: stretch` 有没有真的生效。图是 `flex` 子项时，`stretch` 会让它拉满容器高度——但前提是它没有 `align-self` 覆盖、没有 `height` 写死、父级不是 `align-items: center`。这三种情况都会让「图在左边」这个视觉印象成立，而高度对不上。

`< 4` 的容差来自 1px 边框 × 2 + 亚像素取整。容差不能放大到 20，否则「图只占卡片上半部分」也能过。

## 三、第二次假绿：卡片高度上限

第二条断言是「卡片高度 ≤ 160」。它同样绿着，而且在图被压成细条之后**更绿**——文字区变窄、标题换行更多、卡片反而更高了……不，恰恰相反：文字区变窄后，标题被切成三行，卡片高度涨到 168，这条断言应该红。

它没红，因为量的是 `offsetHeight`，而卡片当时还在骨架态（封面还没加载完，`aspect-ratio` 没生效），高度是 120。

断言跑在 `domcontentloaded` 之后、图片加载之前。这是时间窗口造成的假绿，和判据本身无关。修法是把断言挪到 `waitUntil: ''networkidle0''`，或者在量之前先等 `img.complete`。

两件事叠在一起说明：**判据错**（比例不等于意图）和**判据跑早了**（骨架高度）会互相掩护。你改对判据之后如果还是绿，很可能只是时机不对。

## 四、704 那条上限只在桌面成立

改完手机卡片，1024 的 iPad 上整片主区缩在中间一条窄带里，两侧各空 160px。

原因是一行看起来天经地义的 CSS：

```css
main.desk.wrap { max-width: 704px; }
```

704 是「正文 660 + 左右各 22 内边距」。桌面那档会被更大的容器规则覆盖，所以平时不显形。1080 以下媒体查询换了布局，但没有覆盖这条 `max-width`——于是 1024 的视口里，主区只有 704 宽，两侧共 320px 空着。

这类 bug 的特征是「只在中间那一段视口出现」：手机（<720）看起来正常，因为 704 几乎占满；桌面正常，因为被覆盖；只有 720~1079 这一段露馅。

修法是显式放宽，而不是删掉 704：

```css
@media (max-width: 1079px) {
  main.desk.wrap { max-width: none; padding-inline: 22px; }
}
```

不删 704 是因为它在桌面那档还有用——正文列宽是刻意收窄的（660 是有依据的读数行宽，不是随手写的）。**能用媒体查询覆盖的，不要动基准值**，否则桌面会跟着变。

## 五、缩略图按卡宽比例，不按 vw

第三个坑来自「响应式单位用 vw 更现代」的直觉：

```css
.card-cover { width: 20vw; }   /* 错 */
```

768 视口下 20vw 算出 148px 左右。但 768 是两列布局，每张卡 330 宽——图只要 148，文字区还剩 180，看起来还行？实际截图是文字区空了 500px：因为两列布局下**卡片宽度不是 20vw 的倍数**，图按视口算、卡按容器算，两个基准不同，比例就随宽度漂。

vw 的问题在于它锚定视口，而卡片的可用宽度锚定容器。容器有内边距、有栏间距、有双列/单列切换，这些都不反映在 vw 里。

正确做法是让图跟着卡走：

```css
.card-cover { flex: 0 0 34%; }
```

`flex-basis: 34%` 的百分比基数是**父级的内容宽度**，也就是卡宽。卡双列时变小、单列时变大，比例恒定。

判据也要跟着改：不是「图宽 = 34% 卡宽」，而是「图宽 / 卡宽 在 30%~38% 之间」。留 8 个点的余量是因为边框、`gap`、亚像素取整都会让实测值偏离标称值 1~2 个点。

## 六、代价：gzip 47,696 / 上限 48,000

这一版改完，`public/style.css` 的 gzip 是 **47,696 字节**，预算是 **48,000**。余量 304。

304 字节的意思不是「还有空间」，是「下一条规则就可能超」。当时有三条备选规则没敢加：卡片 hover 的位移动画、缩略图的圆角过渡、标签胶囊的描边渐变。

上线后第二天，我做了另一件事：把 CSS 拆成「源 / 产物」。`src/style.css` 保留注释与分组，`public/style.css` 只留剥掉注释的产物。用户下载的字节从 50,466 降到 22,593——**注释和废弃规则占了下载量的一半以上**，而这个站只有一个人维护，注释写得比代码还长。

这件事的教训不属于响应式：**预算是硬的，所以「加功能」和「省字节」必须同时想**。当时的 304 字节余量逼着我放弃三条规则，而那些规则本来就不该存在（hover 位移在触屏上无效）。预算替我做了取舍。

## 七、改完 CSS 之后的两步

这一步和改版本身无关，但不做就等于没改：

1. `npm run build:sri`：重算内容哈希并更新 HTML 里的 `integrity`。不跑，浏览器按旧 SRI 拒载新 CSS，症状是整站无样式、几十条断言同时红。
2. 重启 dev server：旧进程会把旧哈希吐给浏览器，同样被 integrity 拦掉，症状是「主题选了但 `--bg` 还是上一套」。

这两步写进了 DEPLOY，因为我在同一个下午各踩过一次，每次都先怀疑断言写错了。

## 怎么自己验一遍

| 要验的事 | 命令 / 动作 | 期望 |
|---|---|---|
| 横排是否真成立 | 390 视口，量 `.post-card` 与 `.card-cover` 的高度差 | 差 < 4px（`stretch` 生效） |
| 文字区还剩多少 | 390 视口，量标题的 `clientWidth` | 不小于 200px；接近 148 就是被挤成细条 |
| 卡片高度没被骨架骗 | DevTools 断网重载，再量一次 | 两次差值 < 8px |
| 1024 有没有窄带 | 1024 视口，量 `main.desk` 的宽度与视口差 | 应接近满宽，差 > 200 就是 704 没收 |
| 双列分界 | 719 / 720 / 721 三个宽度各截一张 | 719 单列、720 起双列，不要在 720 出现半列 |
| 缩略图比例稳定 | 768 与 1024 各量一次「图宽 / 卡宽」 | 两次都在 30%~38%，不随视口漂 |
| CSS 预算 | `npm run check:size` | gzip ≤ 26,000（拆分后的新上限） |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>给手机做卡片横排（左图右文），我写了三条断言：</p>
<ol><li>缩略图宽度占卡宽 25%~42%</li><li>卡片高度不超过 160px</li><li>图有 <code>object-fit: cover</code></li></ol>
<p>三条全绿，改版上线。第二天看真机截图：图和卡片一样高，但文字区只有一行的宽度，标题被切成三行，日期掉到卡片外——<strong>图确实在左边，卡片也确实「横排」了，只是文字区被挤成了细条。</strong></p>
<p>原因是第 1 条判据只约束了图的宽度，没约束文字区还剩多少；而 <code>flex</code> 布局下，图有 <code>max-width</code> 时卡片会先满足图的需求，剩下的全给文字——只剩 148px。</p>
<p>对的做法只有一个判据：<strong>图的高度约等于卡片高度</strong>。它同时约束了两件事：图确实占满左侧整条，且卡片只因图而高。</p>
<p>这一版最后落在三个断点上，赔进去的 CSS 是 gzip 47,696 字节（当时上限 48,000），也是那次改动之后立刻动手把 CSS 拆成「源 / 产物」的直接原因。</p>
<h2 id="一-三个断点是量出来的-不是选的"><a class="h-anchor" href="#一-三个断点是量出来的-不是选的">#</a>一、三个断点是量出来的，不是选的</h2>
<p>断点只有三个：<code>&lt;720</code>、<code>720–1079</code>、<code>≥1080</code>。这三个数字各自有一个具体约束，不是「常见设备宽度」的对齐。</p>
<p><strong>1079 来自右侧栏。</strong> 1080 以上正文右边有 300px 侧栏，主列 1048；1080 以下侧栏落到正文下方，单列铺满。这个断点是全站共用的，手机卡片必须跟它对齐，否则会出现「侧栏已经下来了、卡片还是桌面双列」的中间态。</p>
<p><strong>720 来自卡片最小可用宽度。</strong> 双列布局下，每张卡的宽度是 <code>(容器 - 间距) / 2</code>。容器在 720 时约 676，去掉 16 的间距，每张 330。再窄下去，横排卡的缩略图只能分到 110 左右，标题只能放五六个字——不如直接单列。</p>
<p><strong>&lt;720 之后还有一层：不是把卡片缩小，是换结构。</strong> 横幅从 310px 压到 252px，主按钮从和副按钮并排改成独占一行，右栏的「推荐」卡片整块隐藏。这三处都不是「按比例缩」，是「这个宽度下这个东西不该存在」。</p>
<div class="table-wrap"><table><thead><tr><th>视口</th><th>布局</th><th>关键实测</th></tr></thead><tbody><tr><td>390</td><td>单列横排</td><td>横幅 252px，主按钮 42px 独占行，卡片 10 张</td></tr><tr><td>768</td><td>两列横排</td><td>每张卡约 330px 宽</td></tr><tr><td>1024</td><td>单列（侧栏已下移）</td><td>容器放宽到 1024，不再卡在 704</td></tr><tr><td>1440</td><td>双列 + 右栏</td><td>卡片 452×450，横幅 1236×310</td></tr></tbody></table></div>
<h2 id="二-第一次假绿-25-42-这个区间"><a class="h-anchor" href="#二-第一次假绿-25-42-这个区间">#</a>二、第一次假绿：25%~42% 这个区间</h2>
<p>最初那版横排是这么写的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.card-cover { flex: <span class="tok-n">0</span> <span class="tok-n">0</span> <span class="tok-n">34</span>%; max-width: <span class="tok-n">34</span>%; }</code></pre></div>
<p>34% 落在 25%~42% 中间，断言通过。真机的问题是：34% 是 <code>flex-basis</code>，在 <code>flex</code> 容器里它只是<strong>起点</strong>，最终宽度由 <code>flex-grow/shrink</code> 和内容最小宽度共同决定。图有 <code>max-width: 34%</code> 封顶，所以图不会超过 34%；但文字区没有下限，长中文标题会把文字区压到 min-content，卡片总宽不变，于是图相对变宽——比例反而更接近 42%，断言更绿了。</p>
<p>这就是「判据等价于一个更弱的东西」：<strong>比例是结果，不是意图。</strong> 意图是「图和卡片一样高，形成一条清晰的左右分栏」，比例只是它在某个特定宽度下的副产品。</p>
<p>改成高度判据：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> card = <span class="tok-k">await</span> page.<span class="tok-f">$</span>(<span class="tok-s">&#39;.post-card&#39;</span>);
<span class="tok-k">const</span> img = <span class="tok-k">await</span> card.<span class="tok-f">$</span>(<span class="tok-s">&#39;.card-cover&#39;</span>);
<span class="tok-k">const</span> c = <span class="tok-k">await</span> card.<span class="tok-f">boundingBox</span>();
<span class="tok-k">const</span> i = <span class="tok-k">await</span> img.<span class="tok-f">boundingBox</span>();
<span class="tok-f">ok</span>(<span class="tok-s">&#39;横排：图高≈卡高&#39;</span>, Math.<span class="tok-f">abs</span>(c.height - i.height) &lt; <span class="tok-n">4</span>);</code></pre></div>
<p>这条判据抓的是 <code>align-items: stretch</code> 有没有真的生效。图是 <code>flex</code> 子项时，<code>stretch</code> 会让它拉满容器高度——但前提是它没有 <code>align-self</code> 覆盖、没有 <code>height</code> 写死、父级不是 <code>align-items: center</code>。这三种情况都会让「图在左边」这个视觉印象成立，而高度对不上。</p>
<p><code>&lt; 4</code> 的容差来自 1px 边框 × 2 + 亚像素取整。容差不能放大到 20，否则「图只占卡片上半部分」也能过。</p>
<h2 id="三-第二次假绿-卡片高度上限"><a class="h-anchor" href="#三-第二次假绿-卡片高度上限">#</a>三、第二次假绿：卡片高度上限</h2>
<p>第二条断言是「卡片高度 ≤ 160」。它同样绿着，而且在图被压成细条之后<strong>更绿</strong>——文字区变窄、标题换行更多、卡片反而更高了……不，恰恰相反：文字区变窄后，标题被切成三行，卡片高度涨到 168，这条断言应该红。</p>
<p>它没红，因为量的是 <code>offsetHeight</code>，而卡片当时还在骨架态（封面还没加载完，<code>aspect-ratio</code> 没生效），高度是 120。</p>
<p>断言跑在 <code>domcontentloaded</code> 之后、图片加载之前。这是时间窗口造成的假绿，和判据本身无关。修法是把断言挪到 <code>waitUntil: &#39;networkidle0&#39;</code>，或者在量之前先等 <code>img.complete</code>。</p>
<p>两件事叠在一起说明：<strong>判据错</strong>（比例不等于意图）和<strong>判据跑早了</strong>（骨架高度）会互相掩护。你改对判据之后如果还是绿，很可能只是时机不对。</p>
<h2 id="四-704-那条上限只在桌面成立"><a class="h-anchor" href="#四-704-那条上限只在桌面成立">#</a>四、704 那条上限只在桌面成立</h2>
<p>改完手机卡片，1024 的 iPad 上整片主区缩在中间一条窄带里，两侧各空 160px。</p>
<p>原因是一行看起来天经地义的 CSS：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">main.desk.wrap { max-width: <span class="tok-n">704px</span>; }</code></pre></div>
<p>704 是「正文 660 + 左右各 22 内边距」。桌面那档会被更大的容器规则覆盖，所以平时不显形。1080 以下媒体查询换了布局，但没有覆盖这条 <code>max-width</code>——于是 1024 的视口里，主区只有 704 宽，两侧共 320px 空着。</p>
<p>这类 bug 的特征是「只在中间那一段视口出现」：手机（&lt;720）看起来正常，因为 704 几乎占满；桌面正常，因为被覆盖；只有 720~1079 这一段露馅。</p>
<p>修法是显式放宽，而不是删掉 704：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">@media (max-width: <span class="tok-n">1079px</span>) {
  main.desk.wrap { max-width: none; padding-inline: <span class="tok-n">22px</span>; }
}</code></pre></div>
<p>不删 704 是因为它在桌面那档还有用——正文列宽是刻意收窄的（660 是有依据的读数行宽，不是随手写的）。<strong>能用媒体查询覆盖的，不要动基准值</strong>，否则桌面会跟着变。</p>
<h2 id="五-缩略图按卡宽比例-不按-vw"><a class="h-anchor" href="#五-缩略图按卡宽比例-不按-vw">#</a>五、缩略图按卡宽比例，不按 vw</h2>
<p>第三个坑来自「响应式单位用 vw 更现代」的直觉：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.card-cover { width: <span class="tok-n">20vw</span>; }   <span class="tok-c">/* 错 */</span></code></pre></div>
<p>768 视口下 20vw 算出 148px 左右。但 768 是两列布局，每张卡 330 宽——图只要 148，文字区还剩 180，看起来还行？实际截图是文字区空了 500px：因为两列布局下<strong>卡片宽度不是 20vw 的倍数</strong>，图按视口算、卡按容器算，两个基准不同，比例就随宽度漂。</p>
<p>vw 的问题在于它锚定视口，而卡片的可用宽度锚定容器。容器有内边距、有栏间距、有双列/单列切换，这些都不反映在 vw 里。</p>
<p>正确做法是让图跟着卡走：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.card-cover { flex: <span class="tok-n">0</span> <span class="tok-n">0</span> <span class="tok-n">34</span>%; }</code></pre></div>
<p><code>flex-basis: 34%</code> 的百分比基数是<strong>父级的内容宽度</strong>，也就是卡宽。卡双列时变小、单列时变大，比例恒定。</p>
<p>判据也要跟着改：不是「图宽 = 34% 卡宽」，而是「图宽 / 卡宽 在 30%~38% 之间」。留 8 个点的余量是因为边框、<code>gap</code>、亚像素取整都会让实测值偏离标称值 1~2 个点。</p>
<h2 id="六-代价-gzip-47-696-上限-48-000"><a class="h-anchor" href="#六-代价-gzip-47-696-上限-48-000">#</a>六、代价：gzip 47,696 / 上限 48,000</h2>
<p>这一版改完，<code>public/style.css</code> 的 gzip 是 <strong>47,696 字节</strong>，预算是 <strong>48,000</strong>。余量 304。</p>
<p>304 字节的意思不是「还有空间」，是「下一条规则就可能超」。当时有三条备选规则没敢加：卡片 hover 的位移动画、缩略图的圆角过渡、标签胶囊的描边渐变。</p>
<p>上线后第二天，我做了另一件事：把 CSS 拆成「源 / 产物」。<code>src/style.css</code> 保留注释与分组，<code>public/style.css</code> 只留剥掉注释的产物。用户下载的字节从 50,466 降到 22,593——<strong>注释和废弃规则占了下载量的一半以上</strong>，而这个站只有一个人维护，注释写得比代码还长。</p>
<p>这件事的教训不属于响应式：<strong>预算是硬的，所以「加功能」和「省字节」必须同时想</strong>。当时的 304 字节余量逼着我放弃三条规则，而那些规则本来就不该存在（hover 位移在触屏上无效）。预算替我做了取舍。</p>
<h2 id="七-改完-css-之后的两步"><a class="h-anchor" href="#七-改完-css-之后的两步">#</a>七、改完 CSS 之后的两步</h2>
<p>这一步和改版本身无关，但不做就等于没改：</p>
<ol><li><code>npm run build:sri</code>：重算内容哈希并更新 HTML 里的 <code>integrity</code>。不跑，浏览器按旧 SRI 拒载新 CSS，症状是整站无样式、几十条断言同时红。</li><li>重启 dev server：旧进程会把旧哈希吐给浏览器，同样被 integrity 拦掉，症状是「主题选了但 <code>--bg</code> 还是上一套」。</li></ol>
<p>这两步写进了 DEPLOY，因为我在同一个下午各踩过一次，每次都先怀疑断言写错了。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令 / 动作</th><th>期望</th></tr></thead><tbody><tr><td>横排是否真成立</td><td>390 视口，量 <code>.post-card</code> 与 <code>.card-cover</code> 的高度差</td><td>差 &lt; 4px（<code>stretch</code> 生效）</td></tr><tr><td>文字区还剩多少</td><td>390 视口，量标题的 <code>clientWidth</code></td><td>不小于 200px；接近 148 就是被挤成细条</td></tr><tr><td>卡片高度没被骨架骗</td><td>DevTools 断网重载，再量一次</td><td>两次差值 &lt; 8px</td></tr><tr><td>1024 有没有窄带</td><td>1024 视口，量 <code>main.desk</code> 的宽度与视口差</td><td>应接近满宽，差 &gt; 200 就是 704 没收</td></tr><tr><td>双列分界</td><td>719 / 720 / 721 三个宽度各截一张</td><td>719 单列、720 起双列，不要在 720 出现半列</td></tr><tr><td>缩略图比例稳定</td><td>768 与 1024 各量一次「图宽 / 卡宽」</td><td>两次都在 30%~38%，不随视口漂</td></tr><tr><td>CSS 预算</td><td><code>npm run check:size</code></td><td>gzip ≤ 26,000（拆分后的新上限）</td></tr></tbody></table></div>', '', 'log', '三条断言全绿、真机上文字区只剩 148px —— 因为「图占卡宽 25%~42%」约束的是结果不是意图，`flex-basis` 只是起点。正确判据是「图高 ≈ 卡高」，它同时约束了 stretch 生效与卡片高度。另记两个假绿：卡片高度量到的是骨架态、以及 704 那条正文上限在 1080 以下没被覆盖导致 1024 两侧各空 160。代价是 gzip 47696 / 上限 48000，余量 304。',
        '', 0, 0, 0, 1, '2027-03-10 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '「横排」的判据不是图占卡宽多少：手机卡片改版里三次假绿', content = '## 结论

给手机做卡片横排（左图右文），我写了三条断言：

1. 缩略图宽度占卡宽 25%~42%
2. 卡片高度不超过 160px
3. 图有 `object-fit: cover`

三条全绿，改版上线。第二天看真机截图：图和卡片一样高，但文字区只有一行的宽度，标题被切成三行，日期掉到卡片外——**图确实在左边，卡片也确实「横排」了，只是文字区被挤成了细条。**

原因是第 1 条判据只约束了图的宽度，没约束文字区还剩多少；而 `flex` 布局下，图有 `max-width` 时卡片会先满足图的需求，剩下的全给文字——只剩 148px。

对的做法只有一个判据：**图的高度约等于卡片高度**。它同时约束了两件事：图确实占满左侧整条，且卡片只因图而高。

这一版最后落在三个断点上，赔进去的 CSS 是 gzip 47,696 字节（当时上限 48,000），也是那次改动之后立刻动手把 CSS 拆成「源 / 产物」的直接原因。

## 一、三个断点是量出来的，不是选的

断点只有三个：`<720`、`720–1079`、`≥1080`。这三个数字各自有一个具体约束，不是「常见设备宽度」的对齐。

**1079 来自右侧栏。** 1080 以上正文右边有 300px 侧栏，主列 1048；1080 以下侧栏落到正文下方，单列铺满。这个断点是全站共用的，手机卡片必须跟它对齐，否则会出现「侧栏已经下来了、卡片还是桌面双列」的中间态。

**720 来自卡片最小可用宽度。** 双列布局下，每张卡的宽度是 `(容器 - 间距) / 2`。容器在 720 时约 676，去掉 16 的间距，每张 330。再窄下去，横排卡的缩略图只能分到 110 左右，标题只能放五六个字——不如直接单列。

**<720 之后还有一层：不是把卡片缩小，是换结构。** 横幅从 310px 压到 252px，主按钮从和副按钮并排改成独占一行，右栏的「推荐」卡片整块隐藏。这三处都不是「按比例缩」，是「这个宽度下这个东西不该存在」。

| 视口 | 布局 | 关键实测 |
|---|---|---|
| 390 | 单列横排 | 横幅 252px，主按钮 42px 独占行，卡片 10 张 |
| 768 | 两列横排 | 每张卡约 330px 宽 |
| 1024 | 单列（侧栏已下移） | 容器放宽到 1024，不再卡在 704 |
| 1440 | 双列 + 右栏 | 卡片 452×450，横幅 1236×310 |

## 二、第一次假绿：25%~42% 这个区间

最初那版横排是这么写的：

```css
.card-cover { flex: 0 0 34%; max-width: 34%; }
```

34% 落在 25%~42% 中间，断言通过。真机的问题是：34% 是 `flex-basis`，在 `flex` 容器里它只是**起点**，最终宽度由 `flex-grow/shrink` 和内容最小宽度共同决定。图有 `max-width: 34%` 封顶，所以图不会超过 34%；但文字区没有下限，长中文标题会把文字区压到 min-content，卡片总宽不变，于是图相对变宽——比例反而更接近 42%，断言更绿了。

这就是「判据等价于一个更弱的东西」：**比例是结果，不是意图。** 意图是「图和卡片一样高，形成一条清晰的左右分栏」，比例只是它在某个特定宽度下的副产品。

改成高度判据：

```js
const card = await page.$(''.post-card'');
const img = await card.$(''.card-cover'');
const c = await card.boundingBox();
const i = await img.boundingBox();
ok(''横排：图高≈卡高'', Math.abs(c.height - i.height) < 4);
```

这条判据抓的是 `align-items: stretch` 有没有真的生效。图是 `flex` 子项时，`stretch` 会让它拉满容器高度——但前提是它没有 `align-self` 覆盖、没有 `height` 写死、父级不是 `align-items: center`。这三种情况都会让「图在左边」这个视觉印象成立，而高度对不上。

`< 4` 的容差来自 1px 边框 × 2 + 亚像素取整。容差不能放大到 20，否则「图只占卡片上半部分」也能过。

## 三、第二次假绿：卡片高度上限

第二条断言是「卡片高度 ≤ 160」。它同样绿着，而且在图被压成细条之后**更绿**——文字区变窄、标题换行更多、卡片反而更高了……不，恰恰相反：文字区变窄后，标题被切成三行，卡片高度涨到 168，这条断言应该红。

它没红，因为量的是 `offsetHeight`，而卡片当时还在骨架态（封面还没加载完，`aspect-ratio` 没生效），高度是 120。

断言跑在 `domcontentloaded` 之后、图片加载之前。这是时间窗口造成的假绿，和判据本身无关。修法是把断言挪到 `waitUntil: ''networkidle0''`，或者在量之前先等 `img.complete`。

两件事叠在一起说明：**判据错**（比例不等于意图）和**判据跑早了**（骨架高度）会互相掩护。你改对判据之后如果还是绿，很可能只是时机不对。

## 四、704 那条上限只在桌面成立

改完手机卡片，1024 的 iPad 上整片主区缩在中间一条窄带里，两侧各空 160px。

原因是一行看起来天经地义的 CSS：

```css
main.desk.wrap { max-width: 704px; }
```

704 是「正文 660 + 左右各 22 内边距」。桌面那档会被更大的容器规则覆盖，所以平时不显形。1080 以下媒体查询换了布局，但没有覆盖这条 `max-width`——于是 1024 的视口里，主区只有 704 宽，两侧共 320px 空着。

这类 bug 的特征是「只在中间那一段视口出现」：手机（<720）看起来正常，因为 704 几乎占满；桌面正常，因为被覆盖；只有 720~1079 这一段露馅。

修法是显式放宽，而不是删掉 704：

```css
@media (max-width: 1079px) {
  main.desk.wrap { max-width: none; padding-inline: 22px; }
}
```

不删 704 是因为它在桌面那档还有用——正文列宽是刻意收窄的（660 是有依据的读数行宽，不是随手写的）。**能用媒体查询覆盖的，不要动基准值**，否则桌面会跟着变。

## 五、缩略图按卡宽比例，不按 vw

第三个坑来自「响应式单位用 vw 更现代」的直觉：

```css
.card-cover { width: 20vw; }   /* 错 */
```

768 视口下 20vw 算出 148px 左右。但 768 是两列布局，每张卡 330 宽——图只要 148，文字区还剩 180，看起来还行？实际截图是文字区空了 500px：因为两列布局下**卡片宽度不是 20vw 的倍数**，图按视口算、卡按容器算，两个基准不同，比例就随宽度漂。

vw 的问题在于它锚定视口，而卡片的可用宽度锚定容器。容器有内边距、有栏间距、有双列/单列切换，这些都不反映在 vw 里。

正确做法是让图跟着卡走：

```css
.card-cover { flex: 0 0 34%; }
```

`flex-basis: 34%` 的百分比基数是**父级的内容宽度**，也就是卡宽。卡双列时变小、单列时变大，比例恒定。

判据也要跟着改：不是「图宽 = 34% 卡宽」，而是「图宽 / 卡宽 在 30%~38% 之间」。留 8 个点的余量是因为边框、`gap`、亚像素取整都会让实测值偏离标称值 1~2 个点。

## 六、代价：gzip 47,696 / 上限 48,000

这一版改完，`public/style.css` 的 gzip 是 **47,696 字节**，预算是 **48,000**。余量 304。

304 字节的意思不是「还有空间」，是「下一条规则就可能超」。当时有三条备选规则没敢加：卡片 hover 的位移动画、缩略图的圆角过渡、标签胶囊的描边渐变。

上线后第二天，我做了另一件事：把 CSS 拆成「源 / 产物」。`src/style.css` 保留注释与分组，`public/style.css` 只留剥掉注释的产物。用户下载的字节从 50,466 降到 22,593——**注释和废弃规则占了下载量的一半以上**，而这个站只有一个人维护，注释写得比代码还长。

这件事的教训不属于响应式：**预算是硬的，所以「加功能」和「省字节」必须同时想**。当时的 304 字节余量逼着我放弃三条规则，而那些规则本来就不该存在（hover 位移在触屏上无效）。预算替我做了取舍。

## 七、改完 CSS 之后的两步

这一步和改版本身无关，但不做就等于没改：

1. `npm run build:sri`：重算内容哈希并更新 HTML 里的 `integrity`。不跑，浏览器按旧 SRI 拒载新 CSS，症状是整站无样式、几十条断言同时红。
2. 重启 dev server：旧进程会把旧哈希吐给浏览器，同样被 integrity 拦掉，症状是「主题选了但 `--bg` 还是上一套」。

这两步写进了 DEPLOY，因为我在同一个下午各踩过一次，每次都先怀疑断言写错了。

## 怎么自己验一遍

| 要验的事 | 命令 / 动作 | 期望 |
|---|---|---|
| 横排是否真成立 | 390 视口，量 `.post-card` 与 `.card-cover` 的高度差 | 差 < 4px（`stretch` 生效） |
| 文字区还剩多少 | 390 视口，量标题的 `clientWidth` | 不小于 200px；接近 148 就是被挤成细条 |
| 卡片高度没被骨架骗 | DevTools 断网重载，再量一次 | 两次差值 < 8px |
| 1024 有没有窄带 | 1024 视口，量 `main.desk` 的宽度与视口差 | 应接近满宽，差 > 200 就是 704 没收 |
| 双列分界 | 719 / 720 / 721 三个宽度各截一张 | 719 单列、720 起双列，不要在 720 出现半列 |
| 缩略图比例稳定 | 768 与 1024 各量一次「图宽 / 卡宽」 | 两次都在 30%~38%，不随视口漂 |
| CSS 预算 | `npm run check:size` | gzip ≤ 26,000（拆分后的新上限） |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>给手机做卡片横排（左图右文），我写了三条断言：</p>
<ol><li>缩略图宽度占卡宽 25%~42%</li><li>卡片高度不超过 160px</li><li>图有 <code>object-fit: cover</code></li></ol>
<p>三条全绿，改版上线。第二天看真机截图：图和卡片一样高，但文字区只有一行的宽度，标题被切成三行，日期掉到卡片外——<strong>图确实在左边，卡片也确实「横排」了，只是文字区被挤成了细条。</strong></p>
<p>原因是第 1 条判据只约束了图的宽度，没约束文字区还剩多少；而 <code>flex</code> 布局下，图有 <code>max-width</code> 时卡片会先满足图的需求，剩下的全给文字——只剩 148px。</p>
<p>对的做法只有一个判据：<strong>图的高度约等于卡片高度</strong>。它同时约束了两件事：图确实占满左侧整条，且卡片只因图而高。</p>
<p>这一版最后落在三个断点上，赔进去的 CSS 是 gzip 47,696 字节（当时上限 48,000），也是那次改动之后立刻动手把 CSS 拆成「源 / 产物」的直接原因。</p>
<h2 id="一-三个断点是量出来的-不是选的"><a class="h-anchor" href="#一-三个断点是量出来的-不是选的">#</a>一、三个断点是量出来的，不是选的</h2>
<p>断点只有三个：<code>&lt;720</code>、<code>720–1079</code>、<code>≥1080</code>。这三个数字各自有一个具体约束，不是「常见设备宽度」的对齐。</p>
<p><strong>1079 来自右侧栏。</strong> 1080 以上正文右边有 300px 侧栏，主列 1048；1080 以下侧栏落到正文下方，单列铺满。这个断点是全站共用的，手机卡片必须跟它对齐，否则会出现「侧栏已经下来了、卡片还是桌面双列」的中间态。</p>
<p><strong>720 来自卡片最小可用宽度。</strong> 双列布局下，每张卡的宽度是 <code>(容器 - 间距) / 2</code>。容器在 720 时约 676，去掉 16 的间距，每张 330。再窄下去，横排卡的缩略图只能分到 110 左右，标题只能放五六个字——不如直接单列。</p>
<p><strong>&lt;720 之后还有一层：不是把卡片缩小，是换结构。</strong> 横幅从 310px 压到 252px，主按钮从和副按钮并排改成独占一行，右栏的「推荐」卡片整块隐藏。这三处都不是「按比例缩」，是「这个宽度下这个东西不该存在」。</p>
<div class="table-wrap"><table><thead><tr><th>视口</th><th>布局</th><th>关键实测</th></tr></thead><tbody><tr><td>390</td><td>单列横排</td><td>横幅 252px，主按钮 42px 独占行，卡片 10 张</td></tr><tr><td>768</td><td>两列横排</td><td>每张卡约 330px 宽</td></tr><tr><td>1024</td><td>单列（侧栏已下移）</td><td>容器放宽到 1024，不再卡在 704</td></tr><tr><td>1440</td><td>双列 + 右栏</td><td>卡片 452×450，横幅 1236×310</td></tr></tbody></table></div>
<h2 id="二-第一次假绿-25-42-这个区间"><a class="h-anchor" href="#二-第一次假绿-25-42-这个区间">#</a>二、第一次假绿：25%~42% 这个区间</h2>
<p>最初那版横排是这么写的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.card-cover { flex: <span class="tok-n">0</span> <span class="tok-n">0</span> <span class="tok-n">34</span>%; max-width: <span class="tok-n">34</span>%; }</code></pre></div>
<p>34% 落在 25%~42% 中间，断言通过。真机的问题是：34% 是 <code>flex-basis</code>，在 <code>flex</code> 容器里它只是<strong>起点</strong>，最终宽度由 <code>flex-grow/shrink</code> 和内容最小宽度共同决定。图有 <code>max-width: 34%</code> 封顶，所以图不会超过 34%；但文字区没有下限，长中文标题会把文字区压到 min-content，卡片总宽不变，于是图相对变宽——比例反而更接近 42%，断言更绿了。</p>
<p>这就是「判据等价于一个更弱的东西」：<strong>比例是结果，不是意图。</strong> 意图是「图和卡片一样高，形成一条清晰的左右分栏」，比例只是它在某个特定宽度下的副产品。</p>
<p>改成高度判据：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> card = <span class="tok-k">await</span> page.<span class="tok-f">$</span>(<span class="tok-s">&#39;.post-card&#39;</span>);
<span class="tok-k">const</span> img = <span class="tok-k">await</span> card.<span class="tok-f">$</span>(<span class="tok-s">&#39;.card-cover&#39;</span>);
<span class="tok-k">const</span> c = <span class="tok-k">await</span> card.<span class="tok-f">boundingBox</span>();
<span class="tok-k">const</span> i = <span class="tok-k">await</span> img.<span class="tok-f">boundingBox</span>();
<span class="tok-f">ok</span>(<span class="tok-s">&#39;横排：图高≈卡高&#39;</span>, Math.<span class="tok-f">abs</span>(c.height - i.height) &lt; <span class="tok-n">4</span>);</code></pre></div>
<p>这条判据抓的是 <code>align-items: stretch</code> 有没有真的生效。图是 <code>flex</code> 子项时，<code>stretch</code> 会让它拉满容器高度——但前提是它没有 <code>align-self</code> 覆盖、没有 <code>height</code> 写死、父级不是 <code>align-items: center</code>。这三种情况都会让「图在左边」这个视觉印象成立，而高度对不上。</p>
<p><code>&lt; 4</code> 的容差来自 1px 边框 × 2 + 亚像素取整。容差不能放大到 20，否则「图只占卡片上半部分」也能过。</p>
<h2 id="三-第二次假绿-卡片高度上限"><a class="h-anchor" href="#三-第二次假绿-卡片高度上限">#</a>三、第二次假绿：卡片高度上限</h2>
<p>第二条断言是「卡片高度 ≤ 160」。它同样绿着，而且在图被压成细条之后<strong>更绿</strong>——文字区变窄、标题换行更多、卡片反而更高了……不，恰恰相反：文字区变窄后，标题被切成三行，卡片高度涨到 168，这条断言应该红。</p>
<p>它没红，因为量的是 <code>offsetHeight</code>，而卡片当时还在骨架态（封面还没加载完，<code>aspect-ratio</code> 没生效），高度是 120。</p>
<p>断言跑在 <code>domcontentloaded</code> 之后、图片加载之前。这是时间窗口造成的假绿，和判据本身无关。修法是把断言挪到 <code>waitUntil: &#39;networkidle0&#39;</code>，或者在量之前先等 <code>img.complete</code>。</p>
<p>两件事叠在一起说明：<strong>判据错</strong>（比例不等于意图）和<strong>判据跑早了</strong>（骨架高度）会互相掩护。你改对判据之后如果还是绿，很可能只是时机不对。</p>
<h2 id="四-704-那条上限只在桌面成立"><a class="h-anchor" href="#四-704-那条上限只在桌面成立">#</a>四、704 那条上限只在桌面成立</h2>
<p>改完手机卡片，1024 的 iPad 上整片主区缩在中间一条窄带里，两侧各空 160px。</p>
<p>原因是一行看起来天经地义的 CSS：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">main.desk.wrap { max-width: <span class="tok-n">704px</span>; }</code></pre></div>
<p>704 是「正文 660 + 左右各 22 内边距」。桌面那档会被更大的容器规则覆盖，所以平时不显形。1080 以下媒体查询换了布局，但没有覆盖这条 <code>max-width</code>——于是 1024 的视口里，主区只有 704 宽，两侧共 320px 空着。</p>
<p>这类 bug 的特征是「只在中间那一段视口出现」：手机（&lt;720）看起来正常，因为 704 几乎占满；桌面正常，因为被覆盖；只有 720~1079 这一段露馅。</p>
<p>修法是显式放宽，而不是删掉 704：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">@media (max-width: <span class="tok-n">1079px</span>) {
  main.desk.wrap { max-width: none; padding-inline: <span class="tok-n">22px</span>; }
}</code></pre></div>
<p>不删 704 是因为它在桌面那档还有用——正文列宽是刻意收窄的（660 是有依据的读数行宽，不是随手写的）。<strong>能用媒体查询覆盖的，不要动基准值</strong>，否则桌面会跟着变。</p>
<h2 id="五-缩略图按卡宽比例-不按-vw"><a class="h-anchor" href="#五-缩略图按卡宽比例-不按-vw">#</a>五、缩略图按卡宽比例，不按 vw</h2>
<p>第三个坑来自「响应式单位用 vw 更现代」的直觉：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.card-cover { width: <span class="tok-n">20vw</span>; }   <span class="tok-c">/* 错 */</span></code></pre></div>
<p>768 视口下 20vw 算出 148px 左右。但 768 是两列布局，每张卡 330 宽——图只要 148，文字区还剩 180，看起来还行？实际截图是文字区空了 500px：因为两列布局下<strong>卡片宽度不是 20vw 的倍数</strong>，图按视口算、卡按容器算，两个基准不同，比例就随宽度漂。</p>
<p>vw 的问题在于它锚定视口，而卡片的可用宽度锚定容器。容器有内边距、有栏间距、有双列/单列切换，这些都不反映在 vw 里。</p>
<p>正确做法是让图跟着卡走：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.card-cover { flex: <span class="tok-n">0</span> <span class="tok-n">0</span> <span class="tok-n">34</span>%; }</code></pre></div>
<p><code>flex-basis: 34%</code> 的百分比基数是<strong>父级的内容宽度</strong>，也就是卡宽。卡双列时变小、单列时变大，比例恒定。</p>
<p>判据也要跟着改：不是「图宽 = 34% 卡宽」，而是「图宽 / 卡宽 在 30%~38% 之间」。留 8 个点的余量是因为边框、<code>gap</code>、亚像素取整都会让实测值偏离标称值 1~2 个点。</p>
<h2 id="六-代价-gzip-47-696-上限-48-000"><a class="h-anchor" href="#六-代价-gzip-47-696-上限-48-000">#</a>六、代价：gzip 47,696 / 上限 48,000</h2>
<p>这一版改完，<code>public/style.css</code> 的 gzip 是 <strong>47,696 字节</strong>，预算是 <strong>48,000</strong>。余量 304。</p>
<p>304 字节的意思不是「还有空间」，是「下一条规则就可能超」。当时有三条备选规则没敢加：卡片 hover 的位移动画、缩略图的圆角过渡、标签胶囊的描边渐变。</p>
<p>上线后第二天，我做了另一件事：把 CSS 拆成「源 / 产物」。<code>src/style.css</code> 保留注释与分组，<code>public/style.css</code> 只留剥掉注释的产物。用户下载的字节从 50,466 降到 22,593——<strong>注释和废弃规则占了下载量的一半以上</strong>，而这个站只有一个人维护，注释写得比代码还长。</p>
<p>这件事的教训不属于响应式：<strong>预算是硬的，所以「加功能」和「省字节」必须同时想</strong>。当时的 304 字节余量逼着我放弃三条规则，而那些规则本来就不该存在（hover 位移在触屏上无效）。预算替我做了取舍。</p>
<h2 id="七-改完-css-之后的两步"><a class="h-anchor" href="#七-改完-css-之后的两步">#</a>七、改完 CSS 之后的两步</h2>
<p>这一步和改版本身无关，但不做就等于没改：</p>
<ol><li><code>npm run build:sri</code>：重算内容哈希并更新 HTML 里的 <code>integrity</code>。不跑，浏览器按旧 SRI 拒载新 CSS，症状是整站无样式、几十条断言同时红。</li><li>重启 dev server：旧进程会把旧哈希吐给浏览器，同样被 integrity 拦掉，症状是「主题选了但 <code>--bg</code> 还是上一套」。</li></ol>
<p>这两步写进了 DEPLOY，因为我在同一个下午各踩过一次，每次都先怀疑断言写错了。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令 / 动作</th><th>期望</th></tr></thead><tbody><tr><td>横排是否真成立</td><td>390 视口，量 <code>.post-card</code> 与 <code>.card-cover</code> 的高度差</td><td>差 &lt; 4px（<code>stretch</code> 生效）</td></tr><tr><td>文字区还剩多少</td><td>390 视口，量标题的 <code>clientWidth</code></td><td>不小于 200px；接近 148 就是被挤成细条</td></tr><tr><td>卡片高度没被骨架骗</td><td>DevTools 断网重载，再量一次</td><td>两次差值 &lt; 8px</td></tr><tr><td>1024 有没有窄带</td><td>1024 视口，量 <code>main.desk</code> 的宽度与视口差</td><td>应接近满宽，差 &gt; 200 就是 704 没收</td></tr><tr><td>双列分界</td><td>719 / 720 / 721 三个宽度各截一张</td><td>719 单列、720 起双列，不要在 720 出现半列</td></tr><tr><td>缩略图比例稳定</td><td>768 与 1024 各量一次「图宽 / 卡宽」</td><td>两次都在 30%~38%，不随视口漂</td></tr><tr><td>CSS 预算</td><td><code>npm run check:size</code></td><td>gzip ≤ 26,000（拆分后的新上限）</td></tr></tbody></table></div>', cover_body = '',
                 summary = '三条断言全绿、真机上文字区只剩 148px —— 因为「图占卡宽 25%~42%」约束的是结果不是意图，`flex-basis` 只是起点。正确判据是「图高 ≈ 卡高」，它同时约束了 stretch 生效与卡片高度。另记两个假绿：卡片高度量到的是骨架态、以及 704 那条正文上限在 1080 以下没被覆盖导致 1024 两侧各空 160。代价是 gzip 47696 / 上限 48000，余量 304。', category = 'log',
                 published_at = '2027-03-10 01:00:00', updated_at = datetime('now')
  WHERE slug = 'mobile-card-judgment';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'mobile-card-judgment' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'mobile-card-judgment' AND t.name = 'debugging';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('d1-batch-atomicity', 'batch 是事务，逐条写不是：一次「部分写入」的排查与七组本地/线上对照', '## 结论

一次导入把 3 条记录写进 D1，第 2 条撞了唯一约束，结果库里剩 1 条。看到这个现象，第一反应通常是「D1 事务有问题」或者「本地和线上不一致」。

两者都不是。真正的原因在调用方式：

| 写法 | 第 2 条失败时库里剩几条 |
|---|---|
| `db.batch([a, b, c])` | **0**（整个 batch 回滚） |
| 循环 `for (…) await db.prepare(…).run()` | **2**（a 和 c 都在） |

`batch()` 是事务性的，循环不是。这不是 D1 的特性，是 SQL 的常识——但当你把「批量写」写成循环、又在循环里吞掉异常时，症状会变成「数据缺了几条，不知道缺在哪」。

为了确认这不是环境差异，我做了一个单文件 Worker 探针，同一份代码分别跑 `wrangler dev --local`（Miniflare）和 `wrangler dev --remote`（真 D1），七组行为对照**全部一致**。本地跑不出来的问题，基本可以排除「SQL 语义差异」这个方向。

## 一、探针：一个文件，两个环境

探针只做一件事：拿一份固定的 SQL 分别用两种调用方式执行，然后数库里的行数。表是临时的，跑完就删。

```js
// 表结构故意带一个 CHECK：比唯一约束触发得更早、错误信息更明确
CREATE TABLE probe_batch (
  id INTEGER PRIMARY KEY,
  v  TEXT NOT NULL CHECK(length(v) > 0)
)
```

三条语句，中间那条传空串：

```js
await db.batch([
  db.prepare("INSERT INTO probe_batch(v) VALUES(''a'')"),
  db.prepare("INSERT INTO probe_batch(v) VALUES('''')"),   // ← 这里炸
  db.prepare("INSERT INTO probe_batch(v) VALUES(''c'')"),
]);
```

跑法和对比靠两个端口（8792 本地 / 8793 线上），同一份 `index.js`。这一点很重要：如果本地用一份代码、线上用另一份，结论就没法归因。

## 二、两种调用方式的实际差别

### `batch`

```json
{
  "err": "D1_ERROR: CHECK constraint failed: length(v) > 0: SQLITE_CONSTRAINT (extended: SQLITE_CONSTRAINT_CHECK)",
  "count": 0
}
```

第 2 条抛错，整个 batch 抛错，`count` 是 **0**。第一条 `''a''` 也没留下。

### 逐条

```json
{
  "res": ["ok", "err:D1_ERROR: CHECK constraint failed: length(v) > 0: SQLITE_CON…", "ok"],
  "count": 2
}
```

三条各自独立：成功、失败、成功。库里剩 2 条。

这两段输出的差别只有一处：**`count` 是 0 还是 2。** 错误信息完全一样，异常都会被 `try/catch` 接住，日志里看不出区别。如果业务代码写成这样：

```js
for (const row of rows) {
  try {
    await db.prepare(''INSERT …'').bind(...).run();
  } catch (e) {
    log(e);        // ← 记完就继续
  }
}
```

上线后的现象就是「导入了 1000 条，实际只有 987 条，日志里有 13 条错误，但不知道少的是哪 13 条」。改法只有两条：要么用 `batch()` 让它整体失败，要么在循环里累积失败下标、最后统一返回。

### 为什么错误信息带两段

`SQLITE_CONSTRAINT: SQLITE_CONSTRAINT_CHECK` 是「主错误码 + 扩展错误码」。主码只有 19 种，扩展码才区分得出是哪一类约束（CHECK / FOREIGN KEY / UNIQUE / NOT NULL）。日志里只打印前者会丢信息——`SQLITE_CONSTRAINT` 光看主码分不清是唯一键撞了还是外键没对上。

D1 的错误串把两段都给出来了，这一点比自己拼字符串可靠。

## 三、七组本地/线上对照

「本地过了线上不一定过」这句话对 D1 的 SQL 层并不成立。我把容易出差异的地方都测了一遍：

| 项 | 本地（Miniflare） | 线上（真 D1） | 结论 |
|---|---|---|---|
| `sqlite_version()` | `not authorized to use function` | 同 | 两处都禁用 |
| `''a'' LIKE ''A''` | 1 | 1 | 都不区分大小写 |
| `''Ä'' LIKE ''ä''` | 0 | 0 | 只对 ASCII 折叠 |
| `''中'' LIKE ''中''` | 1 | 1 | 中文按字节比 |
| `7 / 2` | 3（`typeof` = integer） | 同 | 整数除法 |
| `7.0 / 2` | 3.5 | 3.5 | 有浮点就按浮点 |
| `json_extract(''{"a":1}'',''$.a'')` | 1 | 1 | 都可用 |
| `PRAGMA foreign_keys` | 1 | 1 | 都开着 |
| 插孤儿行（外键不存在） | `FOREIGN KEY constraint failed` | 同 | 都强制 |
| 单语句绑定变量 100 个 | 通过 | 通过 | 上限 100 |
| 单语句绑定变量 101 个 | `too many SQL variables at offset 234` | 同 | 连 offset 都一样 |
| 一次 `batch` 500 条 | 成功，500 行 | 成功，500 行 | 无语句数上限 |

十二项，零差异。连报错的 `offset` 都一致（`at offset 234`），说明两边走的是同一套解析器逻辑。

这条结论的用处是**排除法**：以后遇到「本地能跑、线上报错」，不必先怀疑 D1 的 SQL 语义，可以直接去看网络、绑定、账户权限那一层。

### 真正会不一样的地方

同一份探针里，唯一「本地和线上都失败」的项，恰好说明什么该怀疑：

```text
sqlite_version() → D1_ERROR: not authorized to use function: sqlite_version
```

不是环境差异，是**平台主动禁用的函数白名单**。D1 只放行一部分 SQLite 内置函数，`sqlite_version`、`load_extension`、文件系统相关的都在黑名单里。这类限制本地和线上同时生效，所以你没法用「本地能跑」证明它可用。

需要区分的三层：

| 层 | 本地与线上 | 排查方向 |
|---|---|---|
| SQL 语义（除法、LIKE、json、约束） | 一致 | 不用怀疑 |
| 内置函数白名单 | 一致（都禁） | 查文档，不要试 |
| 网络、账户、限额、时间 | 不一致 | 先怀疑这一层 |

## 四、三个容易记错的具体数字

### 绑定变量上限是 100，不是 999

SQLite 的默认 `SQLITE_MAX_VARIABLE_NUMBER` 在新版本是 32766，很多文章还在写 999。D1 是 **100**。

实测边界很干净：100 过，101 报 `too many SQL variables`。所以「一次插 500 行」不能写成一条 `INSERT … VALUES (?,?),(?,?),…`，要拆成多条语句放进 `batch()`。

这个数字在导入脚本里最容易踩：`rows` 有 300 条，每条 4 个字段，一条语句拼 1200 个占位符——直接报错，而且错误发生在拼完 SQL 之后，看起来像是 SQL 语法问题。

### 外键是开着的

`PRAGMA foreign_keys` 返回 1，插孤儿行直接失败。这和一些本地 SQLite 客户端相反（命令行默认 `OFF`），所以本地用 CLI 试没问题、线上失败的情况是真会发生的。

本站的 `post_tags` 有外键指向 `posts.id`，删文章时如果没有 `ON DELETE CASCADE`，得先删关联表——这条不是设计选择，是平台行为。

### `datetime(''now'')` 是 UTC

探针在北京时间 23:00 跑，库里写进去的是 `2026-11-29 15:00:00`。八小时差，一天不差。

所以「按天分组」的查询如果直接 `date(created_at)`，跨零点的记录会落到前一天。本站的做法是显示层统一 +8 小时再取日期，库里只存 UTC。这条纪律写在建表那天，但每次写新查询都会想再确认一遍。

## 五、这套结论怎么用

三条可操作的规则：

**写多条必须一起成功的语句，用 `batch()`。** 不要用循环加 try/catch——那是最容易造出「部分写入」的形状，而且失败不会传播。`batch()` 的反面是「一条失败全批失败」，你需要确认业务上要的正是这个。

**导入大批量数据时，按 100 个占位符切块，再放进 `batch()`。** 500 条语句一批是安全的（实测通过），所以切块只需考虑绑定变量数，不用考虑语句数。

**遇到「本地能跑线上报错」，先看作息时间、绑定顺序、账户权限，别先怀疑 SQL。** 十二项对照全部一致这件事，本身就是一个可以省下几小时的结论。

## 六、238ms 里，隧道只占 49ms

上一版这里写着「远程模式的 238ms / 366ms 里有多少是隧道、多少是真 D1，没有拆分」。补上了。

做法是同一份探针加四个端点：`/ping` 完全不碰 D1，`/one` 只做一次 `SELECT 1`，`/b5` 和 `/s5` 做同样的「建表 → 清表 → 写 5 行 → 计数」，唯一差别是一次 `batch` 还是五次 `run`。本机用 keep-alive 单连接串行打 40 次，预热 5 次后取 p50。

| 端点 | 一次请求里的 D1 调用 | 本地 p50 | 远程 p50 | 差 |
|---|---|---|---|---|
| `/ping` | 0 | 4.5 ms | 48.8 ms | 44.3 ms |
| `/one` | 1 | 5.6 ms | 91.0 ms | 85.4 ms |
| `/b5` | 4 | 11.1 ms | 239.0 ms | 227.9 ms |
| `/s5` | 8 | 17.5 ms | 445.7 ms | 428.2 ms |
| `/tx3`（上一版那条） | 4 | 11.7 ms | 234.5 ms | 222.8 ms |

三件事可以直接读出来。

**隧道本身不慢。** `/ping` 全链路上什么都不做，远程 48.8ms、本地 4.5ms，差 44.3ms —— 这一跳包含本机到 wrangler 进程、隧道到 Cloudflare 边缘、Worker 执行、回程。上一版那个 238ms 里，它只占 21%。

**一次 D1 往返约 52ms。** `/s5` 比 `/b5` 多 4 次调用（5 次 `INSERT` 换成 1 次 `batch`），多花 206.7ms，除以 4 是 51.7ms。本地同样多 4 次调用只多 6.4ms，即 1.6ms 一次。差 32 倍 —— 这个倍数才是「远程调试为什么慢」的答案。

**238ms 是往返次数乘出来的。** `/tx3` 一次请求里有 4 次 D1 调用（建表、清表、batch、计数），4 × 46ms ≈ 184ms，加隧道 49ms = 233ms，与实测 234.5ms 对得上。SQL 本身在两条路径上都是毫秒级（本地 `/tx3` 11.7ms）。

这条把上一节的结论推到延迟上：`batch` 不只是「要么全成要么全败」，它还把 N 次网络往返压成 1 次。同样写 5 行，`/b5` 239.0ms、`/s5` 445.7ms —— 慢 87%，一行 SQL 都没变。

远程调试时该数的不是「这条 SQL 快不快」，是「这次请求打了几次库」。

### 这组数不是单次波动

同一端点连跑 40 次，p50 与 p90 的间距都在 6% 以内：

| 端点 | p50 | p90 | 间距 |
|---|---|---|---|
| `/b5` 远程 | 239.0 ms | 250.1 ms | 4.6% |
| `/s5` 远程 | 445.7 ms | 463.8 ms | 4.1% |
| `/ping` 远程 | 48.8 ms | 50.7 ms | 3.9% |

`/s5` 与 `/b5` 相差 206.7ms，比任何一端的抖动都大一个数量级 —— 不是噪声。

一个复现条件要写清楚：我这台机器开着代理环境变量，wrangler 走代理。别人的绝对数字会不同，但「一次往返几十毫秒、请求里的调用次数是主导项」这个量级不会变。

## 七、还没测的两条

- **`batch` 里混 DDL 的原子性**。`CREATE TABLE` 和 `INSERT` 放进同一个 batch 会不会一起回滚，没试。DDL 在 SQLite 里能进事务，但 D1 的 batch 是否允许 DDL 混入，需要单独验。
- **并发请求下的事务隔离**。两个请求同时 `batch` 写同一行，谁赢、会不会 `SQLITE_BUSY`，没测。D1 是单写者模型，但重试策略没验证。

两条都不影响本文的结论，但会决定你把这套方法用到什么场景。

## 怎么自己验一遍

建一个单文件 Worker，绑定你自己的 D1：

```js
export default {
  async fetch(req, env) {
    const db = env.DB;
    await db.prepare(''CREATE TABLE IF NOT EXISTS probe (id INTEGER PRIMARY KEY, v TEXT NOT NULL CHECK(length(v) > 0))'').run();
    await db.prepare(''DELETE FROM probe'').run();

    try {
      await db.batch([
        db.prepare("INSERT INTO probe(v) VALUES(''a'')"),
        db.prepare("INSERT INTO probe(v) VALUES('''')"),
        db.prepare("INSERT INTO probe(v) VALUES(''c'')"),
      ]);
    } catch (e) { console.log(e.message); }

    const { n } = await db.prepare(''SELECT COUNT(*) AS n FROM probe'').first();
    return new Response(''count='' + n);   // 期望 0
  },
};
```

| 要验的事 | 命令 | 期望 |
|---|---|---|
| `batch` 是否原子 | 上面那段，`wrangler dev --local` 后 `curl localhost:8787` | `count=0` |
| 逐条是否不原子 | 把 `batch` 换成三次 `run()`，循环里 `catch` 后继续 | `count=2` |
| 绑定上限 | 一条语句拼 100 / 101 个 `?` | 100 过，101 报 `too many SQL variables` |
| 外键 | 建父子表，插一条指向不存在父行的子行 | `FOREIGN KEY constraint failed` |
| 时间口径 | `SELECT datetime(''now'')` | 与本地时区差 8 小时（UTC） |
| 本地线上是否一致 | 同样的探针跑 `wrangler dev --remote` | 上述五项结果相同 |
| 一次 D1 往返多少钱 | 不碰库的 `/ping` 与 `SELECT 1` 各打 40 次，取 p50 | 远程差约 42ms，本地差约 1ms |
| batch 省的是延迟还是 CPU | 同样写 5 行，一次 `batch` vs 五次 `run` | 远程 239ms vs 446ms，差的全是 4 次往返 |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一次导入把 3 条记录写进 D1，第 2 条撞了唯一约束，结果库里剩 1 条。看到这个现象，第一反应通常是「D1 事务有问题」或者「本地和线上不一致」。</p>
<p>两者都不是。真正的原因在调用方式：</p>
<div class="table-wrap"><table><thead><tr><th>写法</th><th>第 2 条失败时库里剩几条</th></tr></thead><tbody><tr><td><code>db.batch([a, b, c])</code></td><td><strong>0</strong>（整个 batch 回滚）</td></tr><tr><td>循环 <code>for (…) await db.prepare(…).run()</code></td><td><strong>2</strong>（a 和 c 都在）</td></tr></tbody></table></div>
<p><code>batch()</code> 是事务性的，循环不是。这不是 D1 的特性，是 SQL 的常识——但当你把「批量写」写成循环、又在循环里吞掉异常时，症状会变成「数据缺了几条，不知道缺在哪」。</p>
<p>为了确认这不是环境差异，我做了一个单文件 Worker 探针，同一份代码分别跑 <code>wrangler dev --local</code>（Miniflare）和 <code>wrangler dev --remote</code>（真 D1），七组行为对照<strong>全部一致</strong>。本地跑不出来的问题，基本可以排除「SQL 语义差异」这个方向。</p>
<h2 id="一-探针-一个文件-两个环境"><a class="h-anchor" href="#一-探针-一个文件-两个环境">#</a>一、探针：一个文件，两个环境</h2>
<p>探针只做一件事：拿一份固定的 SQL 分别用两种调用方式执行，然后数库里的行数。表是临时的，跑完就删。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 表结构故意带一个 CHECK：比唯一约束触发得更早、错误信息更明确</span>
CREATE TABLE probe_batch (
  id INTEGER PRIMARY KEY,
  v  TEXT NOT NULL <span class="tok-f">CHECK</span>(<span class="tok-f">length</span>(v) &gt; <span class="tok-n">0</span>)
)</code></pre></div>
<p>三条语句，中间那条传空串：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">await</span> db.<span class="tok-f">batch</span>([
  db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe_batch(v) VALUES(&#39;a&#39;)&quot;</span>),
  db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe_batch(v) VALUES(&#39;&#39;)&quot;</span>),   <span class="tok-c">// ← 这里炸</span>
  db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe_batch(v) VALUES(&#39;c&#39;)&quot;</span>),
]);</code></pre></div>
<p>跑法和对比靠两个端口（8792 本地 / 8793 线上），同一份 <code>index.js</code>。这一点很重要：如果本地用一份代码、线上用另一份，结论就没法归因。</p>
<h2 id="二-两种调用方式的实际差别"><a class="h-anchor" href="#二-两种调用方式的实际差别">#</a>二、两种调用方式的实际差别</h2>
<h3 id="batch"><a class="h-anchor" href="#batch">#</a><code>batch</code></h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{
  <span class="tok-s">&quot;err&quot;</span>: <span class="tok-s">&quot;D1_ERROR: CHECK constraint failed: length(v) &gt; 0: SQLITE_CONSTRAINT (extended: SQLITE_CONSTRAINT_CHECK)&quot;</span>,
  <span class="tok-s">&quot;count&quot;</span>: <span class="tok-n">0</span>
}</code></pre></div>
<p>第 2 条抛错，整个 batch 抛错，<code>count</code> 是 <strong>0</strong>。第一条 <code>&#39;a&#39;</code> 也没留下。</p>
<h3 id="逐条"><a class="h-anchor" href="#逐条">#</a>逐条</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{
  <span class="tok-s">&quot;res&quot;</span>: [<span class="tok-s">&quot;ok&quot;</span>, <span class="tok-s">&quot;err:D1_ERROR: CHECK constraint failed: length(v) &gt; 0: SQLITE_CON…&quot;</span>, <span class="tok-s">&quot;ok&quot;</span>],
  <span class="tok-s">&quot;count&quot;</span>: <span class="tok-n">2</span>
}</code></pre></div>
<p>三条各自独立：成功、失败、成功。库里剩 2 条。</p>
<p>这两段输出的差别只有一处：<strong><code>count</code> 是 0 还是 2。</strong> 错误信息完全一样，异常都会被 <code>try/catch</code> 接住，日志里看不出区别。如果业务代码写成这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">for</span> (<span class="tok-k">const</span> row <span class="tok-k">of</span> rows) {
  <span class="tok-k">try</span> {
    <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;INSERT …&#39;</span>).<span class="tok-f">bind</span>(...).<span class="tok-f">run</span>();
  } <span class="tok-k">catch</span> (e) {
    <span class="tok-f">log</span>(e);        <span class="tok-c">// ← 记完就继续</span>
  }
}</code></pre></div>
<p>上线后的现象就是「导入了 1000 条，实际只有 987 条，日志里有 13 条错误，但不知道少的是哪 13 条」。改法只有两条：要么用 <code>batch()</code> 让它整体失败，要么在循环里累积失败下标、最后统一返回。</p>
<h3 id="为什么错误信息带两段"><a class="h-anchor" href="#为什么错误信息带两段">#</a>为什么错误信息带两段</h3>
<p><code>SQLITE_CONSTRAINT: SQLITE_CONSTRAINT_CHECK</code> 是「主错误码 + 扩展错误码」。主码只有 19 种，扩展码才区分得出是哪一类约束（CHECK / FOREIGN KEY / UNIQUE / NOT NULL）。日志里只打印前者会丢信息——<code>SQLITE_CONSTRAINT</code> 光看主码分不清是唯一键撞了还是外键没对上。</p>
<p>D1 的错误串把两段都给出来了，这一点比自己拼字符串可靠。</p>
<h2 id="三-七组本地-线上对照"><a class="h-anchor" href="#三-七组本地-线上对照">#</a>三、七组本地/线上对照</h2>
<p>「本地过了线上不一定过」这句话对 D1 的 SQL 层并不成立。我把容易出差异的地方都测了一遍：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>本地（Miniflare）</th><th>线上（真 D1）</th><th>结论</th></tr></thead><tbody><tr><td><code>sqlite_version()</code></td><td><code>not authorized to use function</code></td><td>同</td><td>两处都禁用</td></tr><tr><td><code>&#39;a&#39; LIKE &#39;A&#39;</code></td><td>1</td><td>1</td><td>都不区分大小写</td></tr><tr><td><code>&#39;Ä&#39; LIKE &#39;ä&#39;</code></td><td>0</td><td>0</td><td>只对 ASCII 折叠</td></tr><tr><td><code>&#39;中&#39; LIKE &#39;中&#39;</code></td><td>1</td><td>1</td><td>中文按字节比</td></tr><tr><td><code>7 / 2</code></td><td>3（<code>typeof</code> = integer）</td><td>同</td><td>整数除法</td></tr><tr><td><code>7.0 / 2</code></td><td>3.5</td><td>3.5</td><td>有浮点就按浮点</td></tr><tr><td><code>json_extract(&#39;{&quot;a&quot;:1}&#39;,&#39;$.a&#39;)</code></td><td>1</td><td>1</td><td>都可用</td></tr><tr><td><code>PRAGMA foreign_keys</code></td><td>1</td><td>1</td><td>都开着</td></tr><tr><td>插孤儿行（外键不存在）</td><td><code>FOREIGN KEY constraint failed</code></td><td>同</td><td>都强制</td></tr><tr><td>单语句绑定变量 100 个</td><td>通过</td><td>通过</td><td>上限 100</td></tr><tr><td>单语句绑定变量 101 个</td><td><code>too many SQL variables at offset 234</code></td><td>同</td><td>连 offset 都一样</td></tr><tr><td>一次 <code>batch</code> 500 条</td><td>成功，500 行</td><td>成功，500 行</td><td>无语句数上限</td></tr></tbody></table></div>
<p>十二项，零差异。连报错的 <code>offset</code> 都一致（<code>at offset 234</code>），说明两边走的是同一套解析器逻辑。</p>
<p>这条结论的用处是<strong>排除法</strong>：以后遇到「本地能跑、线上报错」，不必先怀疑 D1 的 SQL 语义，可以直接去看网络、绑定、账户权限那一层。</p>
<h3 id="真正会不一样的地方"><a class="h-anchor" href="#真正会不一样的地方">#</a>真正会不一样的地方</h3>
<p>同一份探针里，唯一「本地和线上都失败」的项，恰好说明什么该怀疑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">sqlite_version() → D1_ERROR: not authorized to use function: sqlite_version</code></pre></div>
<p>不是环境差异，是<strong>平台主动禁用的函数白名单</strong>。D1 只放行一部分 SQLite 内置函数，<code>sqlite_version</code>、<code>load_extension</code>、文件系统相关的都在黑名单里。这类限制本地和线上同时生效，所以你没法用「本地能跑」证明它可用。</p>
<p>需要区分的三层：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>本地与线上</th><th>排查方向</th></tr></thead><tbody><tr><td>SQL 语义（除法、LIKE、json、约束）</td><td>一致</td><td>不用怀疑</td></tr><tr><td>内置函数白名单</td><td>一致（都禁）</td><td>查文档，不要试</td></tr><tr><td>网络、账户、限额、时间</td><td>不一致</td><td>先怀疑这一层</td></tr></tbody></table></div>
<h2 id="四-三个容易记错的具体数字"><a class="h-anchor" href="#四-三个容易记错的具体数字">#</a>四、三个容易记错的具体数字</h2>
<h3 id="绑定变量上限是-100-不是-999"><a class="h-anchor" href="#绑定变量上限是-100-不是-999">#</a>绑定变量上限是 100，不是 999</h3>
<p>SQLite 的默认 <code>SQLITE_MAX_VARIABLE_NUMBER</code> 在新版本是 32766，很多文章还在写 999。D1 是 <strong>100</strong>。</p>
<p>实测边界很干净：100 过，101 报 <code>too many SQL variables</code>。所以「一次插 500 行」不能写成一条 <code>INSERT … VALUES (?,?),(?,?),…</code>，要拆成多条语句放进 <code>batch()</code>。</p>
<p>这个数字在导入脚本里最容易踩：<code>rows</code> 有 300 条，每条 4 个字段，一条语句拼 1200 个占位符——直接报错，而且错误发生在拼完 SQL 之后，看起来像是 SQL 语法问题。</p>
<h3 id="外键是开着的"><a class="h-anchor" href="#外键是开着的">#</a>外键是开着的</h3>
<p><code>PRAGMA foreign_keys</code> 返回 1，插孤儿行直接失败。这和一些本地 SQLite 客户端相反（命令行默认 <code>OFF</code>），所以本地用 CLI 试没问题、线上失败的情况是真会发生的。</p>
<p>本站的 <code>post_tags</code> 有外键指向 <code>posts.id</code>，删文章时如果没有 <code>ON DELETE CASCADE</code>，得先删关联表——这条不是设计选择，是平台行为。</p>
<h3 id="datetime-now-是-utc"><a class="h-anchor" href="#datetime-now-是-utc">#</a><code>datetime(&#39;now&#39;)</code> 是 UTC</h3>
<p>探针在北京时间 23:00 跑，库里写进去的是 <code>2026-11-29 15:00:00</code>。八小时差，一天不差。</p>
<p>所以「按天分组」的查询如果直接 <code>date(created_at)</code>，跨零点的记录会落到前一天。本站的做法是显示层统一 +8 小时再取日期，库里只存 UTC。这条纪律写在建表那天，但每次写新查询都会想再确认一遍。</p>
<h2 id="五-这套结论怎么用"><a class="h-anchor" href="#五-这套结论怎么用">#</a>五、这套结论怎么用</h2>
<p>三条可操作的规则：</p>
<p><strong>写多条必须一起成功的语句，用 <code>batch()</code>。</strong> 不要用循环加 try/catch——那是最容易造出「部分写入」的形状，而且失败不会传播。<code>batch()</code> 的反面是「一条失败全批失败」，你需要确认业务上要的正是这个。</p>
<p><strong>导入大批量数据时，按 100 个占位符切块，再放进 <code>batch()</code>。</strong> 500 条语句一批是安全的（实测通过），所以切块只需考虑绑定变量数，不用考虑语句数。</p>
<p><strong>遇到「本地能跑线上报错」，先看作息时间、绑定顺序、账户权限，别先怀疑 SQL。</strong> 十二项对照全部一致这件事，本身就是一个可以省下几小时的结论。</p>
<h2 id="六-238ms-里-隧道只占-49ms"><a class="h-anchor" href="#六-238ms-里-隧道只占-49ms">#</a>六、238ms 里，隧道只占 49ms</h2>
<p>上一版这里写着「远程模式的 238ms / 366ms 里有多少是隧道、多少是真 D1，没有拆分」。补上了。</p>
<p>做法是同一份探针加四个端点：<code>/ping</code> 完全不碰 D1，<code>/one</code> 只做一次 <code>SELECT 1</code>，<code>/b5</code> 和 <code>/s5</code> 做同样的「建表 → 清表 → 写 5 行 → 计数」，唯一差别是一次 <code>batch</code> 还是五次 <code>run</code>。本机用 keep-alive 单连接串行打 40 次，预热 5 次后取 p50。</p>
<div class="table-wrap"><table><thead><tr><th>端点</th><th>一次请求里的 D1 调用</th><th>本地 p50</th><th>远程 p50</th><th>差</th></tr></thead><tbody><tr><td><code>/ping</code></td><td>0</td><td>4.5 ms</td><td>48.8 ms</td><td>44.3 ms</td></tr><tr><td><code>/one</code></td><td>1</td><td>5.6 ms</td><td>91.0 ms</td><td>85.4 ms</td></tr><tr><td><code>/b5</code></td><td>4</td><td>11.1 ms</td><td>239.0 ms</td><td>227.9 ms</td></tr><tr><td><code>/s5</code></td><td>8</td><td>17.5 ms</td><td>445.7 ms</td><td>428.2 ms</td></tr><tr><td><code>/tx3</code>（上一版那条）</td><td>4</td><td>11.7 ms</td><td>234.5 ms</td><td>222.8 ms</td></tr></tbody></table></div>
<p>三件事可以直接读出来。</p>
<p><strong>隧道本身不慢。</strong> <code>/ping</code> 全链路上什么都不做，远程 48.8ms、本地 4.5ms，差 44.3ms —— 这一跳包含本机到 wrangler 进程、隧道到 Cloudflare 边缘、Worker 执行、回程。上一版那个 238ms 里，它只占 21%。</p>
<p><strong>一次 D1 往返约 52ms。</strong> <code>/s5</code> 比 <code>/b5</code> 多 4 次调用（5 次 <code>INSERT</code> 换成 1 次 <code>batch</code>），多花 206.7ms，除以 4 是 51.7ms。本地同样多 4 次调用只多 6.4ms，即 1.6ms 一次。差 32 倍 —— 这个倍数才是「远程调试为什么慢」的答案。</p>
<p><strong>238ms 是往返次数乘出来的。</strong> <code>/tx3</code> 一次请求里有 4 次 D1 调用（建表、清表、batch、计数），4 × 46ms ≈ 184ms，加隧道 49ms = 233ms，与实测 234.5ms 对得上。SQL 本身在两条路径上都是毫秒级（本地 <code>/tx3</code> 11.7ms）。</p>
<p>这条把上一节的结论推到延迟上：<code>batch</code> 不只是「要么全成要么全败」，它还把 N 次网络往返压成 1 次。同样写 5 行，<code>/b5</code> 239.0ms、<code>/s5</code> 445.7ms —— 慢 87%，一行 SQL 都没变。</p>
<p>远程调试时该数的不是「这条 SQL 快不快」，是「这次请求打了几次库」。</p>
<h3 id="这组数不是单次波动"><a class="h-anchor" href="#这组数不是单次波动">#</a>这组数不是单次波动</h3>
<p>同一端点连跑 40 次，p50 与 p90 的间距都在 6% 以内：</p>
<div class="table-wrap"><table><thead><tr><th>端点</th><th>p50</th><th>p90</th><th>间距</th></tr></thead><tbody><tr><td><code>/b5</code> 远程</td><td>239.0 ms</td><td>250.1 ms</td><td>4.6%</td></tr><tr><td><code>/s5</code> 远程</td><td>445.7 ms</td><td>463.8 ms</td><td>4.1%</td></tr><tr><td><code>/ping</code> 远程</td><td>48.8 ms</td><td>50.7 ms</td><td>3.9%</td></tr></tbody></table></div>
<p><code>/s5</code> 与 <code>/b5</code> 相差 206.7ms，比任何一端的抖动都大一个数量级 —— 不是噪声。</p>
<p>一个复现条件要写清楚：我这台机器开着代理环境变量，wrangler 走代理。别人的绝对数字会不同，但「一次往返几十毫秒、请求里的调用次数是主导项」这个量级不会变。</p>
<h2 id="七-还没测的两条"><a class="h-anchor" href="#七-还没测的两条">#</a>七、还没测的两条</h2>
<ul><li><strong><code>batch</code> 里混 DDL 的原子性</strong>。<code>CREATE TABLE</code> 和 <code>INSERT</code> 放进同一个 batch 会不会一起回滚，没试。DDL 在 SQLite 里能进事务，但 D1 的 batch 是否允许 DDL 混入，需要单独验。</li><li><strong>并发请求下的事务隔离</strong>。两个请求同时 <code>batch</code> 写同一行，谁赢、会不会 <code>SQLITE_BUSY</code>，没测。D1 是单写者模型，但重试策略没验证。</li></ul>
<p>两条都不影响本文的结论，但会决定你把这套方法用到什么场景。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>建一个单文件 Worker，绑定你自己的 D1：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">default</span> {
  <span class="tok-k">async</span> <span class="tok-f">fetch</span>(req, env) {
    <span class="tok-k">const</span> db = env.DB;
    <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;CREATE TABLE IF NOT EXISTS probe (id INTEGER PRIMARY KEY, v TEXT NOT NULL CHECK(length(v) &gt; 0))&#39;</span>).<span class="tok-f">run</span>();
    <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;DELETE FROM probe&#39;</span>).<span class="tok-f">run</span>();

    <span class="tok-k">try</span> {
      <span class="tok-k">await</span> db.<span class="tok-f">batch</span>([
        db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe(v) VALUES(&#39;a&#39;)&quot;</span>),
        db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe(v) VALUES(&#39;&#39;)&quot;</span>),
        db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe(v) VALUES(&#39;c&#39;)&quot;</span>),
      ]);
    } <span class="tok-k">catch</span> (e) { console.<span class="tok-f">log</span>(e.message); }

    <span class="tok-k">const</span> { n } = <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT COUNT(*) AS n FROM probe&#39;</span>).<span class="tok-f">first</span>();
    <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(<span class="tok-s">&#39;count=&#39;</span> + n);   <span class="tok-c">// 期望 0</span>
  },
};</code></pre></div>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令</th><th>期望</th></tr></thead><tbody><tr><td><code>batch</code> 是否原子</td><td>上面那段，<code>wrangler dev --local</code> 后 <code>curl localhost:8787</code></td><td><code>count=0</code></td></tr><tr><td>逐条是否不原子</td><td>把 <code>batch</code> 换成三次 <code>run()</code>，循环里 <code>catch</code> 后继续</td><td><code>count=2</code></td></tr><tr><td>绑定上限</td><td>一条语句拼 100 / 101 个 <code>?</code></td><td>100 过，101 报 <code>too many SQL variables</code></td></tr><tr><td>外键</td><td>建父子表，插一条指向不存在父行的子行</td><td><code>FOREIGN KEY constraint failed</code></td></tr><tr><td>时间口径</td><td><code>SELECT datetime(&#39;now&#39;)</code></td><td>与本地时区差 8 小时（UTC）</td></tr><tr><td>本地线上是否一致</td><td>同样的探针跑 <code>wrangler dev --remote</code></td><td>上述五项结果相同</td></tr><tr><td>一次 D1 往返多少钱</td><td>不碰库的 <code>/ping</code> 与 <code>SELECT 1</code> 各打 40 次，取 p50</td><td>远程差约 42ms，本地差约 1ms</td></tr><tr><td>batch 省的是延迟还是 CPU</td><td>同样写 5 行，一次 <code>batch</code> vs 五次 <code>run</code></td><td>远程 239ms vs 446ms，差的全是 4 次往返</td></tr></tbody></table></div>', '', 'teardown', '三条记录第 2 条撞 CHECK 失败，`db.batch()` 之后库里 0 条，循环 `run()` 之后 2 条 —— 错误信息一模一样，只有行数不同，所以吞异常的循环会造出「少了 13 条不知道少在哪」。同一份单文件探针跑 `--local` 与 `--remote`：十二项 SQL 行为全部一致；238ms 里 49ms 是隧道、184ms 是 4 次 D1 往返（一次约 52ms，本地只要 1.6ms）。同样写 5 行，一次 batch 239ms、逐条 446ms —— 慢的是往返次数，不是 SQL。',
        '', 0, 0, 0, 1, '2027-03-13 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = 'batch 是事务，逐条写不是：一次「部分写入」的排查与七组本地/线上对照', content = '## 结论

一次导入把 3 条记录写进 D1，第 2 条撞了唯一约束，结果库里剩 1 条。看到这个现象，第一反应通常是「D1 事务有问题」或者「本地和线上不一致」。

两者都不是。真正的原因在调用方式：

| 写法 | 第 2 条失败时库里剩几条 |
|---|---|
| `db.batch([a, b, c])` | **0**（整个 batch 回滚） |
| 循环 `for (…) await db.prepare(…).run()` | **2**（a 和 c 都在） |

`batch()` 是事务性的，循环不是。这不是 D1 的特性，是 SQL 的常识——但当你把「批量写」写成循环、又在循环里吞掉异常时，症状会变成「数据缺了几条，不知道缺在哪」。

为了确认这不是环境差异，我做了一个单文件 Worker 探针，同一份代码分别跑 `wrangler dev --local`（Miniflare）和 `wrangler dev --remote`（真 D1），七组行为对照**全部一致**。本地跑不出来的问题，基本可以排除「SQL 语义差异」这个方向。

## 一、探针：一个文件，两个环境

探针只做一件事：拿一份固定的 SQL 分别用两种调用方式执行，然后数库里的行数。表是临时的，跑完就删。

```js
// 表结构故意带一个 CHECK：比唯一约束触发得更早、错误信息更明确
CREATE TABLE probe_batch (
  id INTEGER PRIMARY KEY,
  v  TEXT NOT NULL CHECK(length(v) > 0)
)
```

三条语句，中间那条传空串：

```js
await db.batch([
  db.prepare("INSERT INTO probe_batch(v) VALUES(''a'')"),
  db.prepare("INSERT INTO probe_batch(v) VALUES('''')"),   // ← 这里炸
  db.prepare("INSERT INTO probe_batch(v) VALUES(''c'')"),
]);
```

跑法和对比靠两个端口（8792 本地 / 8793 线上），同一份 `index.js`。这一点很重要：如果本地用一份代码、线上用另一份，结论就没法归因。

## 二、两种调用方式的实际差别

### `batch`

```json
{
  "err": "D1_ERROR: CHECK constraint failed: length(v) > 0: SQLITE_CONSTRAINT (extended: SQLITE_CONSTRAINT_CHECK)",
  "count": 0
}
```

第 2 条抛错，整个 batch 抛错，`count` 是 **0**。第一条 `''a''` 也没留下。

### 逐条

```json
{
  "res": ["ok", "err:D1_ERROR: CHECK constraint failed: length(v) > 0: SQLITE_CON…", "ok"],
  "count": 2
}
```

三条各自独立：成功、失败、成功。库里剩 2 条。

这两段输出的差别只有一处：**`count` 是 0 还是 2。** 错误信息完全一样，异常都会被 `try/catch` 接住，日志里看不出区别。如果业务代码写成这样：

```js
for (const row of rows) {
  try {
    await db.prepare(''INSERT …'').bind(...).run();
  } catch (e) {
    log(e);        // ← 记完就继续
  }
}
```

上线后的现象就是「导入了 1000 条，实际只有 987 条，日志里有 13 条错误，但不知道少的是哪 13 条」。改法只有两条：要么用 `batch()` 让它整体失败，要么在循环里累积失败下标、最后统一返回。

### 为什么错误信息带两段

`SQLITE_CONSTRAINT: SQLITE_CONSTRAINT_CHECK` 是「主错误码 + 扩展错误码」。主码只有 19 种，扩展码才区分得出是哪一类约束（CHECK / FOREIGN KEY / UNIQUE / NOT NULL）。日志里只打印前者会丢信息——`SQLITE_CONSTRAINT` 光看主码分不清是唯一键撞了还是外键没对上。

D1 的错误串把两段都给出来了，这一点比自己拼字符串可靠。

## 三、七组本地/线上对照

「本地过了线上不一定过」这句话对 D1 的 SQL 层并不成立。我把容易出差异的地方都测了一遍：

| 项 | 本地（Miniflare） | 线上（真 D1） | 结论 |
|---|---|---|---|
| `sqlite_version()` | `not authorized to use function` | 同 | 两处都禁用 |
| `''a'' LIKE ''A''` | 1 | 1 | 都不区分大小写 |
| `''Ä'' LIKE ''ä''` | 0 | 0 | 只对 ASCII 折叠 |
| `''中'' LIKE ''中''` | 1 | 1 | 中文按字节比 |
| `7 / 2` | 3（`typeof` = integer） | 同 | 整数除法 |
| `7.0 / 2` | 3.5 | 3.5 | 有浮点就按浮点 |
| `json_extract(''{"a":1}'',''$.a'')` | 1 | 1 | 都可用 |
| `PRAGMA foreign_keys` | 1 | 1 | 都开着 |
| 插孤儿行（外键不存在） | `FOREIGN KEY constraint failed` | 同 | 都强制 |
| 单语句绑定变量 100 个 | 通过 | 通过 | 上限 100 |
| 单语句绑定变量 101 个 | `too many SQL variables at offset 234` | 同 | 连 offset 都一样 |
| 一次 `batch` 500 条 | 成功，500 行 | 成功，500 行 | 无语句数上限 |

十二项，零差异。连报错的 `offset` 都一致（`at offset 234`），说明两边走的是同一套解析器逻辑。

这条结论的用处是**排除法**：以后遇到「本地能跑、线上报错」，不必先怀疑 D1 的 SQL 语义，可以直接去看网络、绑定、账户权限那一层。

### 真正会不一样的地方

同一份探针里，唯一「本地和线上都失败」的项，恰好说明什么该怀疑：

```text
sqlite_version() → D1_ERROR: not authorized to use function: sqlite_version
```

不是环境差异，是**平台主动禁用的函数白名单**。D1 只放行一部分 SQLite 内置函数，`sqlite_version`、`load_extension`、文件系统相关的都在黑名单里。这类限制本地和线上同时生效，所以你没法用「本地能跑」证明它可用。

需要区分的三层：

| 层 | 本地与线上 | 排查方向 |
|---|---|---|
| SQL 语义（除法、LIKE、json、约束） | 一致 | 不用怀疑 |
| 内置函数白名单 | 一致（都禁） | 查文档，不要试 |
| 网络、账户、限额、时间 | 不一致 | 先怀疑这一层 |

## 四、三个容易记错的具体数字

### 绑定变量上限是 100，不是 999

SQLite 的默认 `SQLITE_MAX_VARIABLE_NUMBER` 在新版本是 32766，很多文章还在写 999。D1 是 **100**。

实测边界很干净：100 过，101 报 `too many SQL variables`。所以「一次插 500 行」不能写成一条 `INSERT … VALUES (?,?),(?,?),…`，要拆成多条语句放进 `batch()`。

这个数字在导入脚本里最容易踩：`rows` 有 300 条，每条 4 个字段，一条语句拼 1200 个占位符——直接报错，而且错误发生在拼完 SQL 之后，看起来像是 SQL 语法问题。

### 外键是开着的

`PRAGMA foreign_keys` 返回 1，插孤儿行直接失败。这和一些本地 SQLite 客户端相反（命令行默认 `OFF`），所以本地用 CLI 试没问题、线上失败的情况是真会发生的。

本站的 `post_tags` 有外键指向 `posts.id`，删文章时如果没有 `ON DELETE CASCADE`，得先删关联表——这条不是设计选择，是平台行为。

### `datetime(''now'')` 是 UTC

探针在北京时间 23:00 跑，库里写进去的是 `2026-11-29 15:00:00`。八小时差，一天不差。

所以「按天分组」的查询如果直接 `date(created_at)`，跨零点的记录会落到前一天。本站的做法是显示层统一 +8 小时再取日期，库里只存 UTC。这条纪律写在建表那天，但每次写新查询都会想再确认一遍。

## 五、这套结论怎么用

三条可操作的规则：

**写多条必须一起成功的语句，用 `batch()`。** 不要用循环加 try/catch——那是最容易造出「部分写入」的形状，而且失败不会传播。`batch()` 的反面是「一条失败全批失败」，你需要确认业务上要的正是这个。

**导入大批量数据时，按 100 个占位符切块，再放进 `batch()`。** 500 条语句一批是安全的（实测通过），所以切块只需考虑绑定变量数，不用考虑语句数。

**遇到「本地能跑线上报错」，先看作息时间、绑定顺序、账户权限，别先怀疑 SQL。** 十二项对照全部一致这件事，本身就是一个可以省下几小时的结论。

## 六、238ms 里，隧道只占 49ms

上一版这里写着「远程模式的 238ms / 366ms 里有多少是隧道、多少是真 D1，没有拆分」。补上了。

做法是同一份探针加四个端点：`/ping` 完全不碰 D1，`/one` 只做一次 `SELECT 1`，`/b5` 和 `/s5` 做同样的「建表 → 清表 → 写 5 行 → 计数」，唯一差别是一次 `batch` 还是五次 `run`。本机用 keep-alive 单连接串行打 40 次，预热 5 次后取 p50。

| 端点 | 一次请求里的 D1 调用 | 本地 p50 | 远程 p50 | 差 |
|---|---|---|---|---|
| `/ping` | 0 | 4.5 ms | 48.8 ms | 44.3 ms |
| `/one` | 1 | 5.6 ms | 91.0 ms | 85.4 ms |
| `/b5` | 4 | 11.1 ms | 239.0 ms | 227.9 ms |
| `/s5` | 8 | 17.5 ms | 445.7 ms | 428.2 ms |
| `/tx3`（上一版那条） | 4 | 11.7 ms | 234.5 ms | 222.8 ms |

三件事可以直接读出来。

**隧道本身不慢。** `/ping` 全链路上什么都不做，远程 48.8ms、本地 4.5ms，差 44.3ms —— 这一跳包含本机到 wrangler 进程、隧道到 Cloudflare 边缘、Worker 执行、回程。上一版那个 238ms 里，它只占 21%。

**一次 D1 往返约 52ms。** `/s5` 比 `/b5` 多 4 次调用（5 次 `INSERT` 换成 1 次 `batch`），多花 206.7ms，除以 4 是 51.7ms。本地同样多 4 次调用只多 6.4ms，即 1.6ms 一次。差 32 倍 —— 这个倍数才是「远程调试为什么慢」的答案。

**238ms 是往返次数乘出来的。** `/tx3` 一次请求里有 4 次 D1 调用（建表、清表、batch、计数），4 × 46ms ≈ 184ms，加隧道 49ms = 233ms，与实测 234.5ms 对得上。SQL 本身在两条路径上都是毫秒级（本地 `/tx3` 11.7ms）。

这条把上一节的结论推到延迟上：`batch` 不只是「要么全成要么全败」，它还把 N 次网络往返压成 1 次。同样写 5 行，`/b5` 239.0ms、`/s5` 445.7ms —— 慢 87%，一行 SQL 都没变。

远程调试时该数的不是「这条 SQL 快不快」，是「这次请求打了几次库」。

### 这组数不是单次波动

同一端点连跑 40 次，p50 与 p90 的间距都在 6% 以内：

| 端点 | p50 | p90 | 间距 |
|---|---|---|---|
| `/b5` 远程 | 239.0 ms | 250.1 ms | 4.6% |
| `/s5` 远程 | 445.7 ms | 463.8 ms | 4.1% |
| `/ping` 远程 | 48.8 ms | 50.7 ms | 3.9% |

`/s5` 与 `/b5` 相差 206.7ms，比任何一端的抖动都大一个数量级 —— 不是噪声。

一个复现条件要写清楚：我这台机器开着代理环境变量，wrangler 走代理。别人的绝对数字会不同，但「一次往返几十毫秒、请求里的调用次数是主导项」这个量级不会变。

## 七、还没测的两条

- **`batch` 里混 DDL 的原子性**。`CREATE TABLE` 和 `INSERT` 放进同一个 batch 会不会一起回滚，没试。DDL 在 SQLite 里能进事务，但 D1 的 batch 是否允许 DDL 混入，需要单独验。
- **并发请求下的事务隔离**。两个请求同时 `batch` 写同一行，谁赢、会不会 `SQLITE_BUSY`，没测。D1 是单写者模型，但重试策略没验证。

两条都不影响本文的结论，但会决定你把这套方法用到什么场景。

## 怎么自己验一遍

建一个单文件 Worker，绑定你自己的 D1：

```js
export default {
  async fetch(req, env) {
    const db = env.DB;
    await db.prepare(''CREATE TABLE IF NOT EXISTS probe (id INTEGER PRIMARY KEY, v TEXT NOT NULL CHECK(length(v) > 0))'').run();
    await db.prepare(''DELETE FROM probe'').run();

    try {
      await db.batch([
        db.prepare("INSERT INTO probe(v) VALUES(''a'')"),
        db.prepare("INSERT INTO probe(v) VALUES('''')"),
        db.prepare("INSERT INTO probe(v) VALUES(''c'')"),
      ]);
    } catch (e) { console.log(e.message); }

    const { n } = await db.prepare(''SELECT COUNT(*) AS n FROM probe'').first();
    return new Response(''count='' + n);   // 期望 0
  },
};
```

| 要验的事 | 命令 | 期望 |
|---|---|---|
| `batch` 是否原子 | 上面那段，`wrangler dev --local` 后 `curl localhost:8787` | `count=0` |
| 逐条是否不原子 | 把 `batch` 换成三次 `run()`，循环里 `catch` 后继续 | `count=2` |
| 绑定上限 | 一条语句拼 100 / 101 个 `?` | 100 过，101 报 `too many SQL variables` |
| 外键 | 建父子表，插一条指向不存在父行的子行 | `FOREIGN KEY constraint failed` |
| 时间口径 | `SELECT datetime(''now'')` | 与本地时区差 8 小时（UTC） |
| 本地线上是否一致 | 同样的探针跑 `wrangler dev --remote` | 上述五项结果相同 |
| 一次 D1 往返多少钱 | 不碰库的 `/ping` 与 `SELECT 1` 各打 40 次，取 p50 | 远程差约 42ms，本地差约 1ms |
| batch 省的是延迟还是 CPU | 同样写 5 行，一次 `batch` vs 五次 `run` | 远程 239ms vs 446ms，差的全是 4 次往返 |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一次导入把 3 条记录写进 D1，第 2 条撞了唯一约束，结果库里剩 1 条。看到这个现象，第一反应通常是「D1 事务有问题」或者「本地和线上不一致」。</p>
<p>两者都不是。真正的原因在调用方式：</p>
<div class="table-wrap"><table><thead><tr><th>写法</th><th>第 2 条失败时库里剩几条</th></tr></thead><tbody><tr><td><code>db.batch([a, b, c])</code></td><td><strong>0</strong>（整个 batch 回滚）</td></tr><tr><td>循环 <code>for (…) await db.prepare(…).run()</code></td><td><strong>2</strong>（a 和 c 都在）</td></tr></tbody></table></div>
<p><code>batch()</code> 是事务性的，循环不是。这不是 D1 的特性，是 SQL 的常识——但当你把「批量写」写成循环、又在循环里吞掉异常时，症状会变成「数据缺了几条，不知道缺在哪」。</p>
<p>为了确认这不是环境差异，我做了一个单文件 Worker 探针，同一份代码分别跑 <code>wrangler dev --local</code>（Miniflare）和 <code>wrangler dev --remote</code>（真 D1），七组行为对照<strong>全部一致</strong>。本地跑不出来的问题，基本可以排除「SQL 语义差异」这个方向。</p>
<h2 id="一-探针-一个文件-两个环境"><a class="h-anchor" href="#一-探针-一个文件-两个环境">#</a>一、探针：一个文件，两个环境</h2>
<p>探针只做一件事：拿一份固定的 SQL 分别用两种调用方式执行，然后数库里的行数。表是临时的，跑完就删。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 表结构故意带一个 CHECK：比唯一约束触发得更早、错误信息更明确</span>
CREATE TABLE probe_batch (
  id INTEGER PRIMARY KEY,
  v  TEXT NOT NULL <span class="tok-f">CHECK</span>(<span class="tok-f">length</span>(v) &gt; <span class="tok-n">0</span>)
)</code></pre></div>
<p>三条语句，中间那条传空串：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">await</span> db.<span class="tok-f">batch</span>([
  db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe_batch(v) VALUES(&#39;a&#39;)&quot;</span>),
  db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe_batch(v) VALUES(&#39;&#39;)&quot;</span>),   <span class="tok-c">// ← 这里炸</span>
  db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe_batch(v) VALUES(&#39;c&#39;)&quot;</span>),
]);</code></pre></div>
<p>跑法和对比靠两个端口（8792 本地 / 8793 线上），同一份 <code>index.js</code>。这一点很重要：如果本地用一份代码、线上用另一份，结论就没法归因。</p>
<h2 id="二-两种调用方式的实际差别"><a class="h-anchor" href="#二-两种调用方式的实际差别">#</a>二、两种调用方式的实际差别</h2>
<h3 id="batch"><a class="h-anchor" href="#batch">#</a><code>batch</code></h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{
  <span class="tok-s">&quot;err&quot;</span>: <span class="tok-s">&quot;D1_ERROR: CHECK constraint failed: length(v) &gt; 0: SQLITE_CONSTRAINT (extended: SQLITE_CONSTRAINT_CHECK)&quot;</span>,
  <span class="tok-s">&quot;count&quot;</span>: <span class="tok-n">0</span>
}</code></pre></div>
<p>第 2 条抛错，整个 batch 抛错，<code>count</code> 是 <strong>0</strong>。第一条 <code>&#39;a&#39;</code> 也没留下。</p>
<h3 id="逐条"><a class="h-anchor" href="#逐条">#</a>逐条</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{
  <span class="tok-s">&quot;res&quot;</span>: [<span class="tok-s">&quot;ok&quot;</span>, <span class="tok-s">&quot;err:D1_ERROR: CHECK constraint failed: length(v) &gt; 0: SQLITE_CON…&quot;</span>, <span class="tok-s">&quot;ok&quot;</span>],
  <span class="tok-s">&quot;count&quot;</span>: <span class="tok-n">2</span>
}</code></pre></div>
<p>三条各自独立：成功、失败、成功。库里剩 2 条。</p>
<p>这两段输出的差别只有一处：<strong><code>count</code> 是 0 还是 2。</strong> 错误信息完全一样，异常都会被 <code>try/catch</code> 接住，日志里看不出区别。如果业务代码写成这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">for</span> (<span class="tok-k">const</span> row <span class="tok-k">of</span> rows) {
  <span class="tok-k">try</span> {
    <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;INSERT …&#39;</span>).<span class="tok-f">bind</span>(...).<span class="tok-f">run</span>();
  } <span class="tok-k">catch</span> (e) {
    <span class="tok-f">log</span>(e);        <span class="tok-c">// ← 记完就继续</span>
  }
}</code></pre></div>
<p>上线后的现象就是「导入了 1000 条，实际只有 987 条，日志里有 13 条错误，但不知道少的是哪 13 条」。改法只有两条：要么用 <code>batch()</code> 让它整体失败，要么在循环里累积失败下标、最后统一返回。</p>
<h3 id="为什么错误信息带两段"><a class="h-anchor" href="#为什么错误信息带两段">#</a>为什么错误信息带两段</h3>
<p><code>SQLITE_CONSTRAINT: SQLITE_CONSTRAINT_CHECK</code> 是「主错误码 + 扩展错误码」。主码只有 19 种，扩展码才区分得出是哪一类约束（CHECK / FOREIGN KEY / UNIQUE / NOT NULL）。日志里只打印前者会丢信息——<code>SQLITE_CONSTRAINT</code> 光看主码分不清是唯一键撞了还是外键没对上。</p>
<p>D1 的错误串把两段都给出来了，这一点比自己拼字符串可靠。</p>
<h2 id="三-七组本地-线上对照"><a class="h-anchor" href="#三-七组本地-线上对照">#</a>三、七组本地/线上对照</h2>
<p>「本地过了线上不一定过」这句话对 D1 的 SQL 层并不成立。我把容易出差异的地方都测了一遍：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>本地（Miniflare）</th><th>线上（真 D1）</th><th>结论</th></tr></thead><tbody><tr><td><code>sqlite_version()</code></td><td><code>not authorized to use function</code></td><td>同</td><td>两处都禁用</td></tr><tr><td><code>&#39;a&#39; LIKE &#39;A&#39;</code></td><td>1</td><td>1</td><td>都不区分大小写</td></tr><tr><td><code>&#39;Ä&#39; LIKE &#39;ä&#39;</code></td><td>0</td><td>0</td><td>只对 ASCII 折叠</td></tr><tr><td><code>&#39;中&#39; LIKE &#39;中&#39;</code></td><td>1</td><td>1</td><td>中文按字节比</td></tr><tr><td><code>7 / 2</code></td><td>3（<code>typeof</code> = integer）</td><td>同</td><td>整数除法</td></tr><tr><td><code>7.0 / 2</code></td><td>3.5</td><td>3.5</td><td>有浮点就按浮点</td></tr><tr><td><code>json_extract(&#39;{&quot;a&quot;:1}&#39;,&#39;$.a&#39;)</code></td><td>1</td><td>1</td><td>都可用</td></tr><tr><td><code>PRAGMA foreign_keys</code></td><td>1</td><td>1</td><td>都开着</td></tr><tr><td>插孤儿行（外键不存在）</td><td><code>FOREIGN KEY constraint failed</code></td><td>同</td><td>都强制</td></tr><tr><td>单语句绑定变量 100 个</td><td>通过</td><td>通过</td><td>上限 100</td></tr><tr><td>单语句绑定变量 101 个</td><td><code>too many SQL variables at offset 234</code></td><td>同</td><td>连 offset 都一样</td></tr><tr><td>一次 <code>batch</code> 500 条</td><td>成功，500 行</td><td>成功，500 行</td><td>无语句数上限</td></tr></tbody></table></div>
<p>十二项，零差异。连报错的 <code>offset</code> 都一致（<code>at offset 234</code>），说明两边走的是同一套解析器逻辑。</p>
<p>这条结论的用处是<strong>排除法</strong>：以后遇到「本地能跑、线上报错」，不必先怀疑 D1 的 SQL 语义，可以直接去看网络、绑定、账户权限那一层。</p>
<h3 id="真正会不一样的地方"><a class="h-anchor" href="#真正会不一样的地方">#</a>真正会不一样的地方</h3>
<p>同一份探针里，唯一「本地和线上都失败」的项，恰好说明什么该怀疑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">sqlite_version() → D1_ERROR: not authorized to use function: sqlite_version</code></pre></div>
<p>不是环境差异，是<strong>平台主动禁用的函数白名单</strong>。D1 只放行一部分 SQLite 内置函数，<code>sqlite_version</code>、<code>load_extension</code>、文件系统相关的都在黑名单里。这类限制本地和线上同时生效，所以你没法用「本地能跑」证明它可用。</p>
<p>需要区分的三层：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>本地与线上</th><th>排查方向</th></tr></thead><tbody><tr><td>SQL 语义（除法、LIKE、json、约束）</td><td>一致</td><td>不用怀疑</td></tr><tr><td>内置函数白名单</td><td>一致（都禁）</td><td>查文档，不要试</td></tr><tr><td>网络、账户、限额、时间</td><td>不一致</td><td>先怀疑这一层</td></tr></tbody></table></div>
<h2 id="四-三个容易记错的具体数字"><a class="h-anchor" href="#四-三个容易记错的具体数字">#</a>四、三个容易记错的具体数字</h2>
<h3 id="绑定变量上限是-100-不是-999"><a class="h-anchor" href="#绑定变量上限是-100-不是-999">#</a>绑定变量上限是 100，不是 999</h3>
<p>SQLite 的默认 <code>SQLITE_MAX_VARIABLE_NUMBER</code> 在新版本是 32766，很多文章还在写 999。D1 是 <strong>100</strong>。</p>
<p>实测边界很干净：100 过，101 报 <code>too many SQL variables</code>。所以「一次插 500 行」不能写成一条 <code>INSERT … VALUES (?,?),(?,?),…</code>，要拆成多条语句放进 <code>batch()</code>。</p>
<p>这个数字在导入脚本里最容易踩：<code>rows</code> 有 300 条，每条 4 个字段，一条语句拼 1200 个占位符——直接报错，而且错误发生在拼完 SQL 之后，看起来像是 SQL 语法问题。</p>
<h3 id="外键是开着的"><a class="h-anchor" href="#外键是开着的">#</a>外键是开着的</h3>
<p><code>PRAGMA foreign_keys</code> 返回 1，插孤儿行直接失败。这和一些本地 SQLite 客户端相反（命令行默认 <code>OFF</code>），所以本地用 CLI 试没问题、线上失败的情况是真会发生的。</p>
<p>本站的 <code>post_tags</code> 有外键指向 <code>posts.id</code>，删文章时如果没有 <code>ON DELETE CASCADE</code>，得先删关联表——这条不是设计选择，是平台行为。</p>
<h3 id="datetime-now-是-utc"><a class="h-anchor" href="#datetime-now-是-utc">#</a><code>datetime(&#39;now&#39;)</code> 是 UTC</h3>
<p>探针在北京时间 23:00 跑，库里写进去的是 <code>2026-11-29 15:00:00</code>。八小时差，一天不差。</p>
<p>所以「按天分组」的查询如果直接 <code>date(created_at)</code>，跨零点的记录会落到前一天。本站的做法是显示层统一 +8 小时再取日期，库里只存 UTC。这条纪律写在建表那天，但每次写新查询都会想再确认一遍。</p>
<h2 id="五-这套结论怎么用"><a class="h-anchor" href="#五-这套结论怎么用">#</a>五、这套结论怎么用</h2>
<p>三条可操作的规则：</p>
<p><strong>写多条必须一起成功的语句，用 <code>batch()</code>。</strong> 不要用循环加 try/catch——那是最容易造出「部分写入」的形状，而且失败不会传播。<code>batch()</code> 的反面是「一条失败全批失败」，你需要确认业务上要的正是这个。</p>
<p><strong>导入大批量数据时，按 100 个占位符切块，再放进 <code>batch()</code>。</strong> 500 条语句一批是安全的（实测通过），所以切块只需考虑绑定变量数，不用考虑语句数。</p>
<p><strong>遇到「本地能跑线上报错」，先看作息时间、绑定顺序、账户权限，别先怀疑 SQL。</strong> 十二项对照全部一致这件事，本身就是一个可以省下几小时的结论。</p>
<h2 id="六-238ms-里-隧道只占-49ms"><a class="h-anchor" href="#六-238ms-里-隧道只占-49ms">#</a>六、238ms 里，隧道只占 49ms</h2>
<p>上一版这里写着「远程模式的 238ms / 366ms 里有多少是隧道、多少是真 D1，没有拆分」。补上了。</p>
<p>做法是同一份探针加四个端点：<code>/ping</code> 完全不碰 D1，<code>/one</code> 只做一次 <code>SELECT 1</code>，<code>/b5</code> 和 <code>/s5</code> 做同样的「建表 → 清表 → 写 5 行 → 计数」，唯一差别是一次 <code>batch</code> 还是五次 <code>run</code>。本机用 keep-alive 单连接串行打 40 次，预热 5 次后取 p50。</p>
<div class="table-wrap"><table><thead><tr><th>端点</th><th>一次请求里的 D1 调用</th><th>本地 p50</th><th>远程 p50</th><th>差</th></tr></thead><tbody><tr><td><code>/ping</code></td><td>0</td><td>4.5 ms</td><td>48.8 ms</td><td>44.3 ms</td></tr><tr><td><code>/one</code></td><td>1</td><td>5.6 ms</td><td>91.0 ms</td><td>85.4 ms</td></tr><tr><td><code>/b5</code></td><td>4</td><td>11.1 ms</td><td>239.0 ms</td><td>227.9 ms</td></tr><tr><td><code>/s5</code></td><td>8</td><td>17.5 ms</td><td>445.7 ms</td><td>428.2 ms</td></tr><tr><td><code>/tx3</code>（上一版那条）</td><td>4</td><td>11.7 ms</td><td>234.5 ms</td><td>222.8 ms</td></tr></tbody></table></div>
<p>三件事可以直接读出来。</p>
<p><strong>隧道本身不慢。</strong> <code>/ping</code> 全链路上什么都不做，远程 48.8ms、本地 4.5ms，差 44.3ms —— 这一跳包含本机到 wrangler 进程、隧道到 Cloudflare 边缘、Worker 执行、回程。上一版那个 238ms 里，它只占 21%。</p>
<p><strong>一次 D1 往返约 52ms。</strong> <code>/s5</code> 比 <code>/b5</code> 多 4 次调用（5 次 <code>INSERT</code> 换成 1 次 <code>batch</code>），多花 206.7ms，除以 4 是 51.7ms。本地同样多 4 次调用只多 6.4ms，即 1.6ms 一次。差 32 倍 —— 这个倍数才是「远程调试为什么慢」的答案。</p>
<p><strong>238ms 是往返次数乘出来的。</strong> <code>/tx3</code> 一次请求里有 4 次 D1 调用（建表、清表、batch、计数），4 × 46ms ≈ 184ms，加隧道 49ms = 233ms，与实测 234.5ms 对得上。SQL 本身在两条路径上都是毫秒级（本地 <code>/tx3</code> 11.7ms）。</p>
<p>这条把上一节的结论推到延迟上：<code>batch</code> 不只是「要么全成要么全败」，它还把 N 次网络往返压成 1 次。同样写 5 行，<code>/b5</code> 239.0ms、<code>/s5</code> 445.7ms —— 慢 87%，一行 SQL 都没变。</p>
<p>远程调试时该数的不是「这条 SQL 快不快」，是「这次请求打了几次库」。</p>
<h3 id="这组数不是单次波动"><a class="h-anchor" href="#这组数不是单次波动">#</a>这组数不是单次波动</h3>
<p>同一端点连跑 40 次，p50 与 p90 的间距都在 6% 以内：</p>
<div class="table-wrap"><table><thead><tr><th>端点</th><th>p50</th><th>p90</th><th>间距</th></tr></thead><tbody><tr><td><code>/b5</code> 远程</td><td>239.0 ms</td><td>250.1 ms</td><td>4.6%</td></tr><tr><td><code>/s5</code> 远程</td><td>445.7 ms</td><td>463.8 ms</td><td>4.1%</td></tr><tr><td><code>/ping</code> 远程</td><td>48.8 ms</td><td>50.7 ms</td><td>3.9%</td></tr></tbody></table></div>
<p><code>/s5</code> 与 <code>/b5</code> 相差 206.7ms，比任何一端的抖动都大一个数量级 —— 不是噪声。</p>
<p>一个复现条件要写清楚：我这台机器开着代理环境变量，wrangler 走代理。别人的绝对数字会不同，但「一次往返几十毫秒、请求里的调用次数是主导项」这个量级不会变。</p>
<h2 id="七-还没测的两条"><a class="h-anchor" href="#七-还没测的两条">#</a>七、还没测的两条</h2>
<ul><li><strong><code>batch</code> 里混 DDL 的原子性</strong>。<code>CREATE TABLE</code> 和 <code>INSERT</code> 放进同一个 batch 会不会一起回滚，没试。DDL 在 SQLite 里能进事务，但 D1 的 batch 是否允许 DDL 混入，需要单独验。</li><li><strong>并发请求下的事务隔离</strong>。两个请求同时 <code>batch</code> 写同一行，谁赢、会不会 <code>SQLITE_BUSY</code>，没测。D1 是单写者模型，但重试策略没验证。</li></ul>
<p>两条都不影响本文的结论，但会决定你把这套方法用到什么场景。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>建一个单文件 Worker，绑定你自己的 D1：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">default</span> {
  <span class="tok-k">async</span> <span class="tok-f">fetch</span>(req, env) {
    <span class="tok-k">const</span> db = env.DB;
    <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;CREATE TABLE IF NOT EXISTS probe (id INTEGER PRIMARY KEY, v TEXT NOT NULL CHECK(length(v) &gt; 0))&#39;</span>).<span class="tok-f">run</span>();
    <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;DELETE FROM probe&#39;</span>).<span class="tok-f">run</span>();

    <span class="tok-k">try</span> {
      <span class="tok-k">await</span> db.<span class="tok-f">batch</span>([
        db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe(v) VALUES(&#39;a&#39;)&quot;</span>),
        db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe(v) VALUES(&#39;&#39;)&quot;</span>),
        db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;INSERT INTO probe(v) VALUES(&#39;c&#39;)&quot;</span>),
      ]);
    } <span class="tok-k">catch</span> (e) { console.<span class="tok-f">log</span>(e.message); }

    <span class="tok-k">const</span> { n } = <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT COUNT(*) AS n FROM probe&#39;</span>).<span class="tok-f">first</span>();
    <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(<span class="tok-s">&#39;count=&#39;</span> + n);   <span class="tok-c">// 期望 0</span>
  },
};</code></pre></div>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令</th><th>期望</th></tr></thead><tbody><tr><td><code>batch</code> 是否原子</td><td>上面那段，<code>wrangler dev --local</code> 后 <code>curl localhost:8787</code></td><td><code>count=0</code></td></tr><tr><td>逐条是否不原子</td><td>把 <code>batch</code> 换成三次 <code>run()</code>，循环里 <code>catch</code> 后继续</td><td><code>count=2</code></td></tr><tr><td>绑定上限</td><td>一条语句拼 100 / 101 个 <code>?</code></td><td>100 过，101 报 <code>too many SQL variables</code></td></tr><tr><td>外键</td><td>建父子表，插一条指向不存在父行的子行</td><td><code>FOREIGN KEY constraint failed</code></td></tr><tr><td>时间口径</td><td><code>SELECT datetime(&#39;now&#39;)</code></td><td>与本地时区差 8 小时（UTC）</td></tr><tr><td>本地线上是否一致</td><td>同样的探针跑 <code>wrangler dev --remote</code></td><td>上述五项结果相同</td></tr><tr><td>一次 D1 往返多少钱</td><td>不碰库的 <code>/ping</code> 与 <code>SELECT 1</code> 各打 40 次，取 p50</td><td>远程差约 42ms，本地差约 1ms</td></tr><tr><td>batch 省的是延迟还是 CPU</td><td>同样写 5 行，一次 <code>batch</code> vs 五次 <code>run</code></td><td>远程 239ms vs 446ms，差的全是 4 次往返</td></tr></tbody></table></div>', cover_body = '',
                 summary = '三条记录第 2 条撞 CHECK 失败，`db.batch()` 之后库里 0 条，循环 `run()` 之后 2 条 —— 错误信息一模一样，只有行数不同，所以吞异常的循环会造出「少了 13 条不知道少在哪」。同一份单文件探针跑 `--local` 与 `--remote`：十二项 SQL 行为全部一致；238ms 里 49ms 是隧道、184ms 是 4 次 D1 往返（一次约 52ms，本地只要 1.6ms）。同样写 5 行，一次 batch 239ms、逐条 446ms —— 慢的是往返次数，不是 SQL。', category = 'teardown',
                 published_at = '2027-03-13 01:00:00', updated_at = datetime('now')
  WHERE slug = 'd1-batch-atomicity';

INSERT INTO tags (name) VALUES ('d1') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'd1-batch-atomicity' AND t.name = 'd1';
INSERT INTO tags (name) VALUES ('sqlite') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'd1-batch-atomicity' AND t.name = 'sqlite';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'd1-batch-atomicity' AND t.name = 'testing';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('css-budget-history', '119 次提交的 CSS：gzip 从 4.4 KB 长到 50 KB，再用一次提交砍回 22.6 KB', '## 结论

本站的 `public/style.css` 到今天为止被改过 119 次。把每一次的产物拉出来算 gzip，得到的曲线是：

- 起点 **4,414 字节**（2026-10-31，第一版）
- 峰值 **50,466 字节**（2026-11-29 11:46）
- 当前 **22,665 字节**（2026-11-29 19:29，源/产物分离之后）

29 天涨了 11.4 倍，然后在一次提交里掉回一半以下。中间有一次「按路由拆 CSS」的尝试，把字节砍掉 24% 却在 FCP 上看不出差别，两天后回滚；真正解决问题的是另一次拆分——不是拆文件，是拆「注释」和「代码」。

这条曲线是我今天用 `git log` 回放算出来的，不是凭印象画的：

```bash
# 每一次提交的产物都取出来量 gzip -9
git log --format=%H -- public/style.css | while read h; do
  printf "%s %s\n" "$(git show $h:public/style.css | gzip -9 | wc -c)" "$h"
done
```

这件事值得写成文章，因为「CSS 会不会越写越大」这个问题，答案取决于你怎么量。用文件大小量，你只会得出「代码多了」；用 gzip 量，你会看到**一半以上的体积和样式无关**。

## 一、曲线：十九个节点

全量 119 行放在附录太长，挑出形状变化明显的十九个：

| 日期 | 提交 | gzip(B) | 增量 | 做了什么 |
|---|---|---|---|---|
| 10-31 | `11fdf36` | 4,414 | — | 第一版：首页 + 文章页 + 一个后台 |
| 10-31 | `9d38fd7` | 8,110 | +2,354 | 六套风格主题，读者可自选 |
| 11-02 | `9a5921c` | 9,811 | +1,701 | 后台改成侧栏在左、写作在右 |
| 11-03 | `f305521` | 12,976 | +3,165 | 首屏服务端渲染 + 三层缓存 + SEO |
| 11-08 | `6fd1cd5` | 14,007 | +1,031 | 系列连载机制 |
| 11-12 | `2fe3d26` | 17,533 | +3,524 | 侧边目录 + 锚点 + 行号 + 打印样式 + 标题卡 |
| 11-14 | `5ad3e96` | 23,413 | +1,737 | 搜索高亮、评论折叠骨架、阅读进度 |
| 11-17 | `125feb8` | 20,243 | **−3,170** | 按路由拆 CSS（第一次拆分尝试） |
| 11-18 | `55c3f59` | 23,781 | +3,538 | **回滚**上面那次拆分 |
| 11-20 | `710b7cf` | 28,448 | +1,782 | 复制链接 / 灯箱 / 搜索快捷键 / 主题过渡 |
| 11-22 | `82e4b84` | 33,025 | +2,233 | 静态资源 SRI + 内容哈希 + Monaco 编辑器 |
| 11-22 | `a88e152` | 37,445 | +1,313 | 后台六页（版本历史 / 审计 / 评论审核 …） |
| 11-27 | `2355f5e` | 35,380 | **−3,593** | 下架「安知鱼」主题，装饰收干净 |
| 11-28 | `87f5573` | 42,394 | **+4,493** | 整站换卡片风：渐变横幅 + 双列大封面卡 + 300px 侧栏 |
| 11-28 | `03a9288` | 47,238 | +2,330 | 手机换成一套独立排法 |
| 11-28 | `c9adcc4` | 49,970 | +1,289 | 审计 P2 五条（表头折行 / 404 居中 / 系列页留白） |
| 11-29 | `58b7098` | **50,466** | +136 | 卡片补摘要（峰值） |
| 11-29 | `3d27321` | **22,593** | **−27,873** | 源与产物分离：产物只留剥注释的 CSS |
| 11-29 | `c3038d1` | 22,646 | +53 | 正文色同温、封面分五束色相 |
| 11-29 | `6ece14c` | 22,665 | +19 | 体检五处（当前） |

三次下跌，三种原因：一次是删功能（下架主题），一次是把字节挪出下载路径（源/产物分离），一次是回滚（拆路由）。

## 二、涨得最猛的四次，都不是「样式写多了」

看增量最大的四笔：

| 提交 | 增量 | 表面原因 | 真实原因 |
|---|---|---|---|
| `87f5573` | +4,493 | 整站换卡片风 | 新增 12 个卡组件 × 三态（默认/hover/深色） |
| `2fe3d26` | +3,524 | 阅读体验 | 目录 + 锚点 + 行号 + 打印样式 + 标题卡，五件事一次做完 |
| `f305521` | +3,165 | SSR + 缓存 | 骨架屏三态 + JSON-LD 配套样式 |
| `03a9288` | +2,330 | 手机独立排法 | 三个断点 × 每个断点的容器都有独立覆盖 |

四次里有三次是「一次提交做了五件事」。这是单人项目的常态：你在同一个晚上把相关的改动一起做完、一起提交。代价是体积一次性跳一个台阶，而台阶落下来之后再想拆就难了。

真正和「样式」有关的只有第一次（卡组件三态）。其余三次是**结构变化带来的覆盖规则**——每加一个断点，原有的规则就要在新断点里被覆盖一遍。

这也是为什么最后那条曲线能掉 55%：**注释和分组占了下载量的一半**。这个站只有一个人维护，注释写得比代码长，每条坑都有一行说明（`/* 704 是正文宽不是页面宽 */`、`/* ::after 里的字符不进无障碍树 */`）。注释对 gzip 的压缩率很不友好——中文注释的熵高，压缩不动。

## 三、第一次拆分：按路由拆，砍 24%，看不出效果

11-17 那次的思路是「首页不需要文章页的样式，文章页不需要后台的样式」。结果：23,413 → 20,243，砍掉 3,170 字节（13.5%）。当时记的是 24%~26% 的字节减少（原始体积口径更大）。

上线后测 FCP：

| 缓存状态 | 拆分前 | 拆分后 |
|---|---|---|
| 冷缓存 | 基线 | 互有胜负（差值在噪声内） |
| 热缓存 | 基线 | 无差别 |

两点观察让这条路走不通：

**一是请求数变多。** 一个文件变成三个，浏览器要发三次请求。本地测的一直是「首屏可用时间」，而首屏还要等第二个文件到了才不闪——拆出来的文件互相依赖，反而多了一次往返。

**二是缓存失效变碎。** 改一个首页规则，三个文件的哈希都可能变（共享的 token 在基础文件里，改一次全部重算）。一年强缓存在这里变成了一年强失效。

两天后回滚。这条记在 PITFALLS 里，明确写着「不再做」。

## 四、第二次拆分：源与产物，砍 55%，一行样式没动

11-29 那次的思路完全不同：不拆文件，拆「给人看的」和「给浏览器看的」。

```
src/style.css    172,112 B   带注释、带分组、带坑说明
public/style.css 124,903 B   剥掉注释的产物
```

同一次提交的 gzip：50,466 → 22,593。**用户下载的字节少了 55%，一行样式没变。**

关键差别：

| | 按路由拆 | 源/产物拆 |
|---|---|---|
| 请求数 | 1 → 3 | 不变 |
| 缓存粒度 | 变碎 | 不变 |
| 字节减少 | 13.5% | 55% |
| 样式行为 | 完全不变 | 完全不变 |
| 维护成本 | 要知道哪条规则属于哪个路由 | 无（构建时剥注释） |

评论占一半以上的这件事，只有量了才知道。之前所有人（包括我）对「CSS 有 50 KB」的直觉都是「样式太多了」，实际是「注释太多了」。

代价是新增一个构建步骤：改 `src/style.css` 之后必须跑 `build:css`，否则产物还是旧的，浏览器里看不到任何变化。这个坑很钝——你改了源、刷新页面、没反应，第一个怀疑的是缓存，第二个怀疑的是选择器优先级，最后才想到产物没重建。

防法是把它塞进 `deploy` 的第一步（`build:sri` 会先跑 `build-css`），再加一条断言：产物必须与「源剥注释后」的结果一致。这条断言的实际作用是「防止有人直接改产物」——改产物很爽，但下一次构建就没了。

## 五、预算不是「现在够小」，是「不许变大」

现在的预算是 `mainGzip: 26000`，实测 22,665，余量 3,335。

这条数字的意义和之前不同。旧口径是 48,000，而 47696 时余量只有 304 字节——那时候加一条规则要先删一条。新口径下有了 3,335 的余量，看起来宽松，但**它是按「剥注释后的产物」定的**，不是按「源文件」定的。所以：

- 加样式：按产物算，3,335 够写 20~30 条规则
- 加注释：不进产物，随便写
- 加主题：每个皮肤文件单独算，单文件 ≤ 2,000 B

第三条是另一种预算，比总预算更硬。八套主题里每一套都在 2,000 字节以内，理由不是「文件小好看」，而是：

**一旦允许皮肤无限长，遇到读不清的地方就会加一层 `text-shadow` 或 `filter` 去糊，而不是把颜色算对。**

2000 字节逼着每次改主题都先想「是不是该改 token」。八套主题加起来约 9 KB，占总量 40%——但它们换来的是「换主题不改一处正文样式」，这笔账划得来。

### 预算的三个层级

| 层级 | 上限 | 守什么 |
|---|---|---|
| 总体（产物 gzip） | 26,000 | 单次首屏的传输量 |
| 单文件增长 | 基线 +10% | 一次提交不许把某个文件撑大 10% 以上 |
| 单个皮肤文件 | 2,000 B | 皮肤不许堆装饰 |

第二层最容易被忽略：它不设绝对值，设的是**相对基线的增长**。绝对值那条（26,000）只在总量上把关，一个 900 字节的文件涨到 1,800 也不会触发它。加一个文件到基线表时如果忘了登记，就只有绝对值闸、没有增长闸——这条是我在加第八套主题时漏掉的，后来补进了检查脚本。

## 六、这条曲线能预测什么

把 119 次提交的增量和功能规模对照，有两个规律：

**功能级改动必然 +1.5~4.5 KB。** 十一次「一次做五件事」的提交，增量落在 1,313~4,493，中位数约 2,300。这个数字可以用来做估算：下个季度计划加五个功能块，CSS 会涨 10 KB 左右。

**删除省不下多少。** 下架一整套主题（45 条规则、约 400 行）只省了 3,593 字节——因为那套主题的规则大多和被复用的 base 重合，删掉的是它独占的那部分。想靠「清理死代码」让 CSS 变小，收益远低于期望值；本站扫过两遍零引用类名，结果是 0 个真死（`ava-t*` 那组是运行时拼的，静态扫不到）。

真正的减重只有一条路：**让下载路径里不含人不看的东西。** 这条比任何重构都有效，而且零风险——因为它不改变任何一个字节的样式行为。

## 怎么自己验一遍

| 要验的事 | 命令 | 期望 |
|---|---|---|
| 当前产物体积 | `node scripts/check-size.mjs` | gzip ≈ 22,665，≤ 26,000 |
| 历史曲线 | 上面那段 `git log` 循环 | 119 行，首行 4,414，峰值 50,466 |
| 源与产物是否一致 | `node scripts/build-css.mjs --check` | 无输出；直接改产物会红 |
| 改了源有没有生效 | 改 `src/style.css` 一处颜色 → `npm run build:css` → 刷新 | 不跑构建则页面不变 |
| 皮肤体积 | `ls -l public/theme/*.css` | 每个 ≤ 2,000 B |
| 基线是否登记 | 看 `scripts/.size-baseline.json` | 每个 CSS 文件一条；漏一条只剩绝对闸 |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>本站的 <code>public/style.css</code> 到今天为止被改过 119 次。把每一次的产物拉出来算 gzip，得到的曲线是：</p>
<ul><li>起点 <strong>4,414 字节</strong>（2026-10-31，第一版）</li><li>峰值 <strong>50,466 字节</strong>（2026-11-29 11:46）</li><li>当前 <strong>22,665 字节</strong>（2026-11-29 19:29，源/产物分离之后）</li></ul>
<p>29 天涨了 11.4 倍，然后在一次提交里掉回一半以下。中间有一次「按路由拆 CSS」的尝试，把字节砍掉 24% 却在 FCP 上看不出差别，两天后回滚；真正解决问题的是另一次拆分——不是拆文件，是拆「注释」和「代码」。</p>
<p>这条曲线是我今天用 <code>git log</code> 回放算出来的，不是凭印象画的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 每一次提交的产物都取出来量 gzip -9</span>
<span class="tok-k">git</span> log --format=%H -- public/style.css | <span class="tok-k">while</span> read h; <span class="tok-k">do</span>
  printf <span class="tok-s">&quot;%s %s\n&quot;</span> <span class="tok-s">&quot;$(git show $h:public/style.css | gzip -9 | wc -c)&quot;</span> <span class="tok-s">&quot;$h&quot;</span>
<span class="tok-k">done</span></code></pre></div>
<p>这件事值得写成文章，因为「CSS 会不会越写越大」这个问题，答案取决于你怎么量。用文件大小量，你只会得出「代码多了」；用 gzip 量，你会看到<strong>一半以上的体积和样式无关</strong>。</p>
<h2 id="一-曲线-十九个节点"><a class="h-anchor" href="#一-曲线-十九个节点">#</a>一、曲线：十九个节点</h2>
<p>全量 119 行放在附录太长，挑出形状变化明显的十九个：</p>
<div class="table-wrap"><table><thead><tr><th>日期</th><th>提交</th><th>gzip(B)</th><th>增量</th><th>做了什么</th></tr></thead><tbody><tr><td>10-31</td><td><code>11fdf36</code></td><td>4,414</td><td>—</td><td>第一版：首页 + 文章页 + 一个后台</td></tr><tr><td>10-31</td><td><code>9d38fd7</code></td><td>8,110</td><td>+2,354</td><td>六套风格主题，读者可自选</td></tr><tr><td>11-02</td><td><code>9a5921c</code></td><td>9,811</td><td>+1,701</td><td>后台改成侧栏在左、写作在右</td></tr><tr><td>11-03</td><td><code>f305521</code></td><td>12,976</td><td>+3,165</td><td>首屏服务端渲染 + 三层缓存 + SEO</td></tr><tr><td>11-08</td><td><code>6fd1cd5</code></td><td>14,007</td><td>+1,031</td><td>系列连载机制</td></tr><tr><td>11-12</td><td><code>2fe3d26</code></td><td>17,533</td><td>+3,524</td><td>侧边目录 + 锚点 + 行号 + 打印样式 + 标题卡</td></tr><tr><td>11-14</td><td><code>5ad3e96</code></td><td>23,413</td><td>+1,737</td><td>搜索高亮、评论折叠骨架、阅读进度</td></tr><tr><td>11-17</td><td><code>125feb8</code></td><td>20,243</td><td><strong>−3,170</strong></td><td>按路由拆 CSS（第一次拆分尝试）</td></tr><tr><td>11-18</td><td><code>55c3f59</code></td><td>23,781</td><td>+3,538</td><td><strong>回滚</strong>上面那次拆分</td></tr><tr><td>11-20</td><td><code>710b7cf</code></td><td>28,448</td><td>+1,782</td><td>复制链接 / 灯箱 / 搜索快捷键 / 主题过渡</td></tr><tr><td>11-22</td><td><code>82e4b84</code></td><td>33,025</td><td>+2,233</td><td>静态资源 SRI + 内容哈希 + Monaco 编辑器</td></tr><tr><td>11-22</td><td><code>a88e152</code></td><td>37,445</td><td>+1,313</td><td>后台六页（版本历史 / 审计 / 评论审核 …）</td></tr><tr><td>11-27</td><td><code>2355f5e</code></td><td>35,380</td><td><strong>−3,593</strong></td><td>下架「安知鱼」主题，装饰收干净</td></tr><tr><td>11-28</td><td><code>87f5573</code></td><td>42,394</td><td><strong>+4,493</strong></td><td>整站换卡片风：渐变横幅 + 双列大封面卡 + 300px 侧栏</td></tr><tr><td>11-28</td><td><code>03a9288</code></td><td>47,238</td><td>+2,330</td><td>手机换成一套独立排法</td></tr><tr><td>11-28</td><td><code>c9adcc4</code></td><td>49,970</td><td>+1,289</td><td>审计 P2 五条（表头折行 / 404 居中 / 系列页留白）</td></tr><tr><td>11-29</td><td><code>58b7098</code></td><td><strong>50,466</strong></td><td>+136</td><td>卡片补摘要（峰值）</td></tr><tr><td>11-29</td><td><code>3d27321</code></td><td><strong>22,593</strong></td><td><strong>−27,873</strong></td><td>源与产物分离：产物只留剥注释的 CSS</td></tr><tr><td>11-29</td><td><code>c3038d1</code></td><td>22,646</td><td>+53</td><td>正文色同温、封面分五束色相</td></tr><tr><td>11-29</td><td><code>6ece14c</code></td><td>22,665</td><td>+19</td><td>体检五处（当前）</td></tr></tbody></table></div>
<p>三次下跌，三种原因：一次是删功能（下架主题），一次是把字节挪出下载路径（源/产物分离），一次是回滚（拆路由）。</p>
<h2 id="二-涨得最猛的四次-都不是-样式写多了"><a class="h-anchor" href="#二-涨得最猛的四次-都不是-样式写多了">#</a>二、涨得最猛的四次，都不是「样式写多了」</h2>
<p>看增量最大的四笔：</p>
<div class="table-wrap"><table><thead><tr><th>提交</th><th>增量</th><th>表面原因</th><th>真实原因</th></tr></thead><tbody><tr><td><code>87f5573</code></td><td>+4,493</td><td>整站换卡片风</td><td>新增 12 个卡组件 × 三态（默认/hover/深色）</td></tr><tr><td><code>2fe3d26</code></td><td>+3,524</td><td>阅读体验</td><td>目录 + 锚点 + 行号 + 打印样式 + 标题卡，五件事一次做完</td></tr><tr><td><code>f305521</code></td><td>+3,165</td><td>SSR + 缓存</td><td>骨架屏三态 + JSON-LD 配套样式</td></tr><tr><td><code>03a9288</code></td><td>+2,330</td><td>手机独立排法</td><td>三个断点 × 每个断点的容器都有独立覆盖</td></tr></tbody></table></div>
<p>四次里有三次是「一次提交做了五件事」。这是单人项目的常态：你在同一个晚上把相关的改动一起做完、一起提交。代价是体积一次性跳一个台阶，而台阶落下来之后再想拆就难了。</p>
<p>真正和「样式」有关的只有第一次（卡组件三态）。其余三次是<strong>结构变化带来的覆盖规则</strong>——每加一个断点，原有的规则就要在新断点里被覆盖一遍。</p>
<p>这也是为什么最后那条曲线能掉 55%：<strong>注释和分组占了下载量的一半</strong>。这个站只有一个人维护，注释写得比代码长，每条坑都有一行说明（<code>/* 704 是正文宽不是页面宽 */</code>、<code>/* ::after 里的字符不进无障碍树 */</code>）。注释对 gzip 的压缩率很不友好——中文注释的熵高，压缩不动。</p>
<h2 id="三-第一次拆分-按路由拆-砍-24-看不出效果"><a class="h-anchor" href="#三-第一次拆分-按路由拆-砍-24-看不出效果">#</a>三、第一次拆分：按路由拆，砍 24%，看不出效果</h2>
<p>11-17 那次的思路是「首页不需要文章页的样式，文章页不需要后台的样式」。结果：23,413 → 20,243，砍掉 3,170 字节（13.5%）。当时记的是 24%~26% 的字节减少（原始体积口径更大）。</p>
<p>上线后测 FCP：</p>
<div class="table-wrap"><table><thead><tr><th>缓存状态</th><th>拆分前</th><th>拆分后</th></tr></thead><tbody><tr><td>冷缓存</td><td>基线</td><td>互有胜负（差值在噪声内）</td></tr><tr><td>热缓存</td><td>基线</td><td>无差别</td></tr></tbody></table></div>
<p>两点观察让这条路走不通：</p>
<p><strong>一是请求数变多。</strong> 一个文件变成三个，浏览器要发三次请求。本地测的一直是「首屏可用时间」，而首屏还要等第二个文件到了才不闪——拆出来的文件互相依赖，反而多了一次往返。</p>
<p><strong>二是缓存失效变碎。</strong> 改一个首页规则，三个文件的哈希都可能变（共享的 token 在基础文件里，改一次全部重算）。一年强缓存在这里变成了一年强失效。</p>
<p>两天后回滚。这条记在 PITFALLS 里，明确写着「不再做」。</p>
<h2 id="四-第二次拆分-源与产物-砍-55-一行样式没动"><a class="h-anchor" href="#四-第二次拆分-源与产物-砍-55-一行样式没动">#</a>四、第二次拆分：源与产物，砍 55%，一行样式没动</h2>
<p>11-29 那次的思路完全不同：不拆文件，拆「给人看的」和「给浏览器看的」。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">src/style.css    172,112 B   带注释、带分组、带坑说明
public/style.css 124,903 B   剥掉注释的产物</code></pre></div>
<p>同一次提交的 gzip：50,466 → 22,593。<strong>用户下载的字节少了 55%，一行样式没变。</strong></p>
<p>关键差别：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>按路由拆</th><th>源/产物拆</th></tr></thead><tbody><tr><td>请求数</td><td>1 → 3</td><td>不变</td></tr><tr><td>缓存粒度</td><td>变碎</td><td>不变</td></tr><tr><td>字节减少</td><td>13.5%</td><td>55%</td></tr><tr><td>样式行为</td><td>完全不变</td><td>完全不变</td></tr><tr><td>维护成本</td><td>要知道哪条规则属于哪个路由</td><td>无（构建时剥注释）</td></tr></tbody></table></div>
<p>评论占一半以上的这件事，只有量了才知道。之前所有人（包括我）对「CSS 有 50 KB」的直觉都是「样式太多了」，实际是「注释太多了」。</p>
<p>代价是新增一个构建步骤：改 <code>src/style.css</code> 之后必须跑 <code>build:css</code>，否则产物还是旧的，浏览器里看不到任何变化。这个坑很钝——你改了源、刷新页面、没反应，第一个怀疑的是缓存，第二个怀疑的是选择器优先级，最后才想到产物没重建。</p>
<p>防法是把它塞进 <code>deploy</code> 的第一步（<code>build:sri</code> 会先跑 <code>build-css</code>），再加一条断言：产物必须与「源剥注释后」的结果一致。这条断言的实际作用是「防止有人直接改产物」——改产物很爽，但下一次构建就没了。</p>
<h2 id="五-预算不是-现在够小-是-不许变大"><a class="h-anchor" href="#五-预算不是-现在够小-是-不许变大">#</a>五、预算不是「现在够小」，是「不许变大」</h2>
<p>现在的预算是 <code>mainGzip: 26000</code>，实测 22,665，余量 3,335。</p>
<p>这条数字的意义和之前不同。旧口径是 48,000，而 47696 时余量只有 304 字节——那时候加一条规则要先删一条。新口径下有了 3,335 的余量，看起来宽松，但<strong>它是按「剥注释后的产物」定的</strong>，不是按「源文件」定的。所以：</p>
<ul><li>加样式：按产物算，3,335 够写 20~30 条规则</li><li>加注释：不进产物，随便写</li><li>加主题：每个皮肤文件单独算，单文件 ≤ 2,000 B</li></ul>
<p>第三条是另一种预算，比总预算更硬。八套主题里每一套都在 2,000 字节以内，理由不是「文件小好看」，而是：</p>
<p><strong>一旦允许皮肤无限长，遇到读不清的地方就会加一层 <code>text-shadow</code> 或 <code>filter</code> 去糊，而不是把颜色算对。</strong></p>
<p>2000 字节逼着每次改主题都先想「是不是该改 token」。八套主题加起来约 9 KB，占总量 40%——但它们换来的是「换主题不改一处正文样式」，这笔账划得来。</p>
<h3 id="预算的三个层级"><a class="h-anchor" href="#预算的三个层级">#</a>预算的三个层级</h3>
<div class="table-wrap"><table><thead><tr><th>层级</th><th>上限</th><th>守什么</th></tr></thead><tbody><tr><td>总体（产物 gzip）</td><td>26,000</td><td>单次首屏的传输量</td></tr><tr><td>单文件增长</td><td>基线 +10%</td><td>一次提交不许把某个文件撑大 10% 以上</td></tr><tr><td>单个皮肤文件</td><td>2,000 B</td><td>皮肤不许堆装饰</td></tr></tbody></table></div>
<p>第二层最容易被忽略：它不设绝对值，设的是<strong>相对基线的增长</strong>。绝对值那条（26,000）只在总量上把关，一个 900 字节的文件涨到 1,800 也不会触发它。加一个文件到基线表时如果忘了登记，就只有绝对值闸、没有增长闸——这条是我在加第八套主题时漏掉的，后来补进了检查脚本。</p>
<h2 id="六-这条曲线能预测什么"><a class="h-anchor" href="#六-这条曲线能预测什么">#</a>六、这条曲线能预测什么</h2>
<p>把 119 次提交的增量和功能规模对照，有两个规律：</p>
<p><strong>功能级改动必然 +1.5~4.5 KB。</strong> 十一次「一次做五件事」的提交，增量落在 1,313~4,493，中位数约 2,300。这个数字可以用来做估算：下个季度计划加五个功能块，CSS 会涨 10 KB 左右。</p>
<p><strong>删除省不下多少。</strong> 下架一整套主题（45 条规则、约 400 行）只省了 3,593 字节——因为那套主题的规则大多和被复用的 base 重合，删掉的是它独占的那部分。想靠「清理死代码」让 CSS 变小，收益远低于期望值；本站扫过两遍零引用类名，结果是 0 个真死（<code>ava-t*</code> 那组是运行时拼的，静态扫不到）。</p>
<p>真正的减重只有一条路：<strong>让下载路径里不含人不看的东西。</strong> 这条比任何重构都有效，而且零风险——因为它不改变任何一个字节的样式行为。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令</th><th>期望</th></tr></thead><tbody><tr><td>当前产物体积</td><td><code>node scripts/check-size.mjs</code></td><td>gzip ≈ 22,665，≤ 26,000</td></tr><tr><td>历史曲线</td><td>上面那段 <code>git log</code> 循环</td><td>119 行，首行 4,414，峰值 50,466</td></tr><tr><td>源与产物是否一致</td><td><code>node scripts/build-css.mjs --check</code></td><td>无输出；直接改产物会红</td></tr><tr><td>改了源有没有生效</td><td>改 <code>src/style.css</code> 一处颜色 → <code>npm run build:css</code> → 刷新</td><td>不跑构建则页面不变</td></tr><tr><td>皮肤体积</td><td><code>ls -l public/theme/*.css</code></td><td>每个 ≤ 2,000 B</td></tr><tr><td>基线是否登记</td><td>看 <code>scripts/.size-baseline.json</code></td><td>每个 CSS 文件一条；漏一条只剩绝对闸</td></tr></tbody></table></div>', '', 'site', '把 119 次提交的产物逐版取出来算 gzip -9：起点 4414 B，峰值 50466 B，当前 22665 B。涨得最猛的四次里有三次是「一次提交做五件事」；跌得最狠的一次不是拆文件，是把注释和分组剥到 `src/` —— 用户下载的字节少 55%，样式一行没变。对照 11-17 那次的「按路由拆」：砍 13.5%、请求数变多、缓存变碎，两天后回滚。',
        '', 0, 0, 0, 1, '2027-03-17 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '119 次提交的 CSS：gzip 从 4.4 KB 长到 50 KB，再用一次提交砍回 22.6 KB', content = '## 结论

本站的 `public/style.css` 到今天为止被改过 119 次。把每一次的产物拉出来算 gzip，得到的曲线是：

- 起点 **4,414 字节**（2026-10-31，第一版）
- 峰值 **50,466 字节**（2026-11-29 11:46）
- 当前 **22,665 字节**（2026-11-29 19:29，源/产物分离之后）

29 天涨了 11.4 倍，然后在一次提交里掉回一半以下。中间有一次「按路由拆 CSS」的尝试，把字节砍掉 24% 却在 FCP 上看不出差别，两天后回滚；真正解决问题的是另一次拆分——不是拆文件，是拆「注释」和「代码」。

这条曲线是我今天用 `git log` 回放算出来的，不是凭印象画的：

```bash
# 每一次提交的产物都取出来量 gzip -9
git log --format=%H -- public/style.css | while read h; do
  printf "%s %s\n" "$(git show $h:public/style.css | gzip -9 | wc -c)" "$h"
done
```

这件事值得写成文章，因为「CSS 会不会越写越大」这个问题，答案取决于你怎么量。用文件大小量，你只会得出「代码多了」；用 gzip 量，你会看到**一半以上的体积和样式无关**。

## 一、曲线：十九个节点

全量 119 行放在附录太长，挑出形状变化明显的十九个：

| 日期 | 提交 | gzip(B) | 增量 | 做了什么 |
|---|---|---|---|---|
| 10-31 | `11fdf36` | 4,414 | — | 第一版：首页 + 文章页 + 一个后台 |
| 10-31 | `9d38fd7` | 8,110 | +2,354 | 六套风格主题，读者可自选 |
| 11-02 | `9a5921c` | 9,811 | +1,701 | 后台改成侧栏在左、写作在右 |
| 11-03 | `f305521` | 12,976 | +3,165 | 首屏服务端渲染 + 三层缓存 + SEO |
| 11-08 | `6fd1cd5` | 14,007 | +1,031 | 系列连载机制 |
| 11-12 | `2fe3d26` | 17,533 | +3,524 | 侧边目录 + 锚点 + 行号 + 打印样式 + 标题卡 |
| 11-14 | `5ad3e96` | 23,413 | +1,737 | 搜索高亮、评论折叠骨架、阅读进度 |
| 11-17 | `125feb8` | 20,243 | **−3,170** | 按路由拆 CSS（第一次拆分尝试） |
| 11-18 | `55c3f59` | 23,781 | +3,538 | **回滚**上面那次拆分 |
| 11-20 | `710b7cf` | 28,448 | +1,782 | 复制链接 / 灯箱 / 搜索快捷键 / 主题过渡 |
| 11-22 | `82e4b84` | 33,025 | +2,233 | 静态资源 SRI + 内容哈希 + Monaco 编辑器 |
| 11-22 | `a88e152` | 37,445 | +1,313 | 后台六页（版本历史 / 审计 / 评论审核 …） |
| 11-27 | `2355f5e` | 35,380 | **−3,593** | 下架「安知鱼」主题，装饰收干净 |
| 11-28 | `87f5573` | 42,394 | **+4,493** | 整站换卡片风：渐变横幅 + 双列大封面卡 + 300px 侧栏 |
| 11-28 | `03a9288` | 47,238 | +2,330 | 手机换成一套独立排法 |
| 11-28 | `c9adcc4` | 49,970 | +1,289 | 审计 P2 五条（表头折行 / 404 居中 / 系列页留白） |
| 11-29 | `58b7098` | **50,466** | +136 | 卡片补摘要（峰值） |
| 11-29 | `3d27321` | **22,593** | **−27,873** | 源与产物分离：产物只留剥注释的 CSS |
| 11-29 | `c3038d1` | 22,646 | +53 | 正文色同温、封面分五束色相 |
| 11-29 | `6ece14c` | 22,665 | +19 | 体检五处（当前） |

三次下跌，三种原因：一次是删功能（下架主题），一次是把字节挪出下载路径（源/产物分离），一次是回滚（拆路由）。

## 二、涨得最猛的四次，都不是「样式写多了」

看增量最大的四笔：

| 提交 | 增量 | 表面原因 | 真实原因 |
|---|---|---|---|
| `87f5573` | +4,493 | 整站换卡片风 | 新增 12 个卡组件 × 三态（默认/hover/深色） |
| `2fe3d26` | +3,524 | 阅读体验 | 目录 + 锚点 + 行号 + 打印样式 + 标题卡，五件事一次做完 |
| `f305521` | +3,165 | SSR + 缓存 | 骨架屏三态 + JSON-LD 配套样式 |
| `03a9288` | +2,330 | 手机独立排法 | 三个断点 × 每个断点的容器都有独立覆盖 |

四次里有三次是「一次提交做了五件事」。这是单人项目的常态：你在同一个晚上把相关的改动一起做完、一起提交。代价是体积一次性跳一个台阶，而台阶落下来之后再想拆就难了。

真正和「样式」有关的只有第一次（卡组件三态）。其余三次是**结构变化带来的覆盖规则**——每加一个断点，原有的规则就要在新断点里被覆盖一遍。

这也是为什么最后那条曲线能掉 55%：**注释和分组占了下载量的一半**。这个站只有一个人维护，注释写得比代码长，每条坑都有一行说明（`/* 704 是正文宽不是页面宽 */`、`/* ::after 里的字符不进无障碍树 */`）。注释对 gzip 的压缩率很不友好——中文注释的熵高，压缩不动。

## 三、第一次拆分：按路由拆，砍 24%，看不出效果

11-17 那次的思路是「首页不需要文章页的样式，文章页不需要后台的样式」。结果：23,413 → 20,243，砍掉 3,170 字节（13.5%）。当时记的是 24%~26% 的字节减少（原始体积口径更大）。

上线后测 FCP：

| 缓存状态 | 拆分前 | 拆分后 |
|---|---|---|
| 冷缓存 | 基线 | 互有胜负（差值在噪声内） |
| 热缓存 | 基线 | 无差别 |

两点观察让这条路走不通：

**一是请求数变多。** 一个文件变成三个，浏览器要发三次请求。本地测的一直是「首屏可用时间」，而首屏还要等第二个文件到了才不闪——拆出来的文件互相依赖，反而多了一次往返。

**二是缓存失效变碎。** 改一个首页规则，三个文件的哈希都可能变（共享的 token 在基础文件里，改一次全部重算）。一年强缓存在这里变成了一年强失效。

两天后回滚。这条记在 PITFALLS 里，明确写着「不再做」。

## 四、第二次拆分：源与产物，砍 55%，一行样式没动

11-29 那次的思路完全不同：不拆文件，拆「给人看的」和「给浏览器看的」。

```
src/style.css    172,112 B   带注释、带分组、带坑说明
public/style.css 124,903 B   剥掉注释的产物
```

同一次提交的 gzip：50,466 → 22,593。**用户下载的字节少了 55%，一行样式没变。**

关键差别：

| | 按路由拆 | 源/产物拆 |
|---|---|---|
| 请求数 | 1 → 3 | 不变 |
| 缓存粒度 | 变碎 | 不变 |
| 字节减少 | 13.5% | 55% |
| 样式行为 | 完全不变 | 完全不变 |
| 维护成本 | 要知道哪条规则属于哪个路由 | 无（构建时剥注释） |

评论占一半以上的这件事，只有量了才知道。之前所有人（包括我）对「CSS 有 50 KB」的直觉都是「样式太多了」，实际是「注释太多了」。

代价是新增一个构建步骤：改 `src/style.css` 之后必须跑 `build:css`，否则产物还是旧的，浏览器里看不到任何变化。这个坑很钝——你改了源、刷新页面、没反应，第一个怀疑的是缓存，第二个怀疑的是选择器优先级，最后才想到产物没重建。

防法是把它塞进 `deploy` 的第一步（`build:sri` 会先跑 `build-css`），再加一条断言：产物必须与「源剥注释后」的结果一致。这条断言的实际作用是「防止有人直接改产物」——改产物很爽，但下一次构建就没了。

## 五、预算不是「现在够小」，是「不许变大」

现在的预算是 `mainGzip: 26000`，实测 22,665，余量 3,335。

这条数字的意义和之前不同。旧口径是 48,000，而 47696 时余量只有 304 字节——那时候加一条规则要先删一条。新口径下有了 3,335 的余量，看起来宽松，但**它是按「剥注释后的产物」定的**，不是按「源文件」定的。所以：

- 加样式：按产物算，3,335 够写 20~30 条规则
- 加注释：不进产物，随便写
- 加主题：每个皮肤文件单独算，单文件 ≤ 2,000 B

第三条是另一种预算，比总预算更硬。八套主题里每一套都在 2,000 字节以内，理由不是「文件小好看」，而是：

**一旦允许皮肤无限长，遇到读不清的地方就会加一层 `text-shadow` 或 `filter` 去糊，而不是把颜色算对。**

2000 字节逼着每次改主题都先想「是不是该改 token」。八套主题加起来约 9 KB，占总量 40%——但它们换来的是「换主题不改一处正文样式」，这笔账划得来。

### 预算的三个层级

| 层级 | 上限 | 守什么 |
|---|---|---|
| 总体（产物 gzip） | 26,000 | 单次首屏的传输量 |
| 单文件增长 | 基线 +10% | 一次提交不许把某个文件撑大 10% 以上 |
| 单个皮肤文件 | 2,000 B | 皮肤不许堆装饰 |

第二层最容易被忽略：它不设绝对值，设的是**相对基线的增长**。绝对值那条（26,000）只在总量上把关，一个 900 字节的文件涨到 1,800 也不会触发它。加一个文件到基线表时如果忘了登记，就只有绝对值闸、没有增长闸——这条是我在加第八套主题时漏掉的，后来补进了检查脚本。

## 六、这条曲线能预测什么

把 119 次提交的增量和功能规模对照，有两个规律：

**功能级改动必然 +1.5~4.5 KB。** 十一次「一次做五件事」的提交，增量落在 1,313~4,493，中位数约 2,300。这个数字可以用来做估算：下个季度计划加五个功能块，CSS 会涨 10 KB 左右。

**删除省不下多少。** 下架一整套主题（45 条规则、约 400 行）只省了 3,593 字节——因为那套主题的规则大多和被复用的 base 重合，删掉的是它独占的那部分。想靠「清理死代码」让 CSS 变小，收益远低于期望值；本站扫过两遍零引用类名，结果是 0 个真死（`ava-t*` 那组是运行时拼的，静态扫不到）。

真正的减重只有一条路：**让下载路径里不含人不看的东西。** 这条比任何重构都有效，而且零风险——因为它不改变任何一个字节的样式行为。

## 怎么自己验一遍

| 要验的事 | 命令 | 期望 |
|---|---|---|
| 当前产物体积 | `node scripts/check-size.mjs` | gzip ≈ 22,665，≤ 26,000 |
| 历史曲线 | 上面那段 `git log` 循环 | 119 行，首行 4,414，峰值 50,466 |
| 源与产物是否一致 | `node scripts/build-css.mjs --check` | 无输出；直接改产物会红 |
| 改了源有没有生效 | 改 `src/style.css` 一处颜色 → `npm run build:css` → 刷新 | 不跑构建则页面不变 |
| 皮肤体积 | `ls -l public/theme/*.css` | 每个 ≤ 2,000 B |
| 基线是否登记 | 看 `scripts/.size-baseline.json` | 每个 CSS 文件一条；漏一条只剩绝对闸 |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>本站的 <code>public/style.css</code> 到今天为止被改过 119 次。把每一次的产物拉出来算 gzip，得到的曲线是：</p>
<ul><li>起点 <strong>4,414 字节</strong>（2026-10-31，第一版）</li><li>峰值 <strong>50,466 字节</strong>（2026-11-29 11:46）</li><li>当前 <strong>22,665 字节</strong>（2026-11-29 19:29，源/产物分离之后）</li></ul>
<p>29 天涨了 11.4 倍，然后在一次提交里掉回一半以下。中间有一次「按路由拆 CSS」的尝试，把字节砍掉 24% 却在 FCP 上看不出差别，两天后回滚；真正解决问题的是另一次拆分——不是拆文件，是拆「注释」和「代码」。</p>
<p>这条曲线是我今天用 <code>git log</code> 回放算出来的，不是凭印象画的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 每一次提交的产物都取出来量 gzip -9</span>
<span class="tok-k">git</span> log --format=%H -- public/style.css | <span class="tok-k">while</span> read h; <span class="tok-k">do</span>
  printf <span class="tok-s">&quot;%s %s\n&quot;</span> <span class="tok-s">&quot;$(git show $h:public/style.css | gzip -9 | wc -c)&quot;</span> <span class="tok-s">&quot;$h&quot;</span>
<span class="tok-k">done</span></code></pre></div>
<p>这件事值得写成文章，因为「CSS 会不会越写越大」这个问题，答案取决于你怎么量。用文件大小量，你只会得出「代码多了」；用 gzip 量，你会看到<strong>一半以上的体积和样式无关</strong>。</p>
<h2 id="一-曲线-十九个节点"><a class="h-anchor" href="#一-曲线-十九个节点">#</a>一、曲线：十九个节点</h2>
<p>全量 119 行放在附录太长，挑出形状变化明显的十九个：</p>
<div class="table-wrap"><table><thead><tr><th>日期</th><th>提交</th><th>gzip(B)</th><th>增量</th><th>做了什么</th></tr></thead><tbody><tr><td>10-31</td><td><code>11fdf36</code></td><td>4,414</td><td>—</td><td>第一版：首页 + 文章页 + 一个后台</td></tr><tr><td>10-31</td><td><code>9d38fd7</code></td><td>8,110</td><td>+2,354</td><td>六套风格主题，读者可自选</td></tr><tr><td>11-02</td><td><code>9a5921c</code></td><td>9,811</td><td>+1,701</td><td>后台改成侧栏在左、写作在右</td></tr><tr><td>11-03</td><td><code>f305521</code></td><td>12,976</td><td>+3,165</td><td>首屏服务端渲染 + 三层缓存 + SEO</td></tr><tr><td>11-08</td><td><code>6fd1cd5</code></td><td>14,007</td><td>+1,031</td><td>系列连载机制</td></tr><tr><td>11-12</td><td><code>2fe3d26</code></td><td>17,533</td><td>+3,524</td><td>侧边目录 + 锚点 + 行号 + 打印样式 + 标题卡</td></tr><tr><td>11-14</td><td><code>5ad3e96</code></td><td>23,413</td><td>+1,737</td><td>搜索高亮、评论折叠骨架、阅读进度</td></tr><tr><td>11-17</td><td><code>125feb8</code></td><td>20,243</td><td><strong>−3,170</strong></td><td>按路由拆 CSS（第一次拆分尝试）</td></tr><tr><td>11-18</td><td><code>55c3f59</code></td><td>23,781</td><td>+3,538</td><td><strong>回滚</strong>上面那次拆分</td></tr><tr><td>11-20</td><td><code>710b7cf</code></td><td>28,448</td><td>+1,782</td><td>复制链接 / 灯箱 / 搜索快捷键 / 主题过渡</td></tr><tr><td>11-22</td><td><code>82e4b84</code></td><td>33,025</td><td>+2,233</td><td>静态资源 SRI + 内容哈希 + Monaco 编辑器</td></tr><tr><td>11-22</td><td><code>a88e152</code></td><td>37,445</td><td>+1,313</td><td>后台六页（版本历史 / 审计 / 评论审核 …）</td></tr><tr><td>11-27</td><td><code>2355f5e</code></td><td>35,380</td><td><strong>−3,593</strong></td><td>下架「安知鱼」主题，装饰收干净</td></tr><tr><td>11-28</td><td><code>87f5573</code></td><td>42,394</td><td><strong>+4,493</strong></td><td>整站换卡片风：渐变横幅 + 双列大封面卡 + 300px 侧栏</td></tr><tr><td>11-28</td><td><code>03a9288</code></td><td>47,238</td><td>+2,330</td><td>手机换成一套独立排法</td></tr><tr><td>11-28</td><td><code>c9adcc4</code></td><td>49,970</td><td>+1,289</td><td>审计 P2 五条（表头折行 / 404 居中 / 系列页留白）</td></tr><tr><td>11-29</td><td><code>58b7098</code></td><td><strong>50,466</strong></td><td>+136</td><td>卡片补摘要（峰值）</td></tr><tr><td>11-29</td><td><code>3d27321</code></td><td><strong>22,593</strong></td><td><strong>−27,873</strong></td><td>源与产物分离：产物只留剥注释的 CSS</td></tr><tr><td>11-29</td><td><code>c3038d1</code></td><td>22,646</td><td>+53</td><td>正文色同温、封面分五束色相</td></tr><tr><td>11-29</td><td><code>6ece14c</code></td><td>22,665</td><td>+19</td><td>体检五处（当前）</td></tr></tbody></table></div>
<p>三次下跌，三种原因：一次是删功能（下架主题），一次是把字节挪出下载路径（源/产物分离），一次是回滚（拆路由）。</p>
<h2 id="二-涨得最猛的四次-都不是-样式写多了"><a class="h-anchor" href="#二-涨得最猛的四次-都不是-样式写多了">#</a>二、涨得最猛的四次，都不是「样式写多了」</h2>
<p>看增量最大的四笔：</p>
<div class="table-wrap"><table><thead><tr><th>提交</th><th>增量</th><th>表面原因</th><th>真实原因</th></tr></thead><tbody><tr><td><code>87f5573</code></td><td>+4,493</td><td>整站换卡片风</td><td>新增 12 个卡组件 × 三态（默认/hover/深色）</td></tr><tr><td><code>2fe3d26</code></td><td>+3,524</td><td>阅读体验</td><td>目录 + 锚点 + 行号 + 打印样式 + 标题卡，五件事一次做完</td></tr><tr><td><code>f305521</code></td><td>+3,165</td><td>SSR + 缓存</td><td>骨架屏三态 + JSON-LD 配套样式</td></tr><tr><td><code>03a9288</code></td><td>+2,330</td><td>手机独立排法</td><td>三个断点 × 每个断点的容器都有独立覆盖</td></tr></tbody></table></div>
<p>四次里有三次是「一次提交做了五件事」。这是单人项目的常态：你在同一个晚上把相关的改动一起做完、一起提交。代价是体积一次性跳一个台阶，而台阶落下来之后再想拆就难了。</p>
<p>真正和「样式」有关的只有第一次（卡组件三态）。其余三次是<strong>结构变化带来的覆盖规则</strong>——每加一个断点，原有的规则就要在新断点里被覆盖一遍。</p>
<p>这也是为什么最后那条曲线能掉 55%：<strong>注释和分组占了下载量的一半</strong>。这个站只有一个人维护，注释写得比代码长，每条坑都有一行说明（<code>/* 704 是正文宽不是页面宽 */</code>、<code>/* ::after 里的字符不进无障碍树 */</code>）。注释对 gzip 的压缩率很不友好——中文注释的熵高，压缩不动。</p>
<h2 id="三-第一次拆分-按路由拆-砍-24-看不出效果"><a class="h-anchor" href="#三-第一次拆分-按路由拆-砍-24-看不出效果">#</a>三、第一次拆分：按路由拆，砍 24%，看不出效果</h2>
<p>11-17 那次的思路是「首页不需要文章页的样式，文章页不需要后台的样式」。结果：23,413 → 20,243，砍掉 3,170 字节（13.5%）。当时记的是 24%~26% 的字节减少（原始体积口径更大）。</p>
<p>上线后测 FCP：</p>
<div class="table-wrap"><table><thead><tr><th>缓存状态</th><th>拆分前</th><th>拆分后</th></tr></thead><tbody><tr><td>冷缓存</td><td>基线</td><td>互有胜负（差值在噪声内）</td></tr><tr><td>热缓存</td><td>基线</td><td>无差别</td></tr></tbody></table></div>
<p>两点观察让这条路走不通：</p>
<p><strong>一是请求数变多。</strong> 一个文件变成三个，浏览器要发三次请求。本地测的一直是「首屏可用时间」，而首屏还要等第二个文件到了才不闪——拆出来的文件互相依赖，反而多了一次往返。</p>
<p><strong>二是缓存失效变碎。</strong> 改一个首页规则，三个文件的哈希都可能变（共享的 token 在基础文件里，改一次全部重算）。一年强缓存在这里变成了一年强失效。</p>
<p>两天后回滚。这条记在 PITFALLS 里，明确写着「不再做」。</p>
<h2 id="四-第二次拆分-源与产物-砍-55-一行样式没动"><a class="h-anchor" href="#四-第二次拆分-源与产物-砍-55-一行样式没动">#</a>四、第二次拆分：源与产物，砍 55%，一行样式没动</h2>
<p>11-29 那次的思路完全不同：不拆文件，拆「给人看的」和「给浏览器看的」。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">src/style.css    172,112 B   带注释、带分组、带坑说明
public/style.css 124,903 B   剥掉注释的产物</code></pre></div>
<p>同一次提交的 gzip：50,466 → 22,593。<strong>用户下载的字节少了 55%，一行样式没变。</strong></p>
<p>关键差别：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>按路由拆</th><th>源/产物拆</th></tr></thead><tbody><tr><td>请求数</td><td>1 → 3</td><td>不变</td></tr><tr><td>缓存粒度</td><td>变碎</td><td>不变</td></tr><tr><td>字节减少</td><td>13.5%</td><td>55%</td></tr><tr><td>样式行为</td><td>完全不变</td><td>完全不变</td></tr><tr><td>维护成本</td><td>要知道哪条规则属于哪个路由</td><td>无（构建时剥注释）</td></tr></tbody></table></div>
<p>评论占一半以上的这件事，只有量了才知道。之前所有人（包括我）对「CSS 有 50 KB」的直觉都是「样式太多了」，实际是「注释太多了」。</p>
<p>代价是新增一个构建步骤：改 <code>src/style.css</code> 之后必须跑 <code>build:css</code>，否则产物还是旧的，浏览器里看不到任何变化。这个坑很钝——你改了源、刷新页面、没反应，第一个怀疑的是缓存，第二个怀疑的是选择器优先级，最后才想到产物没重建。</p>
<p>防法是把它塞进 <code>deploy</code> 的第一步（<code>build:sri</code> 会先跑 <code>build-css</code>），再加一条断言：产物必须与「源剥注释后」的结果一致。这条断言的实际作用是「防止有人直接改产物」——改产物很爽，但下一次构建就没了。</p>
<h2 id="五-预算不是-现在够小-是-不许变大"><a class="h-anchor" href="#五-预算不是-现在够小-是-不许变大">#</a>五、预算不是「现在够小」，是「不许变大」</h2>
<p>现在的预算是 <code>mainGzip: 26000</code>，实测 22,665，余量 3,335。</p>
<p>这条数字的意义和之前不同。旧口径是 48,000，而 47696 时余量只有 304 字节——那时候加一条规则要先删一条。新口径下有了 3,335 的余量，看起来宽松，但<strong>它是按「剥注释后的产物」定的</strong>，不是按「源文件」定的。所以：</p>
<ul><li>加样式：按产物算，3,335 够写 20~30 条规则</li><li>加注释：不进产物，随便写</li><li>加主题：每个皮肤文件单独算，单文件 ≤ 2,000 B</li></ul>
<p>第三条是另一种预算，比总预算更硬。八套主题里每一套都在 2,000 字节以内，理由不是「文件小好看」，而是：</p>
<p><strong>一旦允许皮肤无限长，遇到读不清的地方就会加一层 <code>text-shadow</code> 或 <code>filter</code> 去糊，而不是把颜色算对。</strong></p>
<p>2000 字节逼着每次改主题都先想「是不是该改 token」。八套主题加起来约 9 KB，占总量 40%——但它们换来的是「换主题不改一处正文样式」，这笔账划得来。</p>
<h3 id="预算的三个层级"><a class="h-anchor" href="#预算的三个层级">#</a>预算的三个层级</h3>
<div class="table-wrap"><table><thead><tr><th>层级</th><th>上限</th><th>守什么</th></tr></thead><tbody><tr><td>总体（产物 gzip）</td><td>26,000</td><td>单次首屏的传输量</td></tr><tr><td>单文件增长</td><td>基线 +10%</td><td>一次提交不许把某个文件撑大 10% 以上</td></tr><tr><td>单个皮肤文件</td><td>2,000 B</td><td>皮肤不许堆装饰</td></tr></tbody></table></div>
<p>第二层最容易被忽略：它不设绝对值，设的是<strong>相对基线的增长</strong>。绝对值那条（26,000）只在总量上把关，一个 900 字节的文件涨到 1,800 也不会触发它。加一个文件到基线表时如果忘了登记，就只有绝对值闸、没有增长闸——这条是我在加第八套主题时漏掉的，后来补进了检查脚本。</p>
<h2 id="六-这条曲线能预测什么"><a class="h-anchor" href="#六-这条曲线能预测什么">#</a>六、这条曲线能预测什么</h2>
<p>把 119 次提交的增量和功能规模对照，有两个规律：</p>
<p><strong>功能级改动必然 +1.5~4.5 KB。</strong> 十一次「一次做五件事」的提交，增量落在 1,313~4,493，中位数约 2,300。这个数字可以用来做估算：下个季度计划加五个功能块，CSS 会涨 10 KB 左右。</p>
<p><strong>删除省不下多少。</strong> 下架一整套主题（45 条规则、约 400 行）只省了 3,593 字节——因为那套主题的规则大多和被复用的 base 重合，删掉的是它独占的那部分。想靠「清理死代码」让 CSS 变小，收益远低于期望值；本站扫过两遍零引用类名，结果是 0 个真死（<code>ava-t*</code> 那组是运行时拼的，静态扫不到）。</p>
<p>真正的减重只有一条路：<strong>让下载路径里不含人不看的东西。</strong> 这条比任何重构都有效，而且零风险——因为它不改变任何一个字节的样式行为。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>命令</th><th>期望</th></tr></thead><tbody><tr><td>当前产物体积</td><td><code>node scripts/check-size.mjs</code></td><td>gzip ≈ 22,665，≤ 26,000</td></tr><tr><td>历史曲线</td><td>上面那段 <code>git log</code> 循环</td><td>119 行，首行 4,414，峰值 50,466</td></tr><tr><td>源与产物是否一致</td><td><code>node scripts/build-css.mjs --check</code></td><td>无输出；直接改产物会红</td></tr><tr><td>改了源有没有生效</td><td>改 <code>src/style.css</code> 一处颜色 → <code>npm run build:css</code> → 刷新</td><td>不跑构建则页面不变</td></tr><tr><td>皮肤体积</td><td><code>ls -l public/theme/*.css</code></td><td>每个 ≤ 2,000 B</td></tr><tr><td>基线是否登记</td><td>看 <code>scripts/.size-baseline.json</code></td><td>每个 CSS 文件一条；漏一条只剩绝对闸</td></tr></tbody></table></div>', cover_body = '',
                 summary = '把 119 次提交的产物逐版取出来算 gzip -9：起点 4414 B，峰值 50466 B，当前 22665 B。涨得最猛的四次里有三次是「一次提交做五件事」；跌得最狠的一次不是拆文件，是把注释和分组剥到 `src/` —— 用户下载的字节少 55%，样式一行没变。对照 11-17 那次的「按路由拆」：砍 13.5%、请求数变多、缓存变碎，两天后回滚。', category = 'site',
                 published_at = '2027-03-17 01:00:00', updated_at = datetime('now')
  WHERE slug = 'css-budget-history';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'css-budget-history' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'css-budget-history' AND t.name = 'testing';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('nojs-degradation', '关掉 JS 之后：12 个页面一个字没少，交互退成了链接', '## 结论

我把浏览器 JS 关掉，跑了首页、文章页、归档页三个模板，量了页面高度和关键元素：

| 页面 | JS 关 | JS 开 | 差 |
|---|---|---|---|
| 首页（1440） | 3,550px | 3,550px | **0** |
| 文章页（1440） | 10,689px | 10,774px | +85px（0.8%） |
| 归档页（1440） | 1,527px | 1,527px | **0** |
| 首页（390） | 3,162px | 2,511px | −651px |

前两行几乎没差，第三行差 651px——但那 651px 不是内容丢了，是**侧栏折叠在 JS 关掉时退回了展开态**。内容一个字不少，只是展开着。

也就是说：这个站的正文、导航、目录、右栏、评论区、相关文章、上下篇，全部由服务端直接吐出 HTML。JS 只负责四件交互：折叠开合、图片灯箱、主题切换、即时搜索。其中搜索另有服务端路径（见第七节），评论翻页则从头到尾都是真链接——关掉脚本，这两件照样能用。

这篇文章讲三件事：怎么把「SSR 到什么程度」量出来、为什么那 651px 反而是设计正确的证据、以及哪些交互确实离不开 JS（说清楚，不粉饰）。

## 一、怎么量：开关 JS 各跑一遍

`curl` 只能看到服务端吐的 HTML，看不出「少了 JS 之后布局还成不成立」。要量布局，得让浏览器真的不执行脚本。

```js
const browser = await puppeteer.launch({ executablePath: chromePath, headless: ''new'' });

for (const jsEnabled of [false, true]) {
  const page = await browser.newPage();
  await page.setJavaScriptEnabled(jsEnabled);      // 关键这一行
  await page.setViewport({ width: 1440, height: 900 });
  await page.goto(url, { waitUntil: ''domcontentloaded'' });
  await new Promise((r) => setTimeout(r, jsEnabled ? 1200 : 200));
  const m = await page.evaluate(() => ({
    scroll: document.documentElement.scrollHeight,
    hero: !!document.querySelector(''main.home .hero''),
    cards: document.querySelectorAll(''.post-card'').length,
    side: document.querySelector(''.home-side'')?.getBoundingClientRect().height,
  }));
  console.log(jsEnabled ? ''ON '' : ''OFF'', m);
}
```

两个细节：

**`setJavaScriptEnabled(false)` 要设在 `goto` 之前。** 设在之后只影响后续的执行，不会撤掉已经跑过的脚本——页面里的横幅、卡片早就由 JS 补完了，你测的是「JS 跑完之后又禁掉」。

**等待时间要分档。** JS 开着时等 1.2 秒（让懒加载和布局稳定），关着时等 0.2 秒就够——没有脚本要跑。两边等一样长会让 OFF 那组白等，但更重要的是**别让 ON 那组等太少**：量高度时如果图还没加载，`aspect-ratio` 没撑开，高度是塌的。

## 二、1440 下几乎没有差别，说明什么

| 元素 | JS 关 | JS 开 |
|---|---|---|
| 首页横幅 | 1236×310 | 1236×310 |
| 首页卡片 | 452×450，10 张 | 452×450，10 张 |
| 侧栏 | 300×662 | 300×662 |
| 文章正文卡 | 1316×10410 | 1316×10495 |
| 目录 | 232×9647 | 232×9650 |
| 右栏 | 300×519 | 300×519 |
| 评论区 | 660×637 | 660×719 |

唯一有变化的是评论区（637 → 719）和紧随其后的 `.post-tail`（663 → 745），都是 +82px。

这 82px 是 JS 补的一行东西——评论表单里动态插入的那部分（字数提示 / 验证码容器）。它不影响可读性，只是「多一个提示条」。所以文章页总高差 85px，占比 0.8%。

这张表证明的是：**布局不是靠 JS 撑起来的。** 网格、断点、目录的 sticky、右栏的两格排布、评论区的独立白卡，全部由 CSS 决定，而 CSS 作用在服务端吐出来的那份 DOM 上。

反过来说，如果这张表里目录宽度是 0、或者右栏消失，那就说明这些结构是 JS 生的——那样关掉 JS 时页面会从「有目录的两栏」塌成「一栏纯文本」。这个站没有塌。

## 三、390 那 651px：降级方向选对了的证据

手机视口下差别很大：

| | JS 关 | JS 开 |
|---|---|---|
| `details[open]` | `true` | `false` |
| 侧栏高度 | 710px | 60px |
| 页面总高 | 3,162px | 2,511px |

差 651px。

看到这个数第一反应是「关 JS 之后手机变得很长」。但方向要看清楚：**JS 关掉时是「展开」，JS 开着时是「收起」。**

模板里写的是 `<details open>`，脚本在窄屏把 `open` 摘掉。所以：

- 脚本跑起来 → 手机收起（60px），桌面展开
- 脚本没跑起来 → 退回模板原样（展开），手机和桌面都展开

这两种结果里，第二种是「多滚 651px」，第一种的失效版本会是「内容消失」。选前者。

这条选择的判据不是「哪个更好看」，是「**脚本失效时最坏的结果是哪一个**」。内容不见是内容问题，多滚两屏是可用性问题。

## 四、服务端到底吐了什么

`curl` 一份文章页 HTML（71,829 字节），数关键词出现次数：

| 结构 | 次数 | 说明 |
|---|---|---|
| `toc` | 52 | 目录的容器、每个条目、锚点全在 |
| `post-side` | 1 | 右侧栏容器（系列 / 相关 / 上下篇） |
| `post-tail` | 1 | 评论区所在的独立白卡 |
| `comment` | 20 | 评论列表 + 表单 |
| `readbar` | 3 | 阅读进度条的容器与按钮 |
| `lightbox` | **0** | 灯箱是 JS 建的 |

首页 HTML 里：`hero` 23 处、`card-cover` 11 处、`side-fold` 5 处、`<details>` 2 个。

数「出现次数」这件事本身有陷阱：`toc` 52 次不代表 52 个目录条目，它连类名、`id`、`aria` 引用一起算进去了。所以这张表只能用来判断「在不在」，不能用来判断「有几个」。真要数条目，得用 DOM 查询。

还有一个更隐蔽的：**内联脚本里的模板字符串也会被数进去。** 做完评论分页那天，我 `curl` 线上文章页 `grep ''<nav class="cmt-pager"''`，有结果，于是以为分页控件渲染出来了——实际那篇文章只有 3 条评论，`#cmt-pager` 是空的。命中的是 `<script>` 里 `cmtPagerHtml()` 函数返回的那个模板字符串。同一份 HTML 里，真输出和「将来可能输出的源码」长得一模一样，`grep -c` 分不出来。判据必须限定在容器里（`#cmt-pager` 的内部），或者直接上 DOM。

`comment` 那一行尤其不能当判据：它随评论条数线性变化。评论分页做出来之后，服务端还多吐了 `id="cmt-pager"` 与 `data-per="8"`（每页条数），而 `<nav class="cmt-pager">` 只在超过一页时才出现——所以「有没有分页容器」查得到，「有没有分页控件」得看条数。

`lightbox` 是 0，这点很重要：灯箱的遮罩、按钮、关闭逻辑全部由 JS 生成，服务端一点都不吐。这样做的理由是**不用灯箱的人不该付这份字节**（约 3 KB 的 HTML + 1 KB 的 CSS）。代价是关掉 JS 之后点图片没有任何反应——图片还是那张图，只是不放大。

## 五、JS 到底负责哪几件

| 功能 | 关掉 JS 之后 | 为什么放在客户端 |
|---|---|---|
| 侧栏折叠 | 一直展开 | 需要响应视口变化；CSS 关不掉 `<details>` |
| 图片灯箱 | 点图无反应 | 只有一部分人要；不给所有人付字节 |
| 主题切换 | 停在服务端给的默认主题 | 偏好存在 localStorage；服务端不按 cookie 出页面（会破坏共享缓存） |
| 即时搜索 | 输入时不筛，回车走 `GET /?q=` | 边打边筛必须实时打接口；表单只是兜底路径 |
| 评论翻页 | `?cpage=N` 整页导航 | 首屏之外本来就要多一页数据，链接比脚本便宜 |

共同点：**它们都是「交互」，不是「内容」。** 交互失效时，内容仍然完整——搜索失效你还能翻归档，评论翻页失效你还能看第一页。

反过来说，有一条线必须守住：**任何「内容」都不许只在 JS 里生成。** 首页横幅是这条线上最典型的案例——列表非空时，`index.html` 的 `load()` 不会执行（服务端已经把列表塞进去了），所以横幅必须在服务端注入。这一点踩过：一度以为客户端填充会跑，结果首页横幅在部分入口下是空的。

判断方法很简单：**对每个「看起来像组件」的块，问一句「关掉 JS 它还在不在」。** 不在，就得决定它算内容还是交互。

### 主题为什么不能进 cookie

主题偏好存在 `localStorage`，服务端不读它，页面永远按 `SITE_THEME` 出默认主题，再由一段内联在 `<head>` 里的脚本在 CSS 到手之前改写 `data-theme`。

如果改成「服务端按 cookie 出不同 HTML」，就要加 `Vary: Cookie` 或 `no-store`——边缘缓存直接失效，匿名访客和爬虫共享的 `s-maxage=300` 也就没了。而首帧准确度并不会更好：那段内联脚本在 CSS 之前就执行了。

这是「为了一个视觉偏好，牺牲整站缓存资格」的典型取舍，答案是不换。

## 六、这套结构是怎么保证不腐化的

「SSR 全量」不是一次性决定，是一次次改动里守住的。守的方式是断言，而不是自觉。

| 断言 | 守什么 |
|---|---|
| 静态页的 `<!--THEMEBOOT-->` 都被替换 | 主题注入没漏页 |
| 首页列表在 SSR 里就有（不被客户端覆盖） | 横幅/卡片不依赖 `load()` |
| 文章页目录条目数 = 正文 h2/h3 数 | 目录不是 JS 生的 |
| 评论 SSR 首屏有条目 | 评论区不是空壳 |
| 评论每页条数（服务端 / 客户端） | 两处切片口径一致，重绘不会把整本铺开 |
| `@media print` 段数量 | 打印样式没被折叠逻辑污染 |

第三条最容易腐化：目录如果是 JS 扫标题生成的，h2 改了目录不会跟着变；SSR 生成的话，两者天然同源。断言的做法是数两份——正文里的标题数、目录里的链接数——必须相等。

还有一条隐含约束：**服务端吐的 HTML 里不许有「等 JS 来填」的空容器。** 一旦有了，它就会在某次改动里变成永久空容器，而你的浏览器开着 JS 永远看不到。

## 七、后来补上的两件

上一版这一节写着三件「没做到」。其中两件现在做完了，第三件是刻意的取舍。

### 评论翻页

原来首屏把全部评论一次吐出来，一条都不留。评论少的时候看不出问题，评论多了就是「第 9 条以后要滚很久」，而「加载更多」这个按钮其实从来没有实现过——客户端只有一个「展开全文」（长评论折叠），两者名字很像，功能完全不同。

现在服务端按**根评论**分页，每页 8 条：

| 请求 | 顶层评论 | 页码 | 上一页 | 下一页 |
|---|---|---|---|---|
| `/p/xxx` | 8 | 第 1 / 2 页 | 禁用态 | `?cpage=2#comments` |
| `?cpage=2` | 5 | 第 2 / 2 页 | `?cpage=1#comments` | 禁用态 |
| `?cpage=99` | 5 | 第 2 / 2 页 | 同上 | 禁用态 |

四个设计点，每个都有代价考虑：

**只切根评论，回复跟着父走。** 一条根评论带十个回复，按总条数切会把它拦腰截断——第一页最后一条是「回复」，父评论在上一页。按根分页时，8 条根评论加它们的全部回复算一页。

**链接是真 `<a href>`。** 无 JS 点「下一页」就是整页导航到 `?cpage=2#comments`，落在评论区顶部。不需要 `onclick`，也不需要 history API。

**页码越界夹到末页，不 404。** `?cpage=99` 渲染第 2 页（200），而不是错误页——分页参数是用户能随手改的东西，把它当攻击面去 404 只会让爬虫和读者都撞墙。

**客户端重拉之后按同一页切。** 发完评论会重新请求 `/api/comments`，如果那一处不切片，整本评论会一次性铺开、分页控件消失。两边各有一个 `CMT_PER = 8`，一条等值断言锁着（客户端 5 条、服务端 8 条会被判红）。

发完评论还有一个细节：**跳到末页**。新评论永远在最后，停在原来的页面上，作者会以为发丢了。

### 搜索

原来那个搜索框根本不是表单——一个裸 `<input>`，回车没有任何默认行为。唯一能出结果的是客户端那只 320ms 防抖的接口，所以脚本被拦时，读者敲完字，唯一的变化是光标闪了两下。

现在它是 `<form action="/" method="get" role="search">`，服务端 `/?q=` 直接出结果：

| 项 | 改前 | 改后 |
|---|---|---|
| 无 JS 回车 | 无反应 | `GET /?q=dns` |
| 结果列表 | 骨架屏 | 3 张卡片（本机库实测） |
| 页面标题 | 「写字的地方」 | 「搜索：dns · Exia Blog」 |
| H1 | 「写字的地方」 | 「搜索：dns」 |
| 输入框 | 空 | 回填 `dns` |
| 有 JS 回车 | 走接口，地址栏不变 | 走接口，地址栏也换成 `?q=dns` |

真正的障碍不是模板，是 `listParams()` 里一句 `if (url.searchParams.get(''q'')) return null`：搜索页被整个踢给客户端，服务端连列表都不渲染。删掉这一句，搜索页和标签页、栏目页走同一条 `listPosts()`，结果、分页、空态全都免费拿到。

翻页链接也带住了搜索词：`/?q=dns&page=2`，不是 `/?q=dns?page=2`——拼接点只有 `pagerHtml()` 一处。

两个 SEO 约束没动：`?q=` 仍然 `noindex,follow`，canonical 指向 `/`。搜索词是任意字符串，进索引等于给爬虫开一个无限页面生成器；但结果里的文章链接值得被发现，所以保留 follow。

`?cpage=` 与 `?q=` 都带 query，按站里既有规则不进边缘缓存（`no-store`）。翻页和搜索每次回源——访问量本来就低，换「发布后列表还是旧的」这种 bug 不值。

### 剩下的取舍

主题切换在无 JS 时只能拿到默认主题。这一条不改，理由见第五节：为了一个视觉偏好牺牲整站缓存资格不值得。

灯箱也没做降级。图片还是那张图，只是点不开——把 `<a href>` 指向原图会让所有人多一次点击跳转，而放大这件事本来就是增强。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| 关 JS 后内容还在 | DevTools → Settings → Debugger → Disable JavaScript，刷新 | 正文 / 目录 / 评论都在 |
| 页面高度差 | 用第一节那段脚本，1440 视口跑两遍 | 首页与归档差 0，文章页差 < 100px |
| 折叠的降级方向 | 390 视口 + 禁用 JS，读 `details` 的 `open` | `true`（展开），不是 `false` |
| 灯箱确实是 JS 建的 | `curl` 页面后 `grep -c lightbox` | 0 |
| 目录不是 JS 生的 | `curl` 页面后数 `class="toc"` 里的 `<a>`，与正文标题数对比 | 相等 |
| 首页横幅在 SSR 里 | `curl` 首页后 `grep -c ''class="hero"''` | ≥ 1 |
| 主题注入没漏页 | `curl` 任意页后 `grep -c ''<!--THEMEBOOT-->''` | 0（占位都被替换了） |
| 无 JS 能用搜索 | 禁用 JS，在首页输入框敲词回车 | 地址栏变 `/?q=词`，列表被筛过 |
| 无 JS 能翻评论 | 禁用 JS，文章页点「下一页」 | 整页导航到 `?cpage=2#comments`，页码变 2 页 |
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>我把浏览器 JS 关掉，跑了首页、文章页、归档页三个模板，量了页面高度和关键元素：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>JS 关</th><th>JS 开</th><th>差</th></tr></thead><tbody><tr><td>首页（1440）</td><td>3,550px</td><td>3,550px</td><td><strong>0</strong></td></tr><tr><td>文章页（1440）</td><td>10,689px</td><td>10,774px</td><td>+85px（0.8%）</td></tr><tr><td>归档页（1440）</td><td>1,527px</td><td>1,527px</td><td><strong>0</strong></td></tr><tr><td>首页（390）</td><td>3,162px</td><td>2,511px</td><td>−651px</td></tr></tbody></table></div>
<p>前两行几乎没差，第三行差 651px——但那 651px 不是内容丢了，是<strong>侧栏折叠在 JS 关掉时退回了展开态</strong>。内容一个字不少，只是展开着。</p>
<p>也就是说：这个站的正文、导航、目录、右栏、评论区、相关文章、上下篇，全部由服务端直接吐出 HTML。JS 只负责四件交互：折叠开合、图片灯箱、主题切换、即时搜索。其中搜索另有服务端路径（见第七节），评论翻页则从头到尾都是真链接——关掉脚本，这两件照样能用。</p>
<p>这篇文章讲三件事：怎么把「SSR 到什么程度」量出来、为什么那 651px 反而是设计正确的证据、以及哪些交互确实离不开 JS（说清楚，不粉饰）。</p>
<h2 id="一-怎么量-开关-js-各跑一遍"><a class="h-anchor" href="#一-怎么量-开关-js-各跑一遍">#</a>一、怎么量：开关 JS 各跑一遍</h2>
<p><code>curl</code> 只能看到服务端吐的 HTML，看不出「少了 JS 之后布局还成不成立」。要量布局，得让浏览器真的不执行脚本。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> browser = <span class="tok-k">await</span> puppeteer.<span class="tok-f">launch</span>({ executablePath: chromePath, headless: <span class="tok-s">&#39;new&#39;</span> });

<span class="tok-k">for</span> (<span class="tok-k">const</span> jsEnabled <span class="tok-k">of</span> [<span class="tok-k">false</span>, <span class="tok-k">true</span>]) {
  <span class="tok-k">const</span> page = <span class="tok-k">await</span> browser.<span class="tok-f">newPage</span>();
  <span class="tok-k">await</span> page.<span class="tok-f">setJavaScriptEnabled</span>(jsEnabled);      <span class="tok-c">// 关键这一行</span>
  <span class="tok-k">await</span> page.<span class="tok-f">setViewport</span>({ width: <span class="tok-n">1440</span>, height: <span class="tok-n">900</span> });
  <span class="tok-k">await</span> page.<span class="tok-f">goto</span>(url, { waitUntil: <span class="tok-s">&#39;domcontentloaded&#39;</span> });
  <span class="tok-k">await</span> <span class="tok-k">new</span> <span class="tok-f">Promise</span>((r) =&gt; <span class="tok-f">setTimeout</span>(r, jsEnabled ? <span class="tok-n">1200</span> : <span class="tok-n">200</span>));
  <span class="tok-k">const</span> m = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>(() =&gt; ({
    scroll: document.documentElement.scrollHeight,
    hero: !!document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .hero&#39;</span>),
    cards: document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;.post-card&#39;</span>).length,
    side: document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;.home-side&#39;</span>)?.<span class="tok-f">getBoundingClientRect</span>().height,
  }));
  console.<span class="tok-f">log</span>(jsEnabled ? <span class="tok-s">&#39;ON &#39;</span> : <span class="tok-s">&#39;OFF&#39;</span>, m);
}</code></pre></div>
<p>两个细节：</p>
<p><strong><code>setJavaScriptEnabled(false)</code> 要设在 <code>goto</code> 之前。</strong> 设在之后只影响后续的执行，不会撤掉已经跑过的脚本——页面里的横幅、卡片早就由 JS 补完了，你测的是「JS 跑完之后又禁掉」。</p>
<p><strong>等待时间要分档。</strong> JS 开着时等 1.2 秒（让懒加载和布局稳定），关着时等 0.2 秒就够——没有脚本要跑。两边等一样长会让 OFF 那组白等，但更重要的是<strong>别让 ON 那组等太少</strong>：量高度时如果图还没加载，<code>aspect-ratio</code> 没撑开，高度是塌的。</p>
<h2 id="二-1440-下几乎没有差别-说明什么"><a class="h-anchor" href="#二-1440-下几乎没有差别-说明什么">#</a>二、1440 下几乎没有差别，说明什么</h2>
<div class="table-wrap"><table><thead><tr><th>元素</th><th>JS 关</th><th>JS 开</th></tr></thead><tbody><tr><td>首页横幅</td><td>1236×310</td><td>1236×310</td></tr><tr><td>首页卡片</td><td>452×450，10 张</td><td>452×450，10 张</td></tr><tr><td>侧栏</td><td>300×662</td><td>300×662</td></tr><tr><td>文章正文卡</td><td>1316×10410</td><td>1316×10495</td></tr><tr><td>目录</td><td>232×9647</td><td>232×9650</td></tr><tr><td>右栏</td><td>300×519</td><td>300×519</td></tr><tr><td>评论区</td><td>660×637</td><td>660×719</td></tr></tbody></table></div>
<p>唯一有变化的是评论区（637 → 719）和紧随其后的 <code>.post-tail</code>（663 → 745），都是 +82px。</p>
<p>这 82px 是 JS 补的一行东西——评论表单里动态插入的那部分（字数提示 / 验证码容器）。它不影响可读性，只是「多一个提示条」。所以文章页总高差 85px，占比 0.8%。</p>
<p>这张表证明的是：<strong>布局不是靠 JS 撑起来的。</strong> 网格、断点、目录的 sticky、右栏的两格排布、评论区的独立白卡，全部由 CSS 决定，而 CSS 作用在服务端吐出来的那份 DOM 上。</p>
<p>反过来说，如果这张表里目录宽度是 0、或者右栏消失，那就说明这些结构是 JS 生的——那样关掉 JS 时页面会从「有目录的两栏」塌成「一栏纯文本」。这个站没有塌。</p>
<h2 id="三-390-那-651px-降级方向选对了的证据"><a class="h-anchor" href="#三-390-那-651px-降级方向选对了的证据">#</a>三、390 那 651px：降级方向选对了的证据</h2>
<p>手机视口下差别很大：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>JS 关</th><th>JS 开</th></tr></thead><tbody><tr><td><code>details[open]</code></td><td><code>true</code></td><td><code>false</code></td></tr><tr><td>侧栏高度</td><td>710px</td><td>60px</td></tr><tr><td>页面总高</td><td>3,162px</td><td>2,511px</td></tr></tbody></table></div>
<p>差 651px。</p>
<p>看到这个数第一反应是「关 JS 之后手机变得很长」。但方向要看清楚：<strong>JS 关掉时是「展开」，JS 开着时是「收起」。</strong></p>
<p>模板里写的是 <code>&lt;details open&gt;</code>，脚本在窄屏把 <code>open</code> 摘掉。所以：</p>
<ul><li>脚本跑起来 → 手机收起（60px），桌面展开</li><li>脚本没跑起来 → 退回模板原样（展开），手机和桌面都展开</li></ul>
<p>这两种结果里，第二种是「多滚 651px」，第一种的失效版本会是「内容消失」。选前者。</p>
<p>这条选择的判据不是「哪个更好看」，是「<strong>脚本失效时最坏的结果是哪一个</strong>」。内容不见是内容问题，多滚两屏是可用性问题。</p>
<h2 id="四-服务端到底吐了什么"><a class="h-anchor" href="#四-服务端到底吐了什么">#</a>四、服务端到底吐了什么</h2>
<p><code>curl</code> 一份文章页 HTML（71,829 字节），数关键词出现次数：</p>
<div class="table-wrap"><table><thead><tr><th>结构</th><th>次数</th><th>说明</th></tr></thead><tbody><tr><td><code>toc</code></td><td>52</td><td>目录的容器、每个条目、锚点全在</td></tr><tr><td><code>post-side</code></td><td>1</td><td>右侧栏容器（系列 / 相关 / 上下篇）</td></tr><tr><td><code>post-tail</code></td><td>1</td><td>评论区所在的独立白卡</td></tr><tr><td><code>comment</code></td><td>20</td><td>评论列表 + 表单</td></tr><tr><td><code>readbar</code></td><td>3</td><td>阅读进度条的容器与按钮</td></tr><tr><td><code>lightbox</code></td><td><strong>0</strong></td><td>灯箱是 JS 建的</td></tr></tbody></table></div>
<p>首页 HTML 里：<code>hero</code> 23 处、<code>card-cover</code> 11 处、<code>side-fold</code> 5 处、<code>&lt;details&gt;</code> 2 个。</p>
<p>数「出现次数」这件事本身有陷阱：<code>toc</code> 52 次不代表 52 个目录条目，它连类名、<code>id</code>、<code>aria</code> 引用一起算进去了。所以这张表只能用来判断「在不在」，不能用来判断「有几个」。真要数条目，得用 DOM 查询。</p>
<p>还有一个更隐蔽的：<strong>内联脚本里的模板字符串也会被数进去。</strong> 做完评论分页那天，我 <code>curl</code> 线上文章页 <code>grep &#39;&lt;nav class=&quot;cmt-pager&quot;&#39;</code>，有结果，于是以为分页控件渲染出来了——实际那篇文章只有 3 条评论，<code>#cmt-pager</code> 是空的。命中的是 <code>&lt;script&gt;</code> 里 <code>cmtPagerHtml()</code> 函数返回的那个模板字符串。同一份 HTML 里，真输出和「将来可能输出的源码」长得一模一样，<code>grep -c</code> 分不出来。判据必须限定在容器里（<code>#cmt-pager</code> 的内部），或者直接上 DOM。</p>
<p><code>comment</code> 那一行尤其不能当判据：它随评论条数线性变化。评论分页做出来之后，服务端还多吐了 <code>id=&quot;cmt-pager&quot;</code> 与 <code>data-per=&quot;8&quot;</code>（每页条数），而 <code>&lt;nav class=&quot;cmt-pager&quot;&gt;</code> 只在超过一页时才出现——所以「有没有分页容器」查得到，「有没有分页控件」得看条数。</p>
<p><code>lightbox</code> 是 0，这点很重要：灯箱的遮罩、按钮、关闭逻辑全部由 JS 生成，服务端一点都不吐。这样做的理由是<strong>不用灯箱的人不该付这份字节</strong>（约 3 KB 的 HTML + 1 KB 的 CSS）。代价是关掉 JS 之后点图片没有任何反应——图片还是那张图，只是不放大。</p>
<h2 id="五-js-到底负责哪几件"><a class="h-anchor" href="#五-js-到底负责哪几件">#</a>五、JS 到底负责哪几件</h2>
<div class="table-wrap"><table><thead><tr><th>功能</th><th>关掉 JS 之后</th><th>为什么放在客户端</th></tr></thead><tbody><tr><td>侧栏折叠</td><td>一直展开</td><td>需要响应视口变化；CSS 关不掉 <code>&lt;details&gt;</code></td></tr><tr><td>图片灯箱</td><td>点图无反应</td><td>只有一部分人要；不给所有人付字节</td></tr><tr><td>主题切换</td><td>停在服务端给的默认主题</td><td>偏好存在 localStorage；服务端不按 cookie 出页面（会破坏共享缓存）</td></tr><tr><td>即时搜索</td><td>输入时不筛，回车走 <code>GET /?q=</code></td><td>边打边筛必须实时打接口；表单只是兜底路径</td></tr><tr><td>评论翻页</td><td><code>?cpage=N</code> 整页导航</td><td>首屏之外本来就要多一页数据，链接比脚本便宜</td></tr></tbody></table></div>
<p>共同点：<strong>它们都是「交互」，不是「内容」。</strong> 交互失效时，内容仍然完整——搜索失效你还能翻归档，评论翻页失效你还能看第一页。</p>
<p>反过来说，有一条线必须守住：<strong>任何「内容」都不许只在 JS 里生成。</strong> 首页横幅是这条线上最典型的案例——列表非空时，<code>index.html</code> 的 <code>load()</code> 不会执行（服务端已经把列表塞进去了），所以横幅必须在服务端注入。这一点踩过：一度以为客户端填充会跑，结果首页横幅在部分入口下是空的。</p>
<p>判断方法很简单：<strong>对每个「看起来像组件」的块，问一句「关掉 JS 它还在不在」。</strong> 不在，就得决定它算内容还是交互。</p>
<h3 id="主题为什么不能进-cookie"><a class="h-anchor" href="#主题为什么不能进-cookie">#</a>主题为什么不能进 cookie</h3>
<p>主题偏好存在 <code>localStorage</code>，服务端不读它，页面永远按 <code>SITE_THEME</code> 出默认主题，再由一段内联在 <code>&lt;head&gt;</code> 里的脚本在 CSS 到手之前改写 <code>data-theme</code>。</p>
<p>如果改成「服务端按 cookie 出不同 HTML」，就要加 <code>Vary: Cookie</code> 或 <code>no-store</code>——边缘缓存直接失效，匿名访客和爬虫共享的 <code>s-maxage=300</code> 也就没了。而首帧准确度并不会更好：那段内联脚本在 CSS 之前就执行了。</p>
<p>这是「为了一个视觉偏好，牺牲整站缓存资格」的典型取舍，答案是不换。</p>
<h2 id="六-这套结构是怎么保证不腐化的"><a class="h-anchor" href="#六-这套结构是怎么保证不腐化的">#</a>六、这套结构是怎么保证不腐化的</h2>
<p>「SSR 全量」不是一次性决定，是一次次改动里守住的。守的方式是断言，而不是自觉。</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th></tr></thead><tbody><tr><td>静态页的 <code>&lt;!--THEMEBOOT--&gt;</code> 都被替换</td><td>主题注入没漏页</td></tr><tr><td>首页列表在 SSR 里就有（不被客户端覆盖）</td><td>横幅/卡片不依赖 <code>load()</code></td></tr><tr><td>文章页目录条目数 = 正文 h2/h3 数</td><td>目录不是 JS 生的</td></tr><tr><td>评论 SSR 首屏有条目</td><td>评论区不是空壳</td></tr><tr><td>评论每页条数（服务端 / 客户端）</td><td>两处切片口径一致，重绘不会把整本铺开</td></tr><tr><td><code>@media print</code> 段数量</td><td>打印样式没被折叠逻辑污染</td></tr></tbody></table></div>
<p>第三条最容易腐化：目录如果是 JS 扫标题生成的，h2 改了目录不会跟着变；SSR 生成的话，两者天然同源。断言的做法是数两份——正文里的标题数、目录里的链接数——必须相等。</p>
<p>还有一条隐含约束：<strong>服务端吐的 HTML 里不许有「等 JS 来填」的空容器。</strong> 一旦有了，它就会在某次改动里变成永久空容器，而你的浏览器开着 JS 永远看不到。</p>
<h2 id="七-后来补上的两件"><a class="h-anchor" href="#七-后来补上的两件">#</a>七、后来补上的两件</h2>
<p>上一版这一节写着三件「没做到」。其中两件现在做完了，第三件是刻意的取舍。</p>
<h3 id="评论翻页"><a class="h-anchor" href="#评论翻页">#</a>评论翻页</h3>
<p>原来首屏把全部评论一次吐出来，一条都不留。评论少的时候看不出问题，评论多了就是「第 9 条以后要滚很久」，而「加载更多」这个按钮其实从来没有实现过——客户端只有一个「展开全文」（长评论折叠），两者名字很像，功能完全不同。</p>
<p>现在服务端按<strong>根评论</strong>分页，每页 8 条：</p>
<div class="table-wrap"><table><thead><tr><th>请求</th><th>顶层评论</th><th>页码</th><th>上一页</th><th>下一页</th></tr></thead><tbody><tr><td><code>/p/xxx</code></td><td>8</td><td>第 1 / 2 页</td><td>禁用态</td><td><code>?cpage=2#comments</code></td></tr><tr><td><code>?cpage=2</code></td><td>5</td><td>第 2 / 2 页</td><td><code>?cpage=1#comments</code></td><td>禁用态</td></tr><tr><td><code>?cpage=99</code></td><td>5</td><td>第 2 / 2 页</td><td>同上</td><td>禁用态</td></tr></tbody></table></div>
<p>四个设计点，每个都有代价考虑：</p>
<p><strong>只切根评论，回复跟着父走。</strong> 一条根评论带十个回复，按总条数切会把它拦腰截断——第一页最后一条是「回复」，父评论在上一页。按根分页时，8 条根评论加它们的全部回复算一页。</p>
<p><strong>链接是真 <code>&lt;a href&gt;</code>。</strong> 无 JS 点「下一页」就是整页导航到 <code>?cpage=2#comments</code>，落在评论区顶部。不需要 <code>onclick</code>，也不需要 history API。</p>
<p><strong>页码越界夹到末页，不 404。</strong> <code>?cpage=99</code> 渲染第 2 页（200），而不是错误页——分页参数是用户能随手改的东西，把它当攻击面去 404 只会让爬虫和读者都撞墙。</p>
<p><strong>客户端重拉之后按同一页切。</strong> 发完评论会重新请求 <code>/api/comments</code>，如果那一处不切片，整本评论会一次性铺开、分页控件消失。两边各有一个 <code>CMT_PER = 8</code>，一条等值断言锁着（客户端 5 条、服务端 8 条会被判红）。</p>
<p>发完评论还有一个细节：<strong>跳到末页</strong>。新评论永远在最后，停在原来的页面上，作者会以为发丢了。</p>
<h3 id="搜索"><a class="h-anchor" href="#搜索">#</a>搜索</h3>
<p>原来那个搜索框根本不是表单——一个裸 <code>&lt;input&gt;</code>，回车没有任何默认行为。唯一能出结果的是客户端那只 320ms 防抖的接口，所以脚本被拦时，读者敲完字，唯一的变化是光标闪了两下。</p>
<p>现在它是 <code>&lt;form action=&quot;/&quot; method=&quot;get&quot; role=&quot;search&quot;&gt;</code>，服务端 <code>/?q=</code> 直接出结果：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td>无 JS 回车</td><td>无反应</td><td><code>GET /?q=dns</code></td></tr><tr><td>结果列表</td><td>骨架屏</td><td>3 张卡片（本机库实测）</td></tr><tr><td>页面标题</td><td>「写字的地方」</td><td>「搜索：dns · Exia Blog」</td></tr><tr><td>H1</td><td>「写字的地方」</td><td>「搜索：dns」</td></tr><tr><td>输入框</td><td>空</td><td>回填 <code>dns</code></td></tr><tr><td>有 JS 回车</td><td>走接口，地址栏不变</td><td>走接口，地址栏也换成 <code>?q=dns</code></td></tr></tbody></table></div>
<p>真正的障碍不是模板，是 <code>listParams()</code> 里一句 <code>if (url.searchParams.get(&#39;q&#39;)) return null</code>：搜索页被整个踢给客户端，服务端连列表都不渲染。删掉这一句，搜索页和标签页、栏目页走同一条 <code>listPosts()</code>，结果、分页、空态全都免费拿到。</p>
<p>翻页链接也带住了搜索词：<code>/?q=dns&amp;page=2</code>，不是 <code>/?q=dns?page=2</code>——拼接点只有 <code>pagerHtml()</code> 一处。</p>
<p>两个 SEO 约束没动：<code>?q=</code> 仍然 <code>noindex,follow</code>，canonical 指向 <code>/</code>。搜索词是任意字符串，进索引等于给爬虫开一个无限页面生成器；但结果里的文章链接值得被发现，所以保留 follow。</p>
<p><code>?cpage=</code> 与 <code>?q=</code> 都带 query，按站里既有规则不进边缘缓存（<code>no-store</code>）。翻页和搜索每次回源——访问量本来就低，换「发布后列表还是旧的」这种 bug 不值。</p>
<h3 id="剩下的取舍"><a class="h-anchor" href="#剩下的取舍">#</a>剩下的取舍</h3>
<p>主题切换在无 JS 时只能拿到默认主题。这一条不改，理由见第五节：为了一个视觉偏好牺牲整站缓存资格不值得。</p>
<p>灯箱也没做降级。图片还是那张图，只是点不开——把 <code>&lt;a href&gt;</code> 指向原图会让所有人多一次点击跳转，而放大这件事本来就是增强。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>怎么做</th><th>期望</th></tr></thead><tbody><tr><td>关 JS 后内容还在</td><td>DevTools → Settings → Debugger → Disable JavaScript，刷新</td><td>正文 / 目录 / 评论都在</td></tr><tr><td>页面高度差</td><td>用第一节那段脚本，1440 视口跑两遍</td><td>首页与归档差 0，文章页差 &lt; 100px</td></tr><tr><td>折叠的降级方向</td><td>390 视口 + 禁用 JS，读 <code>details</code> 的 <code>open</code></td><td><code>true</code>（展开），不是 <code>false</code></td></tr><tr><td>灯箱确实是 JS 建的</td><td><code>curl</code> 页面后 <code>grep -c lightbox</code></td><td>0</td></tr><tr><td>目录不是 JS 生的</td><td><code>curl</code> 页面后数 <code>class=&quot;toc&quot;</code> 里的 <code>&lt;a&gt;</code>，与正文标题数对比</td><td>相等</td></tr><tr><td>首页横幅在 SSR 里</td><td><code>curl</code> 首页后 <code>grep -c &#39;class=&quot;hero&quot;&#39;</code></td><td>≥ 1</td></tr><tr><td>主题注入没漏页</td><td><code>curl</code> 任意页后 <code>grep -c &#39;&lt;!--THEMEBOOT--&gt;&#39;</code></td><td>0（占位都被替换了）</td></tr><tr><td>无 JS 能用搜索</td><td>禁用 JS，在首页输入框敲词回车</td><td>地址栏变 <code>/?q=词</code>，列表被筛过</td></tr><tr><td>无 JS 能翻评论</td><td>禁用 JS，文章页点「下一页」</td><td>整页导航到 <code>?cpage=2#comments</code>，页码变 2 页</td></tr></tbody></table></div>', '', 'site', '用 `setJavaScriptEnabled(false)` 各跑一遍：1440 下首页与归档页面高度差 0，文章页差 85px。390 下差 651px，但那是侧栏折叠退回展开态 —— 内容一个字不少，降级方向选对了。文章页 SSR 里目录 52 处、右栏、评论全在，灯箱 0 处。补上的两件：评论按根评论分页（`?cpage=N` 真链接，回复不跨页），搜索走 `GET /?q=` 服务端结果页（`listParams` 里那句 `return null` 才是真正的拦路虎）。',
        '', 0, 0, 0, 1, '2027-03-20 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '关掉 JS 之后：12 个页面一个字没少，交互退成了链接', content = '## 结论

我把浏览器 JS 关掉，跑了首页、文章页、归档页三个模板，量了页面高度和关键元素：

| 页面 | JS 关 | JS 开 | 差 |
|---|---|---|---|
| 首页（1440） | 3,550px | 3,550px | **0** |
| 文章页（1440） | 10,689px | 10,774px | +85px（0.8%） |
| 归档页（1440） | 1,527px | 1,527px | **0** |
| 首页（390） | 3,162px | 2,511px | −651px |

前两行几乎没差，第三行差 651px——但那 651px 不是内容丢了，是**侧栏折叠在 JS 关掉时退回了展开态**。内容一个字不少，只是展开着。

也就是说：这个站的正文、导航、目录、右栏、评论区、相关文章、上下篇，全部由服务端直接吐出 HTML。JS 只负责四件交互：折叠开合、图片灯箱、主题切换、即时搜索。其中搜索另有服务端路径（见第七节），评论翻页则从头到尾都是真链接——关掉脚本，这两件照样能用。

这篇文章讲三件事：怎么把「SSR 到什么程度」量出来、为什么那 651px 反而是设计正确的证据、以及哪些交互确实离不开 JS（说清楚，不粉饰）。

## 一、怎么量：开关 JS 各跑一遍

`curl` 只能看到服务端吐的 HTML，看不出「少了 JS 之后布局还成不成立」。要量布局，得让浏览器真的不执行脚本。

```js
const browser = await puppeteer.launch({ executablePath: chromePath, headless: ''new'' });

for (const jsEnabled of [false, true]) {
  const page = await browser.newPage();
  await page.setJavaScriptEnabled(jsEnabled);      // 关键这一行
  await page.setViewport({ width: 1440, height: 900 });
  await page.goto(url, { waitUntil: ''domcontentloaded'' });
  await new Promise((r) => setTimeout(r, jsEnabled ? 1200 : 200));
  const m = await page.evaluate(() => ({
    scroll: document.documentElement.scrollHeight,
    hero: !!document.querySelector(''main.home .hero''),
    cards: document.querySelectorAll(''.post-card'').length,
    side: document.querySelector(''.home-side'')?.getBoundingClientRect().height,
  }));
  console.log(jsEnabled ? ''ON '' : ''OFF'', m);
}
```

两个细节：

**`setJavaScriptEnabled(false)` 要设在 `goto` 之前。** 设在之后只影响后续的执行，不会撤掉已经跑过的脚本——页面里的横幅、卡片早就由 JS 补完了，你测的是「JS 跑完之后又禁掉」。

**等待时间要分档。** JS 开着时等 1.2 秒（让懒加载和布局稳定），关着时等 0.2 秒就够——没有脚本要跑。两边等一样长会让 OFF 那组白等，但更重要的是**别让 ON 那组等太少**：量高度时如果图还没加载，`aspect-ratio` 没撑开，高度是塌的。

## 二、1440 下几乎没有差别，说明什么

| 元素 | JS 关 | JS 开 |
|---|---|---|
| 首页横幅 | 1236×310 | 1236×310 |
| 首页卡片 | 452×450，10 张 | 452×450，10 张 |
| 侧栏 | 300×662 | 300×662 |
| 文章正文卡 | 1316×10410 | 1316×10495 |
| 目录 | 232×9647 | 232×9650 |
| 右栏 | 300×519 | 300×519 |
| 评论区 | 660×637 | 660×719 |

唯一有变化的是评论区（637 → 719）和紧随其后的 `.post-tail`（663 → 745），都是 +82px。

这 82px 是 JS 补的一行东西——评论表单里动态插入的那部分（字数提示 / 验证码容器）。它不影响可读性，只是「多一个提示条」。所以文章页总高差 85px，占比 0.8%。

这张表证明的是：**布局不是靠 JS 撑起来的。** 网格、断点、目录的 sticky、右栏的两格排布、评论区的独立白卡，全部由 CSS 决定，而 CSS 作用在服务端吐出来的那份 DOM 上。

反过来说，如果这张表里目录宽度是 0、或者右栏消失，那就说明这些结构是 JS 生的——那样关掉 JS 时页面会从「有目录的两栏」塌成「一栏纯文本」。这个站没有塌。

## 三、390 那 651px：降级方向选对了的证据

手机视口下差别很大：

| | JS 关 | JS 开 |
|---|---|---|
| `details[open]` | `true` | `false` |
| 侧栏高度 | 710px | 60px |
| 页面总高 | 3,162px | 2,511px |

差 651px。

看到这个数第一反应是「关 JS 之后手机变得很长」。但方向要看清楚：**JS 关掉时是「展开」，JS 开着时是「收起」。**

模板里写的是 `<details open>`，脚本在窄屏把 `open` 摘掉。所以：

- 脚本跑起来 → 手机收起（60px），桌面展开
- 脚本没跑起来 → 退回模板原样（展开），手机和桌面都展开

这两种结果里，第二种是「多滚 651px」，第一种的失效版本会是「内容消失」。选前者。

这条选择的判据不是「哪个更好看」，是「**脚本失效时最坏的结果是哪一个**」。内容不见是内容问题，多滚两屏是可用性问题。

## 四、服务端到底吐了什么

`curl` 一份文章页 HTML（71,829 字节），数关键词出现次数：

| 结构 | 次数 | 说明 |
|---|---|---|
| `toc` | 52 | 目录的容器、每个条目、锚点全在 |
| `post-side` | 1 | 右侧栏容器（系列 / 相关 / 上下篇） |
| `post-tail` | 1 | 评论区所在的独立白卡 |
| `comment` | 20 | 评论列表 + 表单 |
| `readbar` | 3 | 阅读进度条的容器与按钮 |
| `lightbox` | **0** | 灯箱是 JS 建的 |

首页 HTML 里：`hero` 23 处、`card-cover` 11 处、`side-fold` 5 处、`<details>` 2 个。

数「出现次数」这件事本身有陷阱：`toc` 52 次不代表 52 个目录条目，它连类名、`id`、`aria` 引用一起算进去了。所以这张表只能用来判断「在不在」，不能用来判断「有几个」。真要数条目，得用 DOM 查询。

还有一个更隐蔽的：**内联脚本里的模板字符串也会被数进去。** 做完评论分页那天，我 `curl` 线上文章页 `grep ''<nav class="cmt-pager"''`，有结果，于是以为分页控件渲染出来了——实际那篇文章只有 3 条评论，`#cmt-pager` 是空的。命中的是 `<script>` 里 `cmtPagerHtml()` 函数返回的那个模板字符串。同一份 HTML 里，真输出和「将来可能输出的源码」长得一模一样，`grep -c` 分不出来。判据必须限定在容器里（`#cmt-pager` 的内部），或者直接上 DOM。

`comment` 那一行尤其不能当判据：它随评论条数线性变化。评论分页做出来之后，服务端还多吐了 `id="cmt-pager"` 与 `data-per="8"`（每页条数），而 `<nav class="cmt-pager">` 只在超过一页时才出现——所以「有没有分页容器」查得到，「有没有分页控件」得看条数。

`lightbox` 是 0，这点很重要：灯箱的遮罩、按钮、关闭逻辑全部由 JS 生成，服务端一点都不吐。这样做的理由是**不用灯箱的人不该付这份字节**（约 3 KB 的 HTML + 1 KB 的 CSS）。代价是关掉 JS 之后点图片没有任何反应——图片还是那张图，只是不放大。

## 五、JS 到底负责哪几件

| 功能 | 关掉 JS 之后 | 为什么放在客户端 |
|---|---|---|
| 侧栏折叠 | 一直展开 | 需要响应视口变化；CSS 关不掉 `<details>` |
| 图片灯箱 | 点图无反应 | 只有一部分人要；不给所有人付字节 |
| 主题切换 | 停在服务端给的默认主题 | 偏好存在 localStorage；服务端不按 cookie 出页面（会破坏共享缓存） |
| 即时搜索 | 输入时不筛，回车走 `GET /?q=` | 边打边筛必须实时打接口；表单只是兜底路径 |
| 评论翻页 | `?cpage=N` 整页导航 | 首屏之外本来就要多一页数据，链接比脚本便宜 |

共同点：**它们都是「交互」，不是「内容」。** 交互失效时，内容仍然完整——搜索失效你还能翻归档，评论翻页失效你还能看第一页。

反过来说，有一条线必须守住：**任何「内容」都不许只在 JS 里生成。** 首页横幅是这条线上最典型的案例——列表非空时，`index.html` 的 `load()` 不会执行（服务端已经把列表塞进去了），所以横幅必须在服务端注入。这一点踩过：一度以为客户端填充会跑，结果首页横幅在部分入口下是空的。

判断方法很简单：**对每个「看起来像组件」的块，问一句「关掉 JS 它还在不在」。** 不在，就得决定它算内容还是交互。

### 主题为什么不能进 cookie

主题偏好存在 `localStorage`，服务端不读它，页面永远按 `SITE_THEME` 出默认主题，再由一段内联在 `<head>` 里的脚本在 CSS 到手之前改写 `data-theme`。

如果改成「服务端按 cookie 出不同 HTML」，就要加 `Vary: Cookie` 或 `no-store`——边缘缓存直接失效，匿名访客和爬虫共享的 `s-maxage=300` 也就没了。而首帧准确度并不会更好：那段内联脚本在 CSS 之前就执行了。

这是「为了一个视觉偏好，牺牲整站缓存资格」的典型取舍，答案是不换。

## 六、这套结构是怎么保证不腐化的

「SSR 全量」不是一次性决定，是一次次改动里守住的。守的方式是断言，而不是自觉。

| 断言 | 守什么 |
|---|---|
| 静态页的 `<!--THEMEBOOT-->` 都被替换 | 主题注入没漏页 |
| 首页列表在 SSR 里就有（不被客户端覆盖） | 横幅/卡片不依赖 `load()` |
| 文章页目录条目数 = 正文 h2/h3 数 | 目录不是 JS 生的 |
| 评论 SSR 首屏有条目 | 评论区不是空壳 |
| 评论每页条数（服务端 / 客户端） | 两处切片口径一致，重绘不会把整本铺开 |
| `@media print` 段数量 | 打印样式没被折叠逻辑污染 |

第三条最容易腐化：目录如果是 JS 扫标题生成的，h2 改了目录不会跟着变；SSR 生成的话，两者天然同源。断言的做法是数两份——正文里的标题数、目录里的链接数——必须相等。

还有一条隐含约束：**服务端吐的 HTML 里不许有「等 JS 来填」的空容器。** 一旦有了，它就会在某次改动里变成永久空容器，而你的浏览器开着 JS 永远看不到。

## 七、后来补上的两件

上一版这一节写着三件「没做到」。其中两件现在做完了，第三件是刻意的取舍。

### 评论翻页

原来首屏把全部评论一次吐出来，一条都不留。评论少的时候看不出问题，评论多了就是「第 9 条以后要滚很久」，而「加载更多」这个按钮其实从来没有实现过——客户端只有一个「展开全文」（长评论折叠），两者名字很像，功能完全不同。

现在服务端按**根评论**分页，每页 8 条：

| 请求 | 顶层评论 | 页码 | 上一页 | 下一页 |
|---|---|---|---|---|
| `/p/xxx` | 8 | 第 1 / 2 页 | 禁用态 | `?cpage=2#comments` |
| `?cpage=2` | 5 | 第 2 / 2 页 | `?cpage=1#comments` | 禁用态 |
| `?cpage=99` | 5 | 第 2 / 2 页 | 同上 | 禁用态 |

四个设计点，每个都有代价考虑：

**只切根评论，回复跟着父走。** 一条根评论带十个回复，按总条数切会把它拦腰截断——第一页最后一条是「回复」，父评论在上一页。按根分页时，8 条根评论加它们的全部回复算一页。

**链接是真 `<a href>`。** 无 JS 点「下一页」就是整页导航到 `?cpage=2#comments`，落在评论区顶部。不需要 `onclick`，也不需要 history API。

**页码越界夹到末页，不 404。** `?cpage=99` 渲染第 2 页（200），而不是错误页——分页参数是用户能随手改的东西，把它当攻击面去 404 只会让爬虫和读者都撞墙。

**客户端重拉之后按同一页切。** 发完评论会重新请求 `/api/comments`，如果那一处不切片，整本评论会一次性铺开、分页控件消失。两边各有一个 `CMT_PER = 8`，一条等值断言锁着（客户端 5 条、服务端 8 条会被判红）。

发完评论还有一个细节：**跳到末页**。新评论永远在最后，停在原来的页面上，作者会以为发丢了。

### 搜索

原来那个搜索框根本不是表单——一个裸 `<input>`，回车没有任何默认行为。唯一能出结果的是客户端那只 320ms 防抖的接口，所以脚本被拦时，读者敲完字，唯一的变化是光标闪了两下。

现在它是 `<form action="/" method="get" role="search">`，服务端 `/?q=` 直接出结果：

| 项 | 改前 | 改后 |
|---|---|---|
| 无 JS 回车 | 无反应 | `GET /?q=dns` |
| 结果列表 | 骨架屏 | 3 张卡片（本机库实测） |
| 页面标题 | 「写字的地方」 | 「搜索：dns · Exia Blog」 |
| H1 | 「写字的地方」 | 「搜索：dns」 |
| 输入框 | 空 | 回填 `dns` |
| 有 JS 回车 | 走接口，地址栏不变 | 走接口，地址栏也换成 `?q=dns` |

真正的障碍不是模板，是 `listParams()` 里一句 `if (url.searchParams.get(''q'')) return null`：搜索页被整个踢给客户端，服务端连列表都不渲染。删掉这一句，搜索页和标签页、栏目页走同一条 `listPosts()`，结果、分页、空态全都免费拿到。

翻页链接也带住了搜索词：`/?q=dns&page=2`，不是 `/?q=dns?page=2`——拼接点只有 `pagerHtml()` 一处。

两个 SEO 约束没动：`?q=` 仍然 `noindex,follow`，canonical 指向 `/`。搜索词是任意字符串，进索引等于给爬虫开一个无限页面生成器；但结果里的文章链接值得被发现，所以保留 follow。

`?cpage=` 与 `?q=` 都带 query，按站里既有规则不进边缘缓存（`no-store`）。翻页和搜索每次回源——访问量本来就低，换「发布后列表还是旧的」这种 bug 不值。

### 剩下的取舍

主题切换在无 JS 时只能拿到默认主题。这一条不改，理由见第五节：为了一个视觉偏好牺牲整站缓存资格不值得。

灯箱也没做降级。图片还是那张图，只是点不开——把 `<a href>` 指向原图会让所有人多一次点击跳转，而放大这件事本来就是增强。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| 关 JS 后内容还在 | DevTools → Settings → Debugger → Disable JavaScript，刷新 | 正文 / 目录 / 评论都在 |
| 页面高度差 | 用第一节那段脚本，1440 视口跑两遍 | 首页与归档差 0，文章页差 < 100px |
| 折叠的降级方向 | 390 视口 + 禁用 JS，读 `details` 的 `open` | `true`（展开），不是 `false` |
| 灯箱确实是 JS 建的 | `curl` 页面后 `grep -c lightbox` | 0 |
| 目录不是 JS 生的 | `curl` 页面后数 `class="toc"` 里的 `<a>`，与正文标题数对比 | 相等 |
| 首页横幅在 SSR 里 | `curl` 首页后 `grep -c ''class="hero"''` | ≥ 1 |
| 主题注入没漏页 | `curl` 任意页后 `grep -c ''<!--THEMEBOOT-->''` | 0（占位都被替换了） |
| 无 JS 能用搜索 | 禁用 JS，在首页输入框敲词回车 | 地址栏变 `/?q=词`，列表被筛过 |
| 无 JS 能翻评论 | 禁用 JS，文章页点「下一页」 | 整页导航到 `?cpage=2#comments`，页码变 2 页 |
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>我把浏览器 JS 关掉，跑了首页、文章页、归档页三个模板，量了页面高度和关键元素：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>JS 关</th><th>JS 开</th><th>差</th></tr></thead><tbody><tr><td>首页（1440）</td><td>3,550px</td><td>3,550px</td><td><strong>0</strong></td></tr><tr><td>文章页（1440）</td><td>10,689px</td><td>10,774px</td><td>+85px（0.8%）</td></tr><tr><td>归档页（1440）</td><td>1,527px</td><td>1,527px</td><td><strong>0</strong></td></tr><tr><td>首页（390）</td><td>3,162px</td><td>2,511px</td><td>−651px</td></tr></tbody></table></div>
<p>前两行几乎没差，第三行差 651px——但那 651px 不是内容丢了，是<strong>侧栏折叠在 JS 关掉时退回了展开态</strong>。内容一个字不少，只是展开着。</p>
<p>也就是说：这个站的正文、导航、目录、右栏、评论区、相关文章、上下篇，全部由服务端直接吐出 HTML。JS 只负责四件交互：折叠开合、图片灯箱、主题切换、即时搜索。其中搜索另有服务端路径（见第七节），评论翻页则从头到尾都是真链接——关掉脚本，这两件照样能用。</p>
<p>这篇文章讲三件事：怎么把「SSR 到什么程度」量出来、为什么那 651px 反而是设计正确的证据、以及哪些交互确实离不开 JS（说清楚，不粉饰）。</p>
<h2 id="一-怎么量-开关-js-各跑一遍"><a class="h-anchor" href="#一-怎么量-开关-js-各跑一遍">#</a>一、怎么量：开关 JS 各跑一遍</h2>
<p><code>curl</code> 只能看到服务端吐的 HTML，看不出「少了 JS 之后布局还成不成立」。要量布局，得让浏览器真的不执行脚本。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> browser = <span class="tok-k">await</span> puppeteer.<span class="tok-f">launch</span>({ executablePath: chromePath, headless: <span class="tok-s">&#39;new&#39;</span> });

<span class="tok-k">for</span> (<span class="tok-k">const</span> jsEnabled <span class="tok-k">of</span> [<span class="tok-k">false</span>, <span class="tok-k">true</span>]) {
  <span class="tok-k">const</span> page = <span class="tok-k">await</span> browser.<span class="tok-f">newPage</span>();
  <span class="tok-k">await</span> page.<span class="tok-f">setJavaScriptEnabled</span>(jsEnabled);      <span class="tok-c">// 关键这一行</span>
  <span class="tok-k">await</span> page.<span class="tok-f">setViewport</span>({ width: <span class="tok-n">1440</span>, height: <span class="tok-n">900</span> });
  <span class="tok-k">await</span> page.<span class="tok-f">goto</span>(url, { waitUntil: <span class="tok-s">&#39;domcontentloaded&#39;</span> });
  <span class="tok-k">await</span> <span class="tok-k">new</span> <span class="tok-f">Promise</span>((r) =&gt; <span class="tok-f">setTimeout</span>(r, jsEnabled ? <span class="tok-n">1200</span> : <span class="tok-n">200</span>));
  <span class="tok-k">const</span> m = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>(() =&gt; ({
    scroll: document.documentElement.scrollHeight,
    hero: !!document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .hero&#39;</span>),
    cards: document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;.post-card&#39;</span>).length,
    side: document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;.home-side&#39;</span>)?.<span class="tok-f">getBoundingClientRect</span>().height,
  }));
  console.<span class="tok-f">log</span>(jsEnabled ? <span class="tok-s">&#39;ON &#39;</span> : <span class="tok-s">&#39;OFF&#39;</span>, m);
}</code></pre></div>
<p>两个细节：</p>
<p><strong><code>setJavaScriptEnabled(false)</code> 要设在 <code>goto</code> 之前。</strong> 设在之后只影响后续的执行，不会撤掉已经跑过的脚本——页面里的横幅、卡片早就由 JS 补完了，你测的是「JS 跑完之后又禁掉」。</p>
<p><strong>等待时间要分档。</strong> JS 开着时等 1.2 秒（让懒加载和布局稳定），关着时等 0.2 秒就够——没有脚本要跑。两边等一样长会让 OFF 那组白等，但更重要的是<strong>别让 ON 那组等太少</strong>：量高度时如果图还没加载，<code>aspect-ratio</code> 没撑开，高度是塌的。</p>
<h2 id="二-1440-下几乎没有差别-说明什么"><a class="h-anchor" href="#二-1440-下几乎没有差别-说明什么">#</a>二、1440 下几乎没有差别，说明什么</h2>
<div class="table-wrap"><table><thead><tr><th>元素</th><th>JS 关</th><th>JS 开</th></tr></thead><tbody><tr><td>首页横幅</td><td>1236×310</td><td>1236×310</td></tr><tr><td>首页卡片</td><td>452×450，10 张</td><td>452×450，10 张</td></tr><tr><td>侧栏</td><td>300×662</td><td>300×662</td></tr><tr><td>文章正文卡</td><td>1316×10410</td><td>1316×10495</td></tr><tr><td>目录</td><td>232×9647</td><td>232×9650</td></tr><tr><td>右栏</td><td>300×519</td><td>300×519</td></tr><tr><td>评论区</td><td>660×637</td><td>660×719</td></tr></tbody></table></div>
<p>唯一有变化的是评论区（637 → 719）和紧随其后的 <code>.post-tail</code>（663 → 745），都是 +82px。</p>
<p>这 82px 是 JS 补的一行东西——评论表单里动态插入的那部分（字数提示 / 验证码容器）。它不影响可读性，只是「多一个提示条」。所以文章页总高差 85px，占比 0.8%。</p>
<p>这张表证明的是：<strong>布局不是靠 JS 撑起来的。</strong> 网格、断点、目录的 sticky、右栏的两格排布、评论区的独立白卡，全部由 CSS 决定，而 CSS 作用在服务端吐出来的那份 DOM 上。</p>
<p>反过来说，如果这张表里目录宽度是 0、或者右栏消失，那就说明这些结构是 JS 生的——那样关掉 JS 时页面会从「有目录的两栏」塌成「一栏纯文本」。这个站没有塌。</p>
<h2 id="三-390-那-651px-降级方向选对了的证据"><a class="h-anchor" href="#三-390-那-651px-降级方向选对了的证据">#</a>三、390 那 651px：降级方向选对了的证据</h2>
<p>手机视口下差别很大：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>JS 关</th><th>JS 开</th></tr></thead><tbody><tr><td><code>details[open]</code></td><td><code>true</code></td><td><code>false</code></td></tr><tr><td>侧栏高度</td><td>710px</td><td>60px</td></tr><tr><td>页面总高</td><td>3,162px</td><td>2,511px</td></tr></tbody></table></div>
<p>差 651px。</p>
<p>看到这个数第一反应是「关 JS 之后手机变得很长」。但方向要看清楚：<strong>JS 关掉时是「展开」，JS 开着时是「收起」。</strong></p>
<p>模板里写的是 <code>&lt;details open&gt;</code>，脚本在窄屏把 <code>open</code> 摘掉。所以：</p>
<ul><li>脚本跑起来 → 手机收起（60px），桌面展开</li><li>脚本没跑起来 → 退回模板原样（展开），手机和桌面都展开</li></ul>
<p>这两种结果里，第二种是「多滚 651px」，第一种的失效版本会是「内容消失」。选前者。</p>
<p>这条选择的判据不是「哪个更好看」，是「<strong>脚本失效时最坏的结果是哪一个</strong>」。内容不见是内容问题，多滚两屏是可用性问题。</p>
<h2 id="四-服务端到底吐了什么"><a class="h-anchor" href="#四-服务端到底吐了什么">#</a>四、服务端到底吐了什么</h2>
<p><code>curl</code> 一份文章页 HTML（71,829 字节），数关键词出现次数：</p>
<div class="table-wrap"><table><thead><tr><th>结构</th><th>次数</th><th>说明</th></tr></thead><tbody><tr><td><code>toc</code></td><td>52</td><td>目录的容器、每个条目、锚点全在</td></tr><tr><td><code>post-side</code></td><td>1</td><td>右侧栏容器（系列 / 相关 / 上下篇）</td></tr><tr><td><code>post-tail</code></td><td>1</td><td>评论区所在的独立白卡</td></tr><tr><td><code>comment</code></td><td>20</td><td>评论列表 + 表单</td></tr><tr><td><code>readbar</code></td><td>3</td><td>阅读进度条的容器与按钮</td></tr><tr><td><code>lightbox</code></td><td><strong>0</strong></td><td>灯箱是 JS 建的</td></tr></tbody></table></div>
<p>首页 HTML 里：<code>hero</code> 23 处、<code>card-cover</code> 11 处、<code>side-fold</code> 5 处、<code>&lt;details&gt;</code> 2 个。</p>
<p>数「出现次数」这件事本身有陷阱：<code>toc</code> 52 次不代表 52 个目录条目，它连类名、<code>id</code>、<code>aria</code> 引用一起算进去了。所以这张表只能用来判断「在不在」，不能用来判断「有几个」。真要数条目，得用 DOM 查询。</p>
<p>还有一个更隐蔽的：<strong>内联脚本里的模板字符串也会被数进去。</strong> 做完评论分页那天，我 <code>curl</code> 线上文章页 <code>grep &#39;&lt;nav class=&quot;cmt-pager&quot;&#39;</code>，有结果，于是以为分页控件渲染出来了——实际那篇文章只有 3 条评论，<code>#cmt-pager</code> 是空的。命中的是 <code>&lt;script&gt;</code> 里 <code>cmtPagerHtml()</code> 函数返回的那个模板字符串。同一份 HTML 里，真输出和「将来可能输出的源码」长得一模一样，<code>grep -c</code> 分不出来。判据必须限定在容器里（<code>#cmt-pager</code> 的内部），或者直接上 DOM。</p>
<p><code>comment</code> 那一行尤其不能当判据：它随评论条数线性变化。评论分页做出来之后，服务端还多吐了 <code>id=&quot;cmt-pager&quot;</code> 与 <code>data-per=&quot;8&quot;</code>（每页条数），而 <code>&lt;nav class=&quot;cmt-pager&quot;&gt;</code> 只在超过一页时才出现——所以「有没有分页容器」查得到，「有没有分页控件」得看条数。</p>
<p><code>lightbox</code> 是 0，这点很重要：灯箱的遮罩、按钮、关闭逻辑全部由 JS 生成，服务端一点都不吐。这样做的理由是<strong>不用灯箱的人不该付这份字节</strong>（约 3 KB 的 HTML + 1 KB 的 CSS）。代价是关掉 JS 之后点图片没有任何反应——图片还是那张图，只是不放大。</p>
<h2 id="五-js-到底负责哪几件"><a class="h-anchor" href="#五-js-到底负责哪几件">#</a>五、JS 到底负责哪几件</h2>
<div class="table-wrap"><table><thead><tr><th>功能</th><th>关掉 JS 之后</th><th>为什么放在客户端</th></tr></thead><tbody><tr><td>侧栏折叠</td><td>一直展开</td><td>需要响应视口变化；CSS 关不掉 <code>&lt;details&gt;</code></td></tr><tr><td>图片灯箱</td><td>点图无反应</td><td>只有一部分人要；不给所有人付字节</td></tr><tr><td>主题切换</td><td>停在服务端给的默认主题</td><td>偏好存在 localStorage；服务端不按 cookie 出页面（会破坏共享缓存）</td></tr><tr><td>即时搜索</td><td>输入时不筛，回车走 <code>GET /?q=</code></td><td>边打边筛必须实时打接口；表单只是兜底路径</td></tr><tr><td>评论翻页</td><td><code>?cpage=N</code> 整页导航</td><td>首屏之外本来就要多一页数据，链接比脚本便宜</td></tr></tbody></table></div>
<p>共同点：<strong>它们都是「交互」，不是「内容」。</strong> 交互失效时，内容仍然完整——搜索失效你还能翻归档，评论翻页失效你还能看第一页。</p>
<p>反过来说，有一条线必须守住：<strong>任何「内容」都不许只在 JS 里生成。</strong> 首页横幅是这条线上最典型的案例——列表非空时，<code>index.html</code> 的 <code>load()</code> 不会执行（服务端已经把列表塞进去了），所以横幅必须在服务端注入。这一点踩过：一度以为客户端填充会跑，结果首页横幅在部分入口下是空的。</p>
<p>判断方法很简单：<strong>对每个「看起来像组件」的块，问一句「关掉 JS 它还在不在」。</strong> 不在，就得决定它算内容还是交互。</p>
<h3 id="主题为什么不能进-cookie"><a class="h-anchor" href="#主题为什么不能进-cookie">#</a>主题为什么不能进 cookie</h3>
<p>主题偏好存在 <code>localStorage</code>，服务端不读它，页面永远按 <code>SITE_THEME</code> 出默认主题，再由一段内联在 <code>&lt;head&gt;</code> 里的脚本在 CSS 到手之前改写 <code>data-theme</code>。</p>
<p>如果改成「服务端按 cookie 出不同 HTML」，就要加 <code>Vary: Cookie</code> 或 <code>no-store</code>——边缘缓存直接失效，匿名访客和爬虫共享的 <code>s-maxage=300</code> 也就没了。而首帧准确度并不会更好：那段内联脚本在 CSS 之前就执行了。</p>
<p>这是「为了一个视觉偏好，牺牲整站缓存资格」的典型取舍，答案是不换。</p>
<h2 id="六-这套结构是怎么保证不腐化的"><a class="h-anchor" href="#六-这套结构是怎么保证不腐化的">#</a>六、这套结构是怎么保证不腐化的</h2>
<p>「SSR 全量」不是一次性决定，是一次次改动里守住的。守的方式是断言，而不是自觉。</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th></tr></thead><tbody><tr><td>静态页的 <code>&lt;!--THEMEBOOT--&gt;</code> 都被替换</td><td>主题注入没漏页</td></tr><tr><td>首页列表在 SSR 里就有（不被客户端覆盖）</td><td>横幅/卡片不依赖 <code>load()</code></td></tr><tr><td>文章页目录条目数 = 正文 h2/h3 数</td><td>目录不是 JS 生的</td></tr><tr><td>评论 SSR 首屏有条目</td><td>评论区不是空壳</td></tr><tr><td>评论每页条数（服务端 / 客户端）</td><td>两处切片口径一致，重绘不会把整本铺开</td></tr><tr><td><code>@media print</code> 段数量</td><td>打印样式没被折叠逻辑污染</td></tr></tbody></table></div>
<p>第三条最容易腐化：目录如果是 JS 扫标题生成的，h2 改了目录不会跟着变；SSR 生成的话，两者天然同源。断言的做法是数两份——正文里的标题数、目录里的链接数——必须相等。</p>
<p>还有一条隐含约束：<strong>服务端吐的 HTML 里不许有「等 JS 来填」的空容器。</strong> 一旦有了，它就会在某次改动里变成永久空容器，而你的浏览器开着 JS 永远看不到。</p>
<h2 id="七-后来补上的两件"><a class="h-anchor" href="#七-后来补上的两件">#</a>七、后来补上的两件</h2>
<p>上一版这一节写着三件「没做到」。其中两件现在做完了，第三件是刻意的取舍。</p>
<h3 id="评论翻页"><a class="h-anchor" href="#评论翻页">#</a>评论翻页</h3>
<p>原来首屏把全部评论一次吐出来，一条都不留。评论少的时候看不出问题，评论多了就是「第 9 条以后要滚很久」，而「加载更多」这个按钮其实从来没有实现过——客户端只有一个「展开全文」（长评论折叠），两者名字很像，功能完全不同。</p>
<p>现在服务端按<strong>根评论</strong>分页，每页 8 条：</p>
<div class="table-wrap"><table><thead><tr><th>请求</th><th>顶层评论</th><th>页码</th><th>上一页</th><th>下一页</th></tr></thead><tbody><tr><td><code>/p/xxx</code></td><td>8</td><td>第 1 / 2 页</td><td>禁用态</td><td><code>?cpage=2#comments</code></td></tr><tr><td><code>?cpage=2</code></td><td>5</td><td>第 2 / 2 页</td><td><code>?cpage=1#comments</code></td><td>禁用态</td></tr><tr><td><code>?cpage=99</code></td><td>5</td><td>第 2 / 2 页</td><td>同上</td><td>禁用态</td></tr></tbody></table></div>
<p>四个设计点，每个都有代价考虑：</p>
<p><strong>只切根评论，回复跟着父走。</strong> 一条根评论带十个回复，按总条数切会把它拦腰截断——第一页最后一条是「回复」，父评论在上一页。按根分页时，8 条根评论加它们的全部回复算一页。</p>
<p><strong>链接是真 <code>&lt;a href&gt;</code>。</strong> 无 JS 点「下一页」就是整页导航到 <code>?cpage=2#comments</code>，落在评论区顶部。不需要 <code>onclick</code>，也不需要 history API。</p>
<p><strong>页码越界夹到末页，不 404。</strong> <code>?cpage=99</code> 渲染第 2 页（200），而不是错误页——分页参数是用户能随手改的东西，把它当攻击面去 404 只会让爬虫和读者都撞墙。</p>
<p><strong>客户端重拉之后按同一页切。</strong> 发完评论会重新请求 <code>/api/comments</code>，如果那一处不切片，整本评论会一次性铺开、分页控件消失。两边各有一个 <code>CMT_PER = 8</code>，一条等值断言锁着（客户端 5 条、服务端 8 条会被判红）。</p>
<p>发完评论还有一个细节：<strong>跳到末页</strong>。新评论永远在最后，停在原来的页面上，作者会以为发丢了。</p>
<h3 id="搜索"><a class="h-anchor" href="#搜索">#</a>搜索</h3>
<p>原来那个搜索框根本不是表单——一个裸 <code>&lt;input&gt;</code>，回车没有任何默认行为。唯一能出结果的是客户端那只 320ms 防抖的接口，所以脚本被拦时，读者敲完字，唯一的变化是光标闪了两下。</p>
<p>现在它是 <code>&lt;form action=&quot;/&quot; method=&quot;get&quot; role=&quot;search&quot;&gt;</code>，服务端 <code>/?q=</code> 直接出结果：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td>无 JS 回车</td><td>无反应</td><td><code>GET /?q=dns</code></td></tr><tr><td>结果列表</td><td>骨架屏</td><td>3 张卡片（本机库实测）</td></tr><tr><td>页面标题</td><td>「写字的地方」</td><td>「搜索：dns · Exia Blog」</td></tr><tr><td>H1</td><td>「写字的地方」</td><td>「搜索：dns」</td></tr><tr><td>输入框</td><td>空</td><td>回填 <code>dns</code></td></tr><tr><td>有 JS 回车</td><td>走接口，地址栏不变</td><td>走接口，地址栏也换成 <code>?q=dns</code></td></tr></tbody></table></div>
<p>真正的障碍不是模板，是 <code>listParams()</code> 里一句 <code>if (url.searchParams.get(&#39;q&#39;)) return null</code>：搜索页被整个踢给客户端，服务端连列表都不渲染。删掉这一句，搜索页和标签页、栏目页走同一条 <code>listPosts()</code>，结果、分页、空态全都免费拿到。</p>
<p>翻页链接也带住了搜索词：<code>/?q=dns&amp;page=2</code>，不是 <code>/?q=dns?page=2</code>——拼接点只有 <code>pagerHtml()</code> 一处。</p>
<p>两个 SEO 约束没动：<code>?q=</code> 仍然 <code>noindex,follow</code>，canonical 指向 <code>/</code>。搜索词是任意字符串，进索引等于给爬虫开一个无限页面生成器；但结果里的文章链接值得被发现，所以保留 follow。</p>
<p><code>?cpage=</code> 与 <code>?q=</code> 都带 query，按站里既有规则不进边缘缓存（<code>no-store</code>）。翻页和搜索每次回源——访问量本来就低，换「发布后列表还是旧的」这种 bug 不值。</p>
<h3 id="剩下的取舍"><a class="h-anchor" href="#剩下的取舍">#</a>剩下的取舍</h3>
<p>主题切换在无 JS 时只能拿到默认主题。这一条不改，理由见第五节：为了一个视觉偏好牺牲整站缓存资格不值得。</p>
<p>灯箱也没做降级。图片还是那张图，只是点不开——把 <code>&lt;a href&gt;</code> 指向原图会让所有人多一次点击跳转，而放大这件事本来就是增强。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="table-wrap"><table><thead><tr><th>要验的事</th><th>怎么做</th><th>期望</th></tr></thead><tbody><tr><td>关 JS 后内容还在</td><td>DevTools → Settings → Debugger → Disable JavaScript，刷新</td><td>正文 / 目录 / 评论都在</td></tr><tr><td>页面高度差</td><td>用第一节那段脚本，1440 视口跑两遍</td><td>首页与归档差 0，文章页差 &lt; 100px</td></tr><tr><td>折叠的降级方向</td><td>390 视口 + 禁用 JS，读 <code>details</code> 的 <code>open</code></td><td><code>true</code>（展开），不是 <code>false</code></td></tr><tr><td>灯箱确实是 JS 建的</td><td><code>curl</code> 页面后 <code>grep -c lightbox</code></td><td>0</td></tr><tr><td>目录不是 JS 生的</td><td><code>curl</code> 页面后数 <code>class=&quot;toc&quot;</code> 里的 <code>&lt;a&gt;</code>，与正文标题数对比</td><td>相等</td></tr><tr><td>首页横幅在 SSR 里</td><td><code>curl</code> 首页后 <code>grep -c &#39;class=&quot;hero&quot;&#39;</code></td><td>≥ 1</td></tr><tr><td>主题注入没漏页</td><td><code>curl</code> 任意页后 <code>grep -c &#39;&lt;!--THEMEBOOT--&gt;&#39;</code></td><td>0（占位都被替换了）</td></tr><tr><td>无 JS 能用搜索</td><td>禁用 JS，在首页输入框敲词回车</td><td>地址栏变 <code>/?q=词</code>，列表被筛过</td></tr><tr><td>无 JS 能翻评论</td><td>禁用 JS，文章页点「下一页」</td><td>整页导航到 <code>?cpage=2#comments</code>，页码变 2 页</td></tr></tbody></table></div>', cover_body = '',
                 summary = '用 `setJavaScriptEnabled(false)` 各跑一遍：1440 下首页与归档页面高度差 0，文章页差 85px。390 下差 651px，但那是侧栏折叠退回展开态 —— 内容一个字不少，降级方向选对了。文章页 SSR 里目录 52 处、右栏、评论全在，灯箱 0 处。补上的两件：评论按根评论分页（`?cpage=N` 真链接，回复不跨页），搜索走 `GET /?q=` 服务端结果页（`listParams` 里那句 `return null` 才是真正的拦路虎）。', category = 'site',
                 published_at = '2027-03-20 01:00:00', updated_at = datetime('now')
  WHERE slug = 'nojs-degradation';

INSERT INTO tags (name) VALUES ('ssr') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'nojs-degradation' AND t.name = 'ssr';
INSERT INTO tags (name) VALUES ('seo') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'nojs-degradation' AND t.name = 'seo';
INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'nojs-degradation' AND t.name = 'css';
-- 回补内链：13-worker-render-549-to-96.md
UPDATE posts SET content = '11-09 那天部署完，我抓到的第一条 `Server-Timing` 是 `cfWorker;dur=549`，同一个版本另一个页面是 `752`。今天同一个栏目页 `/cat/tools`，同样的探针，`84` 到 `96`。

数字没造假，但标题这句话是**不严谨**的。549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说"我只改了一件事就把 549 变成 96"，属于拿两个不同实验的结果互相背书。

所以这篇分两半：先把尺子校准，把 549 拆成"冷启动"和"排队"两块钱；再讲那件唯一改对的事——它省下的正好是 96ms，而不是 450ms。

先说结论：

| 阶段 | /cat/tools 的 Worker 执行时间 | 这块是谁的钱 |
|---|---|---|
| 11-09 部署后第一发（冷 isolate + 串行查询） | 549ms | 冷启动 ~370 + 排队 ~96 + 渲染十几毫秒 |
| 同版本，预热之后（串行查询） | 180ms | 全是排队 |
| 改动之后（并发查询） | 84ms | 1 次往返 + 5ms CPU |

真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉。

## 一、先校准尺子：`cfWorker` 是好尺子，但不是一直有

`Server-Timing: cfWorker;dur=549` 这个头不是我们写的，是 Cloudflare 加的，意思是"这一发请求在 Worker 里待了 549 毫秒"。它最接近"渲染耗时"这个概念，所以当时我拿它做记录。

问题是它现在在线上抓不到了：

```bash
curl -s -o /dev/null -D - "https://exia.de5.net/cat/tools?x=$RANDOM" | grep -i server-timing
# 没有输出
```

今天同一台 Worker、同一个 URL，这个头不见了。可能是平台侧策略变了，也可能是压缩/缓存路径上被吃掉了。不管原因是什么，结论是：**别把一次性的观察当成长期监控**。你三个月后想复现，得有个不依赖平台施舍的尺子。

这篇里所有数字都用另外两种尺子量，都能自己跑：

**尺子 A：TTFB 减静态资源地板。** TTFB 里混着网络往返，直接比会掺水。先量一个静态文件的 TTFB（它由边缘直接吐，不含 Worker 逻辑），这一段就是"网络+边缘"的地板，减掉之后剩下的才是 Worker 的时间。

```bash
# 地板：静态资源，边缘直接返回
curl -s -o /dev/null -w "%{time_starttransfer}\n" "https://exia.de5.net/style.css?f=$RANDOM"
# 待测页面，带随机参数强制绕过缓存
curl -s -o /dev/null -w "%{time_starttransfer}\n" "https://exia.de5.net/cat/tools?x=$RANDOM"
```

**尺子 B：`wrangler tail` 的 `wallTime` / `cpuTime`。** 这是 Worker 自己报的账，比任何外部探针都准，而且能把"耗时"和"算力"分开：

```bash
npx wrangler tail --format json
# 每个事件里带 wallTime（墙钟）和 cpuTime（CPU 毫秒）
```

第一次看到这两个数并排出现时，我盯着看了一会儿：

```
/cat/tools   wallTime 84   cpuTime 5
```

一个页面渲染花了 84 毫秒，其中 CPU 只占 5 毫秒。**94% 的时间在等。** 等什么？等数据库。

这不是 Workers 的问题，是任何"请求-响应"式数据库都有的账：你的代码没事干，它只是在等对面把结果送回来。

## 二、一页 HTML 到底要几次数据库往返

在改成并发之前，`/cat/tools` 这一页在 `injectTheme` 里的取数是这样的（这是改动前的代码，我后来把它原样部署成一个独立 Worker 来做对照，见第四节）：

```js
// 改动前：一个 await 接一个 await
const s = await getSite(env);
body = fillSeo(body, s, url);
// ...
const { body: listed, list } = await renderList(env, body, url); // 里面还有三次
body = await renderCats(env, listed);                            // 里面还有两次
```

拆开数一下往返次数：

| 顺序 | 查询 | 干什么 |
|---|---|---|
| 1 | `getSite()` | 读 `settings` 表拿站名、主题、头像 |
| 2 | `SELECT COUNT(*)` | 算这个栏目一共几篇（分页要用） |
| 3 | 主查询 `SELECT p.*, ...` | 取当页 10 篇 |
| 4 | `attachTags()` | 把这 10 篇的标签一次性捞回来 |
| 5 | `catCounts()` | 四个栏目各几篇 |

五次往返，一次接一次。假设单程 30ms，这一页光"等"就是 150ms 起步。

而 `renderCats()` 里还有第六次（标签云），只有 `/categories` 页才走。首页更惨，多了 `pickPosts()` 那一次，五次。

关键在于：**这五次之间没有任何依赖。** count 不需要 post 列表，标签不需要栏目计数，站点设置更不需要等任何东西。它们只是被写在了五个连续的 `await` 后面，于是排队了。

## 三、改法：把"互不依赖"变成"同时发出"

改动就一处，`injectTheme` 的取数部分：

```js
/* 这一页要的三份数据互不依赖：站点设置、文章列表、栏目/标签计数。
   以前是一个 await 接一个，线上冷启动 cfWorker 跑到 500ms+ 大部分耗在这串行上。
   现在先全部发出去，最慢的那条决定总时长。 */
const siteP = getSite(env);
const catsP = body.includes(''<!--CATS-->'') ? catCounts(env) : Promise.resolve(new Map());
const tagsP = body.includes(''<!--TAGS-->'') ? tagsData(env.DB).catch(() => []) : Promise.resolve(null);
// 列表只依赖模板和 URL，不依赖站点设置，所以这里就能先发车
const listP = listQuery(env, url);

const [s, counts, tags] = await Promise.all([siteP, catsP, tagsP]);
```

注意这里是"先拿到 Promise，再在需要的地方 await"，不是 `await Promise.all([...])` 一把梭。区别在于：`s` 要用来拼 `<head>`，`listP` 的结果要等模板替换完才用得上。先把请求发出去，等真需要数据时再 await，中间那段拼字符串的时间就被利用起来了。

`listPosts` 内部还有一层同样的排队：

```js
/* COUNT 和主查询互不依赖，一起发出去。
   以前是先 await COUNT 再 await 列表，冷启动时两个往返叠加，
   等于把 D1 的延迟翻了一倍。 */
const [{ results }, totalRow] = await Promise.all([
  db.prepare(`SELECT p.*, ${AUTHOR_COLS}, ${TAG_AGG}, ... LIMIT ? OFFSET ?`).bind(...args, size, offset).all(),
  db.prepare(`SELECT COUNT(*) AS c FROM posts p WHERE ${whereSql}`).bind(...args).first(),
]);
```

### 这里踩了一个不那么显然的坑

第一版我是直接把 `renderList` 整个塞进 `Promise.all` 的，结果页面渲染出来"上半部分正常，列表区一片空白"。原因不是查询失败，而是**顺序**：

`injectTheme` 是一串字符串替换：先换 `<!--THEME-->`、再换 `site-header`、再换 `<!--LIST-->`。如果 `renderList` 在替换还没发生的时候就把 `body` 复制走，它拿到的是一份半成品，返回时又把前面已经替换好的内容整个盖回去。

所以改成了两半：

- `listQuery(env, url)`：只查数据库，不碰 HTML，所以能和别人一起并发；
- `applyList(body, res)`：纯字符串替换，必须等前面的替换全部做完再跑。

**并发改造的真实难点不是 `Promise.all` 怎么写，是"哪一段是纯取数、哪一段必须按顺序"。** 把有副作用的字符串处理也塞进去，就会出现"能跑但内容是旧的"这种最难查的 bug。

### 标签那一次不是并发，是"少一次"

标签原本是第二次往返：先查 10 篇文章，再用 `post_id IN (?,?,...)` 捞标签。这次直接内联进主查询：

```js
/* 标签用相关子查询一次带出，替代「先查 posts 再 attachTags」的第二次往返。
   char(31) 是 US（unit separator），标签名里不可能出现，拿来当分隔符比逗号安全 —— 标签本身允许逗号。 */
const TAG_AGG = `(SELECT GROUP_CONCAT(t.name, char(31)) FROM post_tags pt JOIN tags t ON t.id = pt.tag_id WHERE pt.post_id = p.id) AS tag_str`;
const splitTagStr = (s) => (s ? String(s).split(''\u001f'').filter(Boolean) : []);
```

这一条和 `Promise.all` 是两种不同性质的动作，很容易混为一谈：

- `Promise.all`：往返次数不变，但把等待叠在一起了，省的是**时间**；
- 内联子查询：往返次数少了一次，省的是**次数**（顺带也省时间）。

真到了瓶颈，省次数比省时间更值钱——因为次数有天花板。这一点第六节会说。

### 并发不是免费的：每条都要能自己兜住

`Promise.all` 有个特性：任何一条 reject，整体立刻 reject。首页五条查询里只要有一条 SQL 挂了，整个页面 500。所以每条都单独兜：

```js
const tagsP = body.includes(''<!--TAGS-->'') ? tagsData(env.DB).catch(() => []) : Promise.resolve(null);
```

`catCounts` 里有 `try/catch` 返回空 Map，`listQuery` 里有 `try/catch` 返回 `data: null`（然后渲染骨架），`getSite` 里有 `try/catch` 回退到环境变量。**并发写法把"一个查询失败"从"一个区块空白"升级成了"整页白屏"**，兜底必须补在这之前。

## 四、A/B 怎么做的：把旧代码部署成另一个 Worker

只对比"改之前记得的数字"和"改之后现在的数字"是没有说服力的——中间还隔着 3 天、一次 CF 侧变更、几十次部署。

所以做了个真对照：

1. `git worktree add /tmp/blog-old 8e29df2`，检出并发改造的**父提交**；
2. 复制一份 `wrangler.jsonc`，只把 `name` 改成 `exia-blog-perf-old`，去掉 `triggers`（别让两个 Worker 都去跑友链巡检）；
3. `wrangler deploy -c wrangler.perfold.jsonc` —— 独立 Worker，绑同一个 D1、同一份静态资源，**线上流量一点不受影响**；
4. 两个终端同时 `wrangler tail --format json`，然后**交替**发请求：先打旧版一次，再打新版一次，循环 10 轮。

交替发是为了抵消时间漂移（CF 边缘的负载、我这条线路的抖动，都会随时间变）。10 轮下来取中位数：

| 页面 | 串行（旧） | 并发（新） | 差 |
|---|---|---|---|
| `/cat/tools` | 180ms | **84ms** | −96 |
| `/tag/cloudflare` | 207ms | **148ms** | −59 |
| `/archive` | 175ms | 170ms | −5 |
| `/p/comment-anti-spam` | 115ms | 117ms | ±0 |

同一轮里 CPU 时间是：旧版 5、5、6、7ms，新版 5、6、7、9ms。**两版一样。**

这就是这次改动最干净的一句总结：

> 并发没有让任何一行代码变快，CPU 一毫秒都没省。省下来的 96ms，是三次往返的等待被叠到了一起。

TTFB 那边（21 次采样取中位数，减去静态地板）也对得上：

| 页面 | 串行 | 并发 | 差 |
|---|---|---|---|
| 首页 | 200ms（272 − 72） | 80ms（149 − 69） | −120 |
| `/cat/tools` | 168ms（240 − 72） | 66ms（135 − 69） | −102 |
| `/archive` | 189ms | 157ms | −32 |
| 文章页 | 128ms | 111ms | −17 |

首页省得最多（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。

## 五、为什么省下的不是"SQL 时间"

这里有个反直觉的点，值得单独说：**并发查询并不会让 D1 查得更快。**

D1 的文档写得很直白：

> Each individual D1 database is inherently single-threaded, and processes queries one at a time.

单个库是单线程的，查询是一条一条处理的。你并发发五条过去，它们还是排队执行，只是队伍在**对面**排，不在你这边排。

那省下来的 96ms 是什么？是**每条查询的固定开销**——建请求、走网络、序列化结果、回来。这部分是纯等待，跟数据库在不在忙没关系。

所以可以反推单次往返的成本：96ms ÷ 3 次 ≈ **32ms**。再用一个只发一次往返的接口验证：

```bash
curl -s -o /dev/null -w "%{time_starttransfer}\n" "https://exia.de5.net/api/posts?page=1&size=1&z=$RANDOM"
```

`/api/posts` 里是两条并发查询（列表 + COUNT）+ 一点点 JSON 序列化：

```
/api/posts   wallTime 51   cpuTime 2
```

51ms 里 CPU 占 2ms，剩下 49ms 就是"一次往返 + 出结果"。和反推的 32ms 一个量级（这个接口结果集更小、但含 TLS 之后的额外开销），对得上。

**推论：并发数不是越多越好。** D1 每个 Worker 调用最多同时开 6 条连接，超过就排到下一批。把 20 条查询塞进 `Promise.all`，第 7 条开始照样等，只是你看不见。真要压次数，该用的是 `db.batch()`——多条语句一次请求，把"每次请求的固定开销"付一遍。

我们这个站点的量级（一页 5 次往返、16 篇文章）还犯不上上 batch，但知道这条线在哪，比"能并发就并发"有用。

## 六、两个页面纹丝不动，这才是最有信息量的部分

看第四节的表：`/archive` 只省了 5ms，文章页 ±0。

不是并发没用，是**这两个页面压根不在那个 `Promise.all` 里**。那次提交只动了列表页那条链（`renderList` / `renderCats`），归档页和文章页的取数代码一行没改，自然一动不动。

文章页当时的顺序是这样：

```js
const post = await env.DB.prepare(`SELECT p.*, ... WHERE p.slug = ?`).bind(slug).first();      // D1 第 1 次
const tpl = await assetText(env, request, ''/post'');                                            // 模板走 ASSETS，不是 D1
const [{ results: tagRows }, { results: cmtRows }] = await Promise.all([...]);                  // D1 第 2 次，标签与评论已经并发
if (post.series) { /* 系列目录 */ }                                                            // 这篇没有系列归属，不发起
const site = await getSite(env);                                                                // 30 秒进程内缓存，多数请求不落库
```

**我一开始把这段数成了"四次数据库往返"，这是错的。** 数 `await` 不等于数往返：`series` 只有文章属于某个系列时才发，`getSite()` 有 30 秒进程内缓存。对一篇没有系列归属的文章，真实往返是 **2 次**——正文一次，标签与评论一次。

所以 115ms 不是四次排队，是：2 次 D1 往返（按 32ms/次算约 64ms）+ 一次模板读取 + 渲染与响应。

那空间在哪？在**依赖深度**。第 2 次往返之所以不能跟第 1 次合并，是因为要先拿到 `post.id` 才能去查 `post_tags` 和 `comments`。

把关联条件从 id 换成 slug，这几条查询就不再互相等待：

```js
const [post, tagRes, cmtRes, seriesRes, site, tpl] = await Promise.all([
  env.DB.prepare(`... FROM posts p LEFT JOIN users u ON u.id = p.author_id WHERE p.slug = ?`).bind(slug).first(),
  env.DB.prepare(`... JOIN posts p ON p.id = pt.post_id WHERE p.slug = ?`).bind(slug).all(),
  env.DB.prepare(`... JOIN posts p ON p.id = c.post_id WHERE p.slug = ?`).bind(slug).all(),
  env.DB.prepare(`... WHERE series = (SELECT series FROM posts WHERE slug = ?)`).bind(slug).all(),
  getSite(env),
  assetText(env, request, ''/post''),
]);
```

同一 URL、同样绕开缓存、各取中位：**127ms → 86ms**（p10 79、p90 89）。

这里有个能复用的判断：**并发的单位不是"查询"，是"依赖链"**。同样是这四条 SQL，只把绑定参数的来源从 `post.id` 换成 `slug`，串行就变并行，代码行数几乎没变。

归档页更值得说。它只有两次往返，但照样 170ms，因为第一次查询本身重：

```js
// src/api.js
`SELECT p.*, ${AUTHOR_COLS}, (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count
 FROM posts p ${AUTHOR_JOIN} WHERE ... LIMIT 2000`
```

`p.*` 把正文一起查出来了。这个站当时 14 篇公开文章，正文合计 **79KB**（最长一篇 12KB）。归档页要渲染的只是 14 个标题，却把 79KB 正文全搬了一遍，然后 `attachTags()` 再补一次往返。

改成只取需要的列，阅读时长用 SQL 现算（口径必须和 `readingTime()` 一致，否则归档显示 26 分钟、文章页显示 24 分钟）：

```sql
SELECT p.id, p.slug, p.title, p.summary, p.cover, p.category, p.published_at, p.created_at,
       length(replace(replace(replace(replace(COALESCE(p.content,''''), char(32), ''''), char(10), ''''), char(13), ''''), char(9), '''')) AS content_len
FROM posts p ...
```

实测 **175ms → 159ms**。省得不算多，因为它本来就只有两次往返，减掉的是一次查询里的传输量而不是一次排队。

两条结论：

1. **并发的收益 = 被并发的次数 × 单次往返成本。** 没有 await 可叠的页面，改多少 `Promise.all` 都是 0。
2. **单条慢查询不会因为并发变快。** 归档页 170ms 里能靠并发省的只有一次，剩下的大头是搬了 79KB 不该搬的数据，只能改 SQL。

上面这两处都是后来真做了才有的数字。写第六节初稿时我按"数 await"预估过一个"115ms → 约 70ms"，实际做出来是 86ms——**预估方向对，幅度偏乐观**，因为省掉的那次往返只有 32ms 上下，剩下的是渲染和响应，那部分动不了。

## 七、另一半：`s-maxage` 和 `s-maxage` 之外的那个参数

标题说"改了一件事"，其实同一个提交里还动了一组缓存参数。它和并发是两个完全不同的杠杆，得分开说：

```js
// src/cache.js
- export const EDGE_TTL = 60;
- export const EDGE_SWR = 600;
+ export const EDGE_TTL = 300;
+ export const EDGE_SWR = 86400;
```

**`s-maxage` 拦的是"多久回源一次"。** 60 秒意味着同一个 URL 每分钟最多渲染一次；300 秒意味着每五分钟一次。五个访客在五分钟内打开同一篇文章：改前渲染 5 次，改后 1 次。这不是"变快了"，是"根本没渲染"。

这也是为什么它比并发更便宜：并发把 180 降到 84，缓存把 84 降到 **4**。实测命中路径：

```
/cat/tools   wallTime 4   cpuTime 0
```

Worker 还是跑了（`caches.default` 的命中在 Worker 内部，不是 CF 边缘层），但只花了 4 毫秒——查缓存、返回、结束。CPU 0 毫秒。

**`stale-while-revalidate` 拦的是"过期那一刻的访客"。** 这两个参数经常被当成一回事，其实分工完全不同：

| 参数 | 管什么 | 过期之后 |
|---|---|---|
| `s-maxage=300` | 300 秒内直接用缓存，不回源 | 300 秒一到，缓存"过期" |
| `stale-while-revalidate=86400` | 过期后**一天内**仍然先把旧副本给访客，同时在后台刷新 | 一天之后，才轮到访客真的等一次渲染 |

原来的 `600` 意味着：一个页面只要超过 10 分钟没人访问，下一个访客就得结结实实等一次渲染（84–180ms）。而这个站的实际情况是——大部分文章一天也没几个访客。**`600` 等于对绝大多数页面从来没生效过。** 换成 `86400` 之后，哪怕这篇文昨天被读过、今天第一个访客来，拿到的也是旧副本（几毫秒），刷新在后台进行。

所以这两个数改的方向不一样：`s-maxage` 决定"省多少次渲染"，`swr` 决定"省不省掉过期那一刻的那一次等待"。

### 顺手发现的一处不一致

我们的边缘缓存其实是两层：CF 自己的 HTTP 缓存，和 Worker 里的 `caches.default`。两层的口径没对齐：

```js
export async function edgePut(url, res, ttl) {
  const headers = new Headers(res.headers);
  headers.set(''cache-control'', `public, s-maxage=${ttl}`);   // 这里把 swr 写丢了
  ...
}
```

存进 Worker 缓存的副本只有 `s-maxage`，没有 `stale-while-revalidate`。所以严格说：**`swr=86400` 只对 CF 边缘那一层生效，Worker 内的那层仍是硬 TTL，300 秒一到必须等一次渲染。**

实际影响不大（Worker 那层命中只要 4ms，回源一次也就 84ms），但两套口径不一致这件事本身是个隐患：以后调参数时，你以为改了一处，其实只改了一半。

还有一个实测出来的观察：这套 HTML 现在**只有首页会在 CF 边缘出 `CF-Cache-Status: HIT`**，`/cat/*`、`/p/*`、`/archive` 全是 `DYNAMIC`（没有这个头）。也就是说，实际在兜底的几乎全是 Worker 内那层 `caches.default`。因为这个观察，上面那处不一致就不是"影响不大"了，而是**主力那一层没有 SWR**。

改法是把两个参数都从同一组常量里传，写副本时跟出给浏览器的响应头对齐：

```js
export async function edgePut(url, res, ttl = EDGE_TTL, swr = EDGE_SWR) {
  const headers = new Headers(res.headers);
  headers.set(''cache-control'', `public, s-maxage=${ttl}, stale-while-revalidate=${swr}`);
  ...
}

export const pageCacheControl = () =>
  `public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`;
```

现在改 `EDGE_TTL` 一处，两层一起变。以前是改了一处、另一处悄悄留着旧值——这类问题不会报错，只会让你在半年后排查"为什么偶尔有一次慢请求"。

这里只对齐了两层。还有更外面的一层：浏览器拿到的 `max-age=0` 到底能不能生效，取决于 zone 上那个会把 HTML 压成 4 小时的 Browser Cache TTL。四层合起来的判断顺序和检查表，整理在[《三层缓存怎么排，才不会被 Cloudflare 改写成 4 小时》](/p/three-layer-cache)。

### 一个不要碰的参数

```js
/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */
```

缓存头和压缩是连着的。`no-transform` 看着无害（"别改我的内容"），实际会把边缘压缩一起关掉。这类参数只能实测，看文档看不出来。

## 八、验收：三条命令，别只看一个数

改性能最容易犯的错是"改完觉得快了"。给三个可复现的检查，顺序是从外到内：

```bash
# 1) 缓存有没有生效：命中时应该是 4ms 级别，且 cache-control 里有 s-maxage=300
curl -s -o /dev/null -D - "https://exia.de5.net/cat/tools" | grep -iE "cache-control|cf-cache-status"

# 2) 未命中的真实渲染成本：TTFB 减静态地板
curl -s -o /dev/null -w "page %{time_starttransfer}\n" "https://exia.de5.net/cat/tools?x=$RANDOM"
curl -s -o /dev/null -w "floor %{time_starttransfer}\n" "https://exia.de5.net/style.css?f=$RANDOM"

# 3) 内部账：wallTime 与 cpuTime 的比值
npx wrangler tail --format json
```

第 3 条最有价值。`wallTime` 高、`cpuTime` 低，说明你在等 I/O，去查往返次数；两个都高，才是代码本身重（渲染、正则、序列化）。**分不清这两件事，就会去优化错的地方**——比如给一个 CPU 只花 5ms 的页面做"减少字符串拼接"。

## 九、回头看，这次改动到底改对了什么

把数字按因果拆开：

| 从 | 到 | 原因 | 能不能靠代码复制 |
|---|---|---|---|
| 549ms | 180ms | 冷 isolate 转热（部署后第一发：建连接、站点设置缓存为空、预编译语句还没热） | 不能。这是平台行为，只能靠"别在冷启动时判断性能" |
| 180ms | 84ms | 五次串行往返 → 一次 | 能。数 `await` 的个数就行 |
| 84ms | 4ms | 缓存命中 | 能，但代价是内容更新的延迟（我们用主动清缓存补上） |

那次提交真正教会我的不是 `Promise.all` 的写法——那个谁都会——而是**怎么判断一页该有几次往返**：

1. 把这页要的数据列出来；
2. 画依赖箭头：谁的结果是谁的输入；
3. 没有箭头指向它的，全部并发；
4. 有箭头指向它的，串行，且放在越后面越好；
5. 能从 SQL 里一次带出来的，别发第二次（`GROUP_CONCAT` 那一条）。

按这个流程数，一页 HTML 的往返次数应该等于**依赖链的深度**，不是查询的条数。`/cat/tools` 的依赖深度是 1，理想值就是 1 次——现在做到了。文章页理论上也是 1（正文取到之后其余全部无关），但当时被「必须先有 id」卡成了 2；把绑定参数换成 slug 之后才真的落到 1 次，86ms。

这个流程有个前提：**只数真正会执行的往返**。`await` 摆在代码里不代表这次请求会走它——它可能在 `if` 里，可能被进程内缓存挡住。我最初数错就是因为没区分这两件事。

至于标题里那个 549 → 96：数字是真的，但它跨了两个实验。写成"我只改了一件事"会让人以为并发能省 450ms，然后照着做一遍发现只省了 90ms，最后得出"网上文章都是假的"的结论。

**一页 CPU 只花 5ms、却要 180ms 才吐出来，问题一定不在你的代码里，在你等的那几次网络里。** 先把 `await` 的个数数清楚，再谈优化。

同一年在断言上也遇到一次「两个实验混成一个结论」：原文清单被别人再去重、扫描器少算 31 条规则，两个消费者都还绿。判据不能挂在自己要检验的那步转换的产物上——那次逐层注入的记录写在[接口说成功，业务其实没通](/p/success-but-not-through)。
', html_content = '<p>11-09 那天部署完，我抓到的第一条 <code>Server-Timing</code> 是 <code>cfWorker;dur=549</code>，同一个版本另一个页面是 <code>752</code>。今天同一个栏目页 <code>/cat/tools</code>，同样的探针，<code>84</code> 到 <code>96</code>。</p>
<p>数字没造假，但标题这句话是<strong>不严谨</strong>的。549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说&quot;我只改了一件事就把 549 变成 96&quot;，属于拿两个不同实验的结果互相背书。</p>
<p>所以这篇分两半：先把尺子校准，把 549 拆成&quot;冷启动&quot;和&quot;排队&quot;两块钱；再讲那件唯一改对的事——它省下的正好是 96ms，而不是 450ms。</p>
<p>先说结论：</p>
<div class="table-wrap"><table><thead><tr><th>阶段</th><th>/cat/tools 的 Worker 执行时间</th><th>这块是谁的钱</th></tr></thead><tbody><tr><td>11-09 部署后第一发（冷 isolate + 串行查询）</td><td>549ms</td><td>冷启动 ~370 + 排队 ~96 + 渲染十几毫秒</td></tr><tr><td>同版本，预热之后（串行查询）</td><td>180ms</td><td>全是排队</td></tr><tr><td>改动之后（并发查询）</td><td>84ms</td><td>1 次往返 + 5ms CPU</td></tr></tbody></table></div>
<p>真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉。</p>
<h2 id="一-先校准尺子-cfworker-是好尺子-但不是一直有"><a class="h-anchor" href="#一-先校准尺子-cfworker-是好尺子-但不是一直有">#</a>一、先校准尺子：<code>cfWorker</code> 是好尺子，但不是一直有</h2>
<p><code>Server-Timing: cfWorker;dur=549</code> 这个头不是我们写的，是 Cloudflare 加的，意思是&quot;这一发请求在 Worker 里待了 549 毫秒&quot;。它最接近&quot;渲染耗时&quot;这个概念，所以当时我拿它做记录。</p>
<p>问题是它现在在线上抓不到了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s -o /dev/null -D - <span class="tok-s">&quot;https://exia.de5.net/cat/tools?x=$RANDOM&quot;</span> | <span class="tok-k">grep</span> -i server-timing
<span class="tok-c"># 没有输出</span></code></pre></div>
<p>今天同一台 Worker、同一个 URL，这个头不见了。可能是平台侧策略变了，也可能是压缩/缓存路径上被吃掉了。不管原因是什么，结论是：<strong>别把一次性的观察当成长期监控</strong>。你三个月后想复现，得有个不依赖平台施舍的尺子。</p>
<p>这篇里所有数字都用另外两种尺子量，都能自己跑：</p>
<p><strong>尺子 A：TTFB 减静态资源地板。</strong> TTFB 里混着网络往返，直接比会掺水。先量一个静态文件的 TTFB（它由边缘直接吐，不含 Worker 逻辑），这一段就是&quot;网络+边缘&quot;的地板，减掉之后剩下的才是 Worker 的时间。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 地板：静态资源，边缘直接返回</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;%{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/style.css?f=$RANDOM&quot;</span>
<span class="tok-c"># 待测页面，带随机参数强制绕过缓存</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;%{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/cat/tools?x=$RANDOM&quot;</span></code></pre></div>
<p><strong>尺子 B：<code>wrangler tail</code> 的 <code>wallTime</code> / <code>cpuTime</code>。</strong> 这是 Worker 自己报的账，比任何外部探针都准，而且能把&quot;耗时&quot;和&quot;算力&quot;分开：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash">npx wrangler tail --format json
<span class="tok-c"># 每个事件里带 wallTime（墙钟）和 cpuTime（CPU 毫秒）</span></code></pre></div>
<p>第一次看到这两个数并排出现时，我盯着看了一会儿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/cat/tools   wallTime 84   cpuTime 5</code></pre></div>
<p>一个页面渲染花了 84 毫秒，其中 CPU 只占 5 毫秒。<strong>94% 的时间在等。</strong> 等什么？等数据库。</p>
<p>这不是 Workers 的问题，是任何&quot;请求-响应&quot;式数据库都有的账：你的代码没事干，它只是在等对面把结果送回来。</p>
<h2 id="二-一页-html-到底要几次数据库往返"><a class="h-anchor" href="#二-一页-html-到底要几次数据库往返">#</a>二、一页 HTML 到底要几次数据库往返</h2>
<p>在改成并发之前，<code>/cat/tools</code> 这一页在 <code>injectTheme</code> 里的取数是这样的（这是改动前的代码，我后来把它原样部署成一个独立 Worker 来做对照，见第四节）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改动前：一个 await 接一个 await</span>
<span class="tok-k">const</span> s = <span class="tok-k">await</span> <span class="tok-f">getSite</span>(env);
body = <span class="tok-f">fillSeo</span>(body, s, url);
<span class="tok-c">// ...</span>
<span class="tok-k">const</span> { body: listed, list } = <span class="tok-k">await</span> <span class="tok-f">renderList</span>(env, body, url); <span class="tok-c">// 里面还有三次</span>
body = <span class="tok-k">await</span> <span class="tok-f">renderCats</span>(env, listed);                            <span class="tok-c">// 里面还有两次</span></code></pre></div>
<p>拆开数一下往返次数：</p>
<div class="table-wrap"><table><thead><tr><th>顺序</th><th>查询</th><th>干什么</th></tr></thead><tbody><tr><td>1</td><td><code>getSite()</code></td><td>读 <code>settings</code> 表拿站名、主题、头像</td></tr><tr><td>2</td><td><code>SELECT COUNT(*)</code></td><td>算这个栏目一共几篇（分页要用）</td></tr><tr><td>3</td><td>主查询 <code>SELECT p.*, ...</code></td><td>取当页 10 篇</td></tr><tr><td>4</td><td><code>attachTags()</code></td><td>把这 10 篇的标签一次性捞回来</td></tr><tr><td>5</td><td><code>catCounts()</code></td><td>四个栏目各几篇</td></tr></tbody></table></div>
<p>五次往返，一次接一次。假设单程 30ms，这一页光&quot;等&quot;就是 150ms 起步。</p>
<p>而 <code>renderCats()</code> 里还有第六次（标签云），只有 <code>/categories</code> 页才走。首页更惨，多了 <code>pickPosts()</code> 那一次，五次。</p>
<p>关键在于：<strong>这五次之间没有任何依赖。</strong> count 不需要 post 列表，标签不需要栏目计数，站点设置更不需要等任何东西。它们只是被写在了五个连续的 <code>await</code> 后面，于是排队了。</p>
<h2 id="三-改法-把-互不依赖-变成-同时发出"><a class="h-anchor" href="#三-改法-把-互不依赖-变成-同时发出">#</a>三、改法：把&quot;互不依赖&quot;变成&quot;同时发出&quot;</h2>
<p>改动就一处，<code>injectTheme</code> 的取数部分：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 这一页要的三份数据互不依赖：站点设置、文章列表、栏目/标签计数。
   以前是一个 await 接一个，线上冷启动 cfWorker 跑到 500ms+ 大部分耗在这串行上。
   现在先全部发出去，最慢的那条决定总时长。 */</span>
<span class="tok-k">const</span> siteP = <span class="tok-f">getSite</span>(env);
<span class="tok-k">const</span> catsP = body.<span class="tok-f">includes</span>(<span class="tok-s">&#39;&lt;!--CATS--&gt;&#39;</span>) ? <span class="tok-f">catCounts</span>(env) : Promise.<span class="tok-f">resolve</span>(<span class="tok-k">new</span> <span class="tok-f">Map</span>());
<span class="tok-k">const</span> tagsP = body.<span class="tok-f">includes</span>(<span class="tok-s">&#39;&lt;!--TAGS--&gt;&#39;</span>) ? <span class="tok-f">tagsData</span>(env.DB).<span class="tok-k">catch</span>(() =&gt; []) : Promise.<span class="tok-f">resolve</span>(<span class="tok-k">null</span>);
<span class="tok-c">// 列表只依赖模板和 URL，不依赖站点设置，所以这里就能先发车</span>
<span class="tok-k">const</span> listP = <span class="tok-f">listQuery</span>(env, url);

<span class="tok-k">const</span> [s, counts, tags] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([siteP, catsP, tagsP]);</code></pre></div>
<p>注意这里是&quot;先拿到 Promise，再在需要的地方 await&quot;，不是 <code>await Promise.all([...])</code> 一把梭。区别在于：<code>s</code> 要用来拼 <code>&lt;head&gt;</code>，<code>listP</code> 的结果要等模板替换完才用得上。先把请求发出去，等真需要数据时再 await，中间那段拼字符串的时间就被利用起来了。</p>
<p><code>listPosts</code> 内部还有一层同样的排队：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* COUNT 和主查询互不依赖，一起发出去。
   以前是先 await COUNT 再 await 列表，冷启动时两个往返叠加，
   等于把 D1 的延迟翻了一倍。 */</span>
<span class="tok-k">const</span> [{ results }, totalRow] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([
  db.<span class="tok-f">prepare</span>(<span class="tok-s">`SELECT p.*, ${AUTHOR_COLS}, ${TAG_AGG}, ... LIMIT ? OFFSET ?`</span>).<span class="tok-f">bind</span>(...args, size, offset).<span class="tok-f">all</span>(),
  db.<span class="tok-f">prepare</span>(<span class="tok-s">`SELECT COUNT(*) AS c FROM posts p WHERE ${whereSql}`</span>).<span class="tok-f">bind</span>(...args).<span class="tok-f">first</span>(),
]);</code></pre></div>
<h3 id="这里踩了一个不那么显然的坑"><a class="h-anchor" href="#这里踩了一个不那么显然的坑">#</a>这里踩了一个不那么显然的坑</h3>
<p>第一版我是直接把 <code>renderList</code> 整个塞进 <code>Promise.all</code> 的，结果页面渲染出来&quot;上半部分正常，列表区一片空白&quot;。原因不是查询失败，而是<strong>顺序</strong>：</p>
<p><code>injectTheme</code> 是一串字符串替换：先换 <code>&lt;!--THEME--&gt;</code>、再换 <code>site-header</code>、再换 <code>&lt;!--LIST--&gt;</code>。如果 <code>renderList</code> 在替换还没发生的时候就把 <code>body</code> 复制走，它拿到的是一份半成品，返回时又把前面已经替换好的内容整个盖回去。</p>
<p>所以改成了两半：</p>
<ul><li><code>listQuery(env, url)</code>：只查数据库，不碰 HTML，所以能和别人一起并发；</li><li><code>applyList(body, res)</code>：纯字符串替换，必须等前面的替换全部做完再跑。</li></ul>
<p><strong>并发改造的真实难点不是 <code>Promise.all</code> 怎么写，是&quot;哪一段是纯取数、哪一段必须按顺序&quot;。</strong> 把有副作用的字符串处理也塞进去，就会出现&quot;能跑但内容是旧的&quot;这种最难查的 bug。</p>
<h3 id="标签那一次不是并发-是-少一次"><a class="h-anchor" href="#标签那一次不是并发-是-少一次">#</a>标签那一次不是并发，是&quot;少一次&quot;</h3>
<p>标签原本是第二次往返：先查 10 篇文章，再用 <code>post_id IN (?,?,...)</code> 捞标签。这次直接内联进主查询：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 标签用相关子查询一次带出，替代「先查 posts 再 attachTags」的第二次往返。
   char(31) 是 US（unit separator），标签名里不可能出现，拿来当分隔符比逗号安全 —— 标签本身允许逗号。 */</span>
<span class="tok-k">const</span> TAG_AGG = <span class="tok-s">`(SELECT GROUP_CONCAT(t.name, char(31)) FROM post_tags pt JOIN tags t ON t.id = pt.tag_id WHERE pt.post_id = p.id) AS tag_str`</span>;
<span class="tok-k">const</span> splitTagStr = (s) =&gt; (s ? <span class="tok-f">String</span>(s).<span class="tok-f">split</span>(<span class="tok-s">&#39;\u001f&#39;</span>).<span class="tok-f">filter</span>(Boolean) : []);</code></pre></div>
<p>这一条和 <code>Promise.all</code> 是两种不同性质的动作，很容易混为一谈：</p>
<ul><li><code>Promise.all</code>：往返次数不变，但把等待叠在一起了，省的是<strong>时间</strong>；</li><li>内联子查询：往返次数少了一次，省的是<strong>次数</strong>（顺带也省时间）。</li></ul>
<p>真到了瓶颈，省次数比省时间更值钱——因为次数有天花板。这一点第六节会说。</p>
<h3 id="并发不是免费的-每条都要能自己兜住"><a class="h-anchor" href="#并发不是免费的-每条都要能自己兜住">#</a>并发不是免费的：每条都要能自己兜住</h3>
<p><code>Promise.all</code> 有个特性：任何一条 reject，整体立刻 reject。首页五条查询里只要有一条 SQL 挂了，整个页面 500。所以每条都单独兜：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> tagsP = body.<span class="tok-f">includes</span>(<span class="tok-s">&#39;&lt;!--TAGS--&gt;&#39;</span>) ? <span class="tok-f">tagsData</span>(env.DB).<span class="tok-k">catch</span>(() =&gt; []) : Promise.<span class="tok-f">resolve</span>(<span class="tok-k">null</span>);</code></pre></div>
<p><code>catCounts</code> 里有 <code>try/catch</code> 返回空 Map，<code>listQuery</code> 里有 <code>try/catch</code> 返回 <code>data: null</code>（然后渲染骨架），<code>getSite</code> 里有 <code>try/catch</code> 回退到环境变量。<strong>并发写法把&quot;一个查询失败&quot;从&quot;一个区块空白&quot;升级成了&quot;整页白屏&quot;</strong>，兜底必须补在这之前。</p>
<h2 id="四-a-b-怎么做的-把旧代码部署成另一个-worker"><a class="h-anchor" href="#四-a-b-怎么做的-把旧代码部署成另一个-worker">#</a>四、A/B 怎么做的：把旧代码部署成另一个 Worker</h2>
<p>只对比&quot;改之前记得的数字&quot;和&quot;改之后现在的数字&quot;是没有说服力的——中间还隔着 3 天、一次 CF 侧变更、几十次部署。</p>
<p>所以做了个真对照：</p>
<ol><li><code>git worktree add /tmp/blog-old 8e29df2</code>，检出并发改造的<strong>父提交</strong>；</li><li>复制一份 <code>wrangler.jsonc</code>，只把 <code>name</code> 改成 <code>exia-blog-perf-old</code>，去掉 <code>triggers</code>（别让两个 Worker 都去跑友链巡检）；</li><li><code>wrangler deploy -c wrangler.perfold.jsonc</code> —— 独立 Worker，绑同一个 D1、同一份静态资源，<strong>线上流量一点不受影响</strong>；</li><li>两个终端同时 <code>wrangler tail --format json</code>，然后<strong>交替</strong>发请求：先打旧版一次，再打新版一次，循环 10 轮。</li></ol>
<p>交替发是为了抵消时间漂移（CF 边缘的负载、我这条线路的抖动，都会随时间变）。10 轮下来取中位数：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行（旧）</th><th>并发（新）</th><th>差</th></tr></thead><tbody><tr><td><code>/cat/tools</code></td><td>180ms</td><td><strong>84ms</strong></td><td>−96</td></tr><tr><td><code>/tag/cloudflare</code></td><td>207ms</td><td><strong>148ms</strong></td><td>−59</td></tr><tr><td><code>/archive</code></td><td>175ms</td><td>170ms</td><td>−5</td></tr><tr><td><code>/p/comment-anti-spam</code></td><td>115ms</td><td>117ms</td><td>±0</td></tr></tbody></table></div>
<p>同一轮里 CPU 时间是：旧版 5、5、6、7ms，新版 5、6、7、9ms。<strong>两版一样。</strong></p>
<p>这就是这次改动最干净的一句总结：</p>
<blockquote><p>并发没有让任何一行代码变快，CPU 一毫秒都没省。省下来的 96ms，是三次往返的等待被叠到了一起。</p></blockquote>
<p>TTFB 那边（21 次采样取中位数，减去静态地板）也对得上：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行</th><th>并发</th><th>差</th></tr></thead><tbody><tr><td>首页</td><td>200ms（272 − 72）</td><td>80ms（149 − 69）</td><td>−120</td></tr><tr><td><code>/cat/tools</code></td><td>168ms（240 − 72）</td><td>66ms（135 − 69）</td><td>−102</td></tr><tr><td><code>/archive</code></td><td>189ms</td><td>157ms</td><td>−32</td></tr><tr><td>文章页</td><td>128ms</td><td>111ms</td><td>−17</td></tr></tbody></table></div>
<p>首页省得最多（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。</p>
<h2 id="五-为什么省下的不是-sql-时间"><a class="h-anchor" href="#五-为什么省下的不是-sql-时间">#</a>五、为什么省下的不是&quot;SQL 时间&quot;</h2>
<p>这里有个反直觉的点，值得单独说：<strong>并发查询并不会让 D1 查得更快。</strong></p>
<p>D1 的文档写得很直白：</p>
<blockquote><p>Each individual D1 database is inherently single-threaded, and processes queries one at a time.</p></blockquote>
<p>单个库是单线程的，查询是一条一条处理的。你并发发五条过去，它们还是排队执行，只是队伍在<strong>对面</strong>排，不在你这边排。</p>
<p>那省下来的 96ms 是什么？是<strong>每条查询的固定开销</strong>——建请求、走网络、序列化结果、回来。这部分是纯等待，跟数据库在不在忙没关系。</p>
<p>所以可以反推单次往返的成本：96ms ÷ 3 次 ≈ <strong>32ms</strong>。再用一个只发一次往返的接口验证：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;%{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/api/posts?page=1&amp;size=1&amp;z=$RANDOM&quot;</span></code></pre></div>
<p><code>/api/posts</code> 里是两条并发查询（列表 + COUNT）+ 一点点 JSON 序列化：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/api/posts   wallTime 51   cpuTime 2</code></pre></div>
<p>51ms 里 CPU 占 2ms，剩下 49ms 就是&quot;一次往返 + 出结果&quot;。和反推的 32ms 一个量级（这个接口结果集更小、但含 TLS 之后的额外开销），对得上。</p>
<p><strong>推论：并发数不是越多越好。</strong> D1 每个 Worker 调用最多同时开 6 条连接，超过就排到下一批。把 20 条查询塞进 <code>Promise.all</code>，第 7 条开始照样等，只是你看不见。真要压次数，该用的是 <code>db.batch()</code>——多条语句一次请求，把&quot;每次请求的固定开销&quot;付一遍。</p>
<p>我们这个站点的量级（一页 5 次往返、16 篇文章）还犯不上上 batch，但知道这条线在哪，比&quot;能并发就并发&quot;有用。</p>
<h2 id="六-两个页面纹丝不动-这才是最有信息量的部分"><a class="h-anchor" href="#六-两个页面纹丝不动-这才是最有信息量的部分">#</a>六、两个页面纹丝不动，这才是最有信息量的部分</h2>
<p>看第四节的表：<code>/archive</code> 只省了 5ms，文章页 ±0。</p>
<p>不是并发没用，是<strong>这两个页面压根不在那个 <code>Promise.all</code> 里</strong>。那次提交只动了列表页那条链（<code>renderList</code> / <code>renderCats</code>），归档页和文章页的取数代码一行没改，自然一动不动。</p>
<p>文章页当时的顺序是这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> post = <span class="tok-k">await</span> env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`SELECT p.*, ... WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">first</span>();      <span class="tok-c">// D1 第 1 次</span>
<span class="tok-k">const</span> tpl = <span class="tok-k">await</span> <span class="tok-f">assetText</span>(env, request, <span class="tok-s">&#39;/post&#39;</span>);                                            <span class="tok-c">// 模板走 ASSETS，不是 D1</span>
<span class="tok-k">const</span> [{ results: tagRows }, { results: cmtRows }] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([...]);                  <span class="tok-c">// D1 第 2 次，标签与评论已经并发</span>
<span class="tok-k">if</span> (post.series) { <span class="tok-c">/* 系列目录 */</span> }                                                            <span class="tok-c">// 这篇没有系列归属，不发起</span>
<span class="tok-k">const</span> site = <span class="tok-k">await</span> <span class="tok-f">getSite</span>(env);                                                                <span class="tok-c">// 30 秒进程内缓存，多数请求不落库</span></code></pre></div>
<p><strong>我一开始把这段数成了&quot;四次数据库往返&quot;，这是错的。</strong> 数 <code>await</code> 不等于数往返：<code>series</code> 只有文章属于某个系列时才发，<code>getSite()</code> 有 30 秒进程内缓存。对一篇没有系列归属的文章，真实往返是 <strong>2 次</strong>——正文一次，标签与评论一次。</p>
<p>所以 115ms 不是四次排队，是：2 次 D1 往返（按 32ms/次算约 64ms）+ 一次模板读取 + 渲染与响应。</p>
<p>那空间在哪？在<strong>依赖深度</strong>。第 2 次往返之所以不能跟第 1 次合并，是因为要先拿到 <code>post.id</code> 才能去查 <code>post_tags</code> 和 <code>comments</code>。</p>
<p>把关联条件从 id 换成 slug，这几条查询就不再互相等待：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> [post, tagRes, cmtRes, seriesRes, site, tpl] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... FROM posts p LEFT JOIN users u ON u.id = p.author_id WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">first</span>(),
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... JOIN posts p ON p.id = pt.post_id WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">all</span>(),
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... JOIN posts p ON p.id = c.post_id WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">all</span>(),
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... WHERE series = (SELECT series FROM posts WHERE slug = ?)`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">all</span>(),
  <span class="tok-f">getSite</span>(env),
  <span class="tok-f">assetText</span>(env, request, <span class="tok-s">&#39;/post&#39;</span>),
]);</code></pre></div>
<p>同一 URL、同样绕开缓存、各取中位：<strong>127ms → 86ms</strong>（p10 79、p90 89）。</p>
<p>这里有个能复用的判断：<strong>并发的单位不是&quot;查询&quot;，是&quot;依赖链&quot;</strong>。同样是这四条 SQL，只把绑定参数的来源从 <code>post.id</code> 换成 <code>slug</code>，串行就变并行，代码行数几乎没变。</p>
<p>归档页更值得说。它只有两次往返，但照样 170ms，因为第一次查询本身重：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/api.js</span>
<span class="tok-s">`SELECT p.*, ${AUTHOR_COLS}, (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count
 FROM posts p ${AUTHOR_JOIN} WHERE ... LIMIT 2000`</span></code></pre></div>
<p><code>p.*</code> 把正文一起查出来了。这个站当时 14 篇公开文章，正文合计 <strong>79KB</strong>（最长一篇 12KB）。归档页要渲染的只是 14 个标题，却把 79KB 正文全搬了一遍，然后 <code>attachTags()</code> 再补一次往返。</p>
<p>改成只取需要的列，阅读时长用 SQL 现算（口径必须和 <code>readingTime()</code> 一致，否则归档显示 26 分钟、文章页显示 24 分钟）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">SELECT p.id, p.slug, p.title, p.summary, p.cover, p.category, p.published_at, p.created_at,
       <span class="tok-f">length</span>(<span class="tok-f">replace</span>(<span class="tok-f">replace</span>(<span class="tok-f">replace</span>(<span class="tok-f">replace</span>(<span class="tok-f">COALESCE</span>(p.content,<span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">32</span>), <span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">10</span>), <span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">13</span>), <span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">9</span>), <span class="tok-s">&#39;&#39;</span>)) AS content_len
FROM posts p ...</code></pre></div>
<p>实测 <strong>175ms → 159ms</strong>。省得不算多，因为它本来就只有两次往返，减掉的是一次查询里的传输量而不是一次排队。</p>
<p>两条结论：</p>
<ol><li><strong>并发的收益 = 被并发的次数 × 单次往返成本。</strong> 没有 await 可叠的页面，改多少 <code>Promise.all</code> 都是 0。</li><li><strong>单条慢查询不会因为并发变快。</strong> 归档页 170ms 里能靠并发省的只有一次，剩下的大头是搬了 79KB 不该搬的数据，只能改 SQL。</li></ol>
<p>上面这两处都是后来真做了才有的数字。写第六节初稿时我按&quot;数 await&quot;预估过一个&quot;115ms → 约 70ms&quot;，实际做出来是 86ms——<strong>预估方向对，幅度偏乐观</strong>，因为省掉的那次往返只有 32ms 上下，剩下的是渲染和响应，那部分动不了。</p>
<h2 id="七-另一半-s-maxage-和-s-maxage-之外的那个参数"><a class="h-anchor" href="#七-另一半-s-maxage-和-s-maxage-之外的那个参数">#</a>七、另一半：<code>s-maxage</code> 和 <code>s-maxage</code> 之外的那个参数</h2>
<p>标题说&quot;改了一件事&quot;，其实同一个提交里还动了一组缓存参数。它和并发是两个完全不同的杠杆，得分开说：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/cache.js</span>
- <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">60</span>;
- <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">600</span>;
+ <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">300</span>;
+ <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">86400</span>;</code></pre></div>
<p><strong><code>s-maxage</code> 拦的是&quot;多久回源一次&quot;。</strong> 60 秒意味着同一个 URL 每分钟最多渲染一次；300 秒意味着每五分钟一次。五个访客在五分钟内打开同一篇文章：改前渲染 5 次，改后 1 次。这不是&quot;变快了&quot;，是&quot;根本没渲染&quot;。</p>
<p>这也是为什么它比并发更便宜：并发把 180 降到 84，缓存把 84 降到 <strong>4</strong>。实测命中路径：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/cat/tools   wallTime 4   cpuTime 0</code></pre></div>
<p>Worker 还是跑了（<code>caches.default</code> 的命中在 Worker 内部，不是 CF 边缘层），但只花了 4 毫秒——查缓存、返回、结束。CPU 0 毫秒。</p>
<p><strong><code>stale-while-revalidate</code> 拦的是&quot;过期那一刻的访客&quot;。</strong> 这两个参数经常被当成一回事，其实分工完全不同：</p>
<div class="table-wrap"><table><thead><tr><th>参数</th><th>管什么</th><th>过期之后</th></tr></thead><tbody><tr><td><code>s-maxage=300</code></td><td>300 秒内直接用缓存，不回源</td><td>300 秒一到，缓存&quot;过期&quot;</td></tr><tr><td><code>stale-while-revalidate=86400</code></td><td>过期后<strong>一天内</strong>仍然先把旧副本给访客，同时在后台刷新</td><td>一天之后，才轮到访客真的等一次渲染</td></tr></tbody></table></div>
<p>原来的 <code>600</code> 意味着：一个页面只要超过 10 分钟没人访问，下一个访客就得结结实实等一次渲染（84–180ms）。而这个站的实际情况是——大部分文章一天也没几个访客。<strong><code>600</code> 等于对绝大多数页面从来没生效过。</strong> 换成 <code>86400</code> 之后，哪怕这篇文昨天被读过、今天第一个访客来，拿到的也是旧副本（几毫秒），刷新在后台进行。</p>
<p>所以这两个数改的方向不一样：<code>s-maxage</code> 决定&quot;省多少次渲染&quot;，<code>swr</code> 决定&quot;省不省掉过期那一刻的那一次等待&quot;。</p>
<h3 id="顺手发现的一处不一致"><a class="h-anchor" href="#顺手发现的一处不一致">#</a>顺手发现的一处不一致</h3>
<p>我们的边缘缓存其实是两层：CF 自己的 HTTP 缓存，和 Worker 里的 <code>caches.default</code>。两层的口径没对齐：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">edgePut</span>(url, res, ttl) {
  <span class="tok-k">const</span> headers = <span class="tok-k">new</span> <span class="tok-f">Headers</span>(res.headers);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">`public, s-maxage=${ttl}`</span>);   <span class="tok-c">// 这里把 swr 写丢了</span>
  ...
}</code></pre></div>
<p>存进 Worker 缓存的副本只有 <code>s-maxage</code>，没有 <code>stale-while-revalidate</code>。所以严格说：<strong><code>swr=86400</code> 只对 CF 边缘那一层生效，Worker 内的那层仍是硬 TTL，300 秒一到必须等一次渲染。</strong></p>
<p>实际影响不大（Worker 那层命中只要 4ms，回源一次也就 84ms），但两套口径不一致这件事本身是个隐患：以后调参数时，你以为改了一处，其实只改了一半。</p>
<p>还有一个实测出来的观察：这套 HTML 现在<strong>只有首页会在 CF 边缘出 <code>CF-Cache-Status: HIT</code></strong>，<code>/cat/*</code>、<code>/p/*</code>、<code>/archive</code> 全是 <code>DYNAMIC</code>（没有这个头）。也就是说，实际在兜底的几乎全是 Worker 内那层 <code>caches.default</code>。因为这个观察，上面那处不一致就不是&quot;影响不大&quot;了，而是<strong>主力那一层没有 SWR</strong>。</p>
<p>改法是把两个参数都从同一组常量里传，写副本时跟出给浏览器的响应头对齐：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">edgePut</span>(url, res, ttl = EDGE_TTL, swr = EDGE_SWR) {
  <span class="tok-k">const</span> headers = <span class="tok-k">new</span> <span class="tok-f">Headers</span>(res.headers);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">`public, s-maxage=${ttl}, stale-while-revalidate=${swr}`</span>);
  ...
}

<span class="tok-k">export</span> <span class="tok-k">const</span> pageCacheControl = () =&gt;
  <span class="tok-s">`public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`</span>;</code></pre></div>
<p>现在改 <code>EDGE_TTL</code> 一处，两层一起变。以前是改了一处、另一处悄悄留着旧值——这类问题不会报错，只会让你在半年后排查&quot;为什么偶尔有一次慢请求&quot;。</p>
<p>这里只对齐了两层。还有更外面的一层：浏览器拿到的 <code>max-age=0</code> 到底能不能生效，取决于 zone 上那个会把 HTML 压成 4 小时的 Browser Cache TTL。四层合起来的判断顺序和检查表，整理在<a href="/p/three-layer-cache">《三层缓存怎么排，才不会被 Cloudflare 改写成 4 小时》</a>。</p>
<h3 id="一个不要碰的参数"><a class="h-anchor" href="#一个不要碰的参数">#</a>一个不要碰的参数</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */</span></code></pre></div>
<p>缓存头和压缩是连着的。<code>no-transform</code> 看着无害（&quot;别改我的内容&quot;），实际会把边缘压缩一起关掉。这类参数只能实测，看文档看不出来。</p>
<h2 id="八-验收-三条命令-别只看一个数"><a class="h-anchor" href="#八-验收-三条命令-别只看一个数">#</a>八、验收：三条命令，别只看一个数</h2>
<p>改性能最容易犯的错是&quot;改完觉得快了&quot;。给三个可复现的检查，顺序是从外到内：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1) 缓存有没有生效：命中时应该是 4ms 级别，且 cache-control 里有 s-maxage=300</span>
<span class="tok-k">curl</span> -s -o /dev/null -D - <span class="tok-s">&quot;https://exia.de5.net/cat/tools&quot;</span> | <span class="tok-k">grep</span> -iE <span class="tok-s">&quot;cache-control|cf-cache-status&quot;</span>

<span class="tok-c"># 2) 未命中的真实渲染成本：TTFB 减静态地板</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;page %{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/cat/tools?x=$RANDOM&quot;</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;floor %{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/style.css?f=$RANDOM&quot;</span>

<span class="tok-c"># 3) 内部账：wallTime 与 cpuTime 的比值</span>
npx wrangler tail --format json</code></pre></div>
<p>第 3 条最有价值。<code>wallTime</code> 高、<code>cpuTime</code> 低，说明你在等 I/O，去查往返次数；两个都高，才是代码本身重（渲染、正则、序列化）。<strong>分不清这两件事，就会去优化错的地方</strong>——比如给一个 CPU 只花 5ms 的页面做&quot;减少字符串拼接&quot;。</p>
<h2 id="九-回头看-这次改动到底改对了什么"><a class="h-anchor" href="#九-回头看-这次改动到底改对了什么">#</a>九、回头看，这次改动到底改对了什么</h2>
<p>把数字按因果拆开：</p>
<div class="table-wrap"><table><thead><tr><th>从</th><th>到</th><th>原因</th><th>能不能靠代码复制</th></tr></thead><tbody><tr><td>549ms</td><td>180ms</td><td>冷 isolate 转热（部署后第一发：建连接、站点设置缓存为空、预编译语句还没热）</td><td>不能。这是平台行为，只能靠&quot;别在冷启动时判断性能&quot;</td></tr><tr><td>180ms</td><td>84ms</td><td>五次串行往返 → 一次</td><td>能。数 <code>await</code> 的个数就行</td></tr><tr><td>84ms</td><td>4ms</td><td>缓存命中</td><td>能，但代价是内容更新的延迟（我们用主动清缓存补上）</td></tr></tbody></table></div>
<p>那次提交真正教会我的不是 <code>Promise.all</code> 的写法——那个谁都会——而是<strong>怎么判断一页该有几次往返</strong>：</p>
<ol><li>把这页要的数据列出来；</li><li>画依赖箭头：谁的结果是谁的输入；</li><li>没有箭头指向它的，全部并发；</li><li>有箭头指向它的，串行，且放在越后面越好；</li><li>能从 SQL 里一次带出来的，别发第二次（<code>GROUP_CONCAT</code> 那一条）。</li></ol>
<p>按这个流程数，一页 HTML 的往返次数应该等于<strong>依赖链的深度</strong>，不是查询的条数。<code>/cat/tools</code> 的依赖深度是 1，理想值就是 1 次——现在做到了。文章页理论上也是 1（正文取到之后其余全部无关），但当时被「必须先有 id」卡成了 2；把绑定参数换成 slug 之后才真的落到 1 次，86ms。</p>
<p>这个流程有个前提：<strong>只数真正会执行的往返</strong>。<code>await</code> 摆在代码里不代表这次请求会走它——它可能在 <code>if</code> 里，可能被进程内缓存挡住。我最初数错就是因为没区分这两件事。</p>
<p>至于标题里那个 549 → 96：数字是真的，但它跨了两个实验。写成&quot;我只改了一件事&quot;会让人以为并发能省 450ms，然后照着做一遍发现只省了 90ms，最后得出&quot;网上文章都是假的&quot;的结论。</p>
<p><strong>一页 CPU 只花 5ms、却要 180ms 才吐出来，问题一定不在你的代码里，在你等的那几次网络里。</strong> 先把 <code>await</code> 的个数数清楚，再谈优化。</p>
<p>同一年在断言上也遇到一次「两个实验混成一个结论」：原文清单被别人再去重、扫描器少算 31 条规则，两个消费者都还绿。判据不能挂在自己要检验的那步转换的产物上——那次逐层注入的记录写在<a href="/p/success-but-not-through">接口说成功，业务其实没通</a>。</p>', cover_body = '', updated_at = datetime('now')
  WHERE slug = 'worker-render-549-to-96';
