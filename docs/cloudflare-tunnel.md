# Cloudflare 加速接入（Worker 反代 + Loon）

状态：已实测并部署（2026-12-23）。Worker 位于 `tools/cf-tunnel/`，部署在 Cloudflare 大号，自定义域名 `https://esj.baipiao6657.cc.cd`。

## 结论

原方案（路线 B：`cloudflare:sockets` + WSS 原始 TCP 隧道，App 内本地 CONNECT 代理）在 ESJ 上不可行：

- `www.esjzone.cc` / `www.esjzone.one` 托管在 Cloudflare，Cloudflare 禁止 Workers 用 `cloudflare:sockets` 连接 Cloudflare IP 段，报 `proxy request failed, cannot connect to the specified address`。
- 公开被动 DNS（2018 年至今）只有 Cloudflare IP，无法通过 `ORIGIN_OVERRIDES` 找到源站 IP。
- Worker 的 `/tunnel` 对非 Cloudflare 主机可正常建立 WSS 隧道并转发原始 TCP，保留作通用原型。

实测可行的替代方案是同一 Worker 提供 HTTPS 反向代理，由 Loon 通过 MitM Rewrite 透明接入，无需改 App、URL、Cookie 与 HTML。

## 部署

- Worker：`esj-tunnel`，源码见 `tools/cf-tunnel/worker.js`、`tools/cf-tunnel/wrangler.toml`。
- 路由：
  - `/esj/*` → `https://www.esjzone.cc/*`
  - `/esj1/*` → `https://www.esjzone.one/*`
  - `/tunnel` → WebSocket + `cloudflare:sockets` 原始 TCP（非 Cloudflare 主机用）
  - `/health` → 存活检查
- 全部业务路由要求 `Authorization: Bearer <TUNNEL_TOKEN>`；`TUNNEL_TOKEN` 只配在 Worker secret 和客户端配置中，不进入仓库。
- 反代转发原始方法、请求体与 Cookie，剥离 `Authorization`/`Host` 等头，响应保留 `Set-Cookie`（域名为 `www.esjzone.cc`/`www.esjzone.one`），并附加 `x-esj-proxy: worker` 便于排查。

## Loon 接入

通过 Loon MCP 写入 active profile 并已持久化：

```ini
[Mitm]
hostname = t.me,www.esjzone.cc,www.esjzone.one

[Rule]
DOMAIN,esj.baipiao6657.cc.cd,DIRECT

[Rewrite]
request if ${url} ~= /^https?:\/\/www\.esjzone\.cc\/(.*)$/ as u then url.replace("https://esj.baipiao6657.cc.cd/esj/${u.1}") | request.header.set("Authorization", "Bearer <TUNNEL_TOKEN>")
request if ${url} ~= /^https?:\/\/www\.esjzone\.one\/(.*)$/ as u then url.replace("https://esj.baipiao6657.cc.cd/esj1/${u.1}") | request.header.set("Authorization", "Bearer <TUNNEL_TOKEN>")
```

- 需要新版 Rewrite 语法（Loon 3.5.1+）。
- `esj.baipiao6657.cc.cd` 显式 `DIRECT`，避免被 `DOMAIN-SUFFIX,baipiao6657.cc.cd,香港节点` 带到慢节点。
- 原有 `DOMAIN-SUFFIX,esjzone.cc,美国节点` / `esjzone.one,美国节点` 规则保留为 fallback。
- 临时验证用 Rewrite/MitM 已清理，仅保留持久配置。

## 实测对比

- 直连 ESJ：本机 DNS 被污染（223.5.5.5 返回假 IP），DIRECT 规则超时。
- 原美国节点（LAX）：TLS 约 1–2s，TTFB 3–6s。
- 香港/台湾节点：落点 HKG/TPE，仍不稳定（TTFB 1.4–10s）。
- Worker 反代：Worker 内 `fetch` 源站约 80–500ms；设备端 curl 总耗时约 0.8–2.2s；原生 WebKit TTFB 从约 3.5s 降至约 1.8s。
- 已验证 `https://www.esjzone.cc/`、`/my/login`、`/update/`、`/list-21/` 和 `https://www.esjzone.one/`，响应头含 `x-esj-proxy: worker`，Loon 证书受 iOS 信任。

## 后续

- App 代码无需改动（依赖 Loon 的 MitM Rewrite 透明生效）。
- 原设想的 App 内 `network/tunnel/` + OkHttp `proxySelector` 方案未采用，仅适用于有公开源站 IP 的非 Cloudflare 目标。
- 若需要不依赖 Loon 的自带加速，可在 App 内新增「自定义加速端点 + 令牌」并直连 `/esj/*` 反代；会涉及 Cookie 域名与登录状态适配，另行评估。
