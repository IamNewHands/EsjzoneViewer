# esj-tunnel Cloudflare Worker

把 ESJ 请求经 Cloudflare 中继加速的 Worker 原型，不参与 App 构建。

## 当前部署

- 自定义域名：`https://esj.baipiao6657.cc.cd`
- 密钥：`TUNNEL_TOKEN`（`wrangler secret put TUNNEL_TOKEN`，不要写入仓库）
- 变量：`ALLOWED_HOSTS`（默认 `www.esjzone.cc,www.esjzone.one,esjzone.cc,esjzone.one`）、`ORIGIN_OVERRIDES`（JSON，主机名到源站 IP，仅 `/tunnel` 使用）

```sh
wrangler deploy
wrangler secret put TUNNEL_TOKEN --name esj-tunnel
```

## 路由

- `GET /health`：存活检查。
- `GET|POST /esj/*`：反向代理 `https://www.esjzone.cc/*`，需要 `Authorization: Bearer <TUNNEL_TOKEN>`。
- `GET|POST /esj1/*`：反向代理 `https://www.esjzone.one/*`，需要同样鉴权。
- `GET /tunnel`（WebSocket Upgrade）：`cloudflare:sockets` 原始 TCP 隧道，需要同样鉴权 + `X-Tunnel-Dst: host:443`，仅允许 `ALLOWED_HOSTS`。
  - 注意：Cloudflare 禁止 Workers 通过 `cloudflare:sockets` 连接 Cloudflare IP 段。ESJ 托管在 Cloudflare 且源站 IP 未公开，所以 ESJ 本身不能走这条隧道；它只适用于非 Cloudflare 源站。
  - 客户端 → TCP 写入必须串行化（`writer.write` 并发会乱序），实现见 `worker.js` 的 `relay()`。

## Loon 透明接入（已验证）

通过 MitM + Rewrite 将 `www.esjzone.cc` / `www.esjzone.one` 重写至 Worker 反代，App 和浏览器无需改 URL、Cookie 或代码：

```ini
[Mitm]
hostname = t.me,www.esjzone.cc,www.esjzone.one

[Rule]
DOMAIN,esj.baipiao6657.cc.cd,DIRECT

[Rewrite]
request if ${url} ~= /^https?:\/\/www\.esjzone\.cc\/(.*)$/ as u then url.replace("https://esj.baipiao6657.cc.cd/esj/${u.1}") | request.header.set("Authorization", "Bearer <TUNNEL_TOKEN>")
request if ${url} ~= /^https?:\/\/www\.esjzone\.one\/(.*)$/ as u then url.replace("https://esj.baipiao6657.cc.cd/esj1/${u.1}") | request.header.set("Authorization", "Bearer <TUNNEL_TOKEN>")
```

- Loon 需要用新版 Rewrite 语法（3.5.1+）。
- `esj.baipiao6657.cc.cd` 需要显式走 `DIRECT`，否则会被 `baipiao6657.cc.cd` 的规则带到慢节点。
- 该方案会在 Loon 侧解密 ESJ HTTPS 流量后再由 Worker 回源；如需隐藏令牌或关闭访问，轮换 `TUNNEL_TOKEN` 并同步更新上述 Rewrite 行即可。
