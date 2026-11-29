## 结论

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
