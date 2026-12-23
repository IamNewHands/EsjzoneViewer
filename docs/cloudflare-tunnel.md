# Cloudflare 隧道传输方案（路线 B）

状态：方案设计，尚未实现。本文记录把 ESJ 请求经 Cloudflare 中继的改造点与最小原型计划。

## 目标与边界

核心思路：**不改 URL、Host、Cookie、HTML，只替换 TCP 传输路径**。Cloudflare Worker 使用与 tg-ws-proxy `CfWorker.md` 相同的 `cloudflare:sockets` + WebSocket 结构；App 内启动一个仅监听 `127.0.0.1` 的本地 HTTP CONNECT 代理，由 OkHttp 的 `proxySelector` 把发往 ESJ 域名的连接导向该代理；代理再通过 WSS 隧道把 TCP 字节转发到源站 443 端口。TLS 由 OkHttp 与源站端到端完成，因此现有认证、缓存和解析链路无需改动。

```
OkHttp ──CONNECT www.esjzone.cc:443──▶ 127.0.0.1 本地代理
                                          │ WSS + WebSocket 二进制帧
                                          ▼
                              Cloudflare Worker (cloudflare:sockets)
                                          │ 原始 TCP（不终结 TLS）
                                          ▼
                              www.esjzone.cc:443（TLS 由 App ↔ 源站完成）
```

前提：只有直连线路被 DNS/SNI 干扰或限速时，隧道才可能带来收益。若瓶颈是源站本身慢，多一次 CF 边缘跳转和 WSS 封装通常更慢；带登录 Cookie 的 HTML 无法被 CF 缓存。

## 为什么用本地 CONNECT 代理，而不是自定义 `SocketFactory`

- 自定义 `java.net.Socket` 需要模拟 `setSoTimeout`、半关闭、阻塞读写等 OkHttp 依赖的语义，代价高且容易出错。
- 本地 CONNECT 代理给 OkHttp 的是普通 socket，后续 TLS、HTTP/2、超时、取消全部由 OkHttp 原样处理；`PageRequestGate`、`CancellablePageRequest`、`callTimeout` 照常生效。
- 只有 ESJ 域名走隧道；其他域名由 `ProxySelector` 委托系统默认选择器，外链、wenku8、APK 更新不受影响。
- OkHttp 使用代理时不解析目标主机，`CONNECT` 携带主机名由 Worker 解析或按配置连接源站 IP，可绕过本地 DNS 污染。

## Worker 原型（不属于 APK）

建议放在 `tools/cf-tunnel/`，包含 `worker.js` 与 `wrangler.toml`，不参与 Android 构建。

- 部署：Cloudflare 账号 + 自定义域名（推荐；`workers.dev` 在部分网络不可用且线路差）+ `wrangler deploy`；密钥 `TUNNEL_TOKEN`；配置 `ALLOWED_HOSTS=www.esjzone.cc,www.esjzone.one`、可选 `ORIGIN_OVERRIDES`（主机名到源站 IP）。
- 入口校验：仅接受 `/tunnel`、`Upgrade: websocket`、`Authorization: Bearer <TUNNEL_TOKEN>`；目的地址放在 `X-Tunnel-Dst` 头而不是查询参数，避免进入访问日志。
- 目的地址白名单：仅允许 `ALLOWED_HOSTS` 与 443 端口，拒绝其他主机或端口，避免 Worker 成为开放代理。
- 中继实现：
  - `connect({ hostname: origin, port: 443 })` 建立原始 TCP（与 `CfWorker.md` 相同，Worker 侧不做 TLS）；
  - 客户端到 TCP 方向必须**串行化写入**：用 `writeChain = writeChain.then(() => writer.write(bytes))` 保证 TCP 字节顺序，多个 `await writer.write` 并发执行会乱序；
  - TCP 到客户端方向用 `readable` 循环 `server.send(value)`；
  - 双向关闭与异常统一清理 socket 和 WebSocket。
- 源站前置检查：如果 `www.esjzone.cc` 本身托管在 Cloudflare，`cloudflare:sockets` 直连其域名可能被限制或形成回环，需要通过 `ORIGIN_OVERRIDES` 连源站 IP（TLS 仍由 App 按域名 SNI 完成，证书不受影响）。若源站只接受 Cloudflare 回源流量，路线 B 不可行，需要改走 HTTP 反向代理或自建 VPS。

## App 改动点

### 新增 `network/tunnel/` 包（约 3 个文件）

- `TunnelConfig.kt`：配置数据类与校验。URL 只接受 `wss://`，拒绝 userinfo、fragment 和空白 host；未启用或非法配置一律视为直连。
- `TunnelRuntime.kt`：持有当前配置、`ProxySelector`、隧道 WSS 客户端与连接池清理入口。
  - 选择逻辑：目标为 `https`、端口 443、`EsjzoneUrls.isEsjHost(host)` 且隧道已启用并有效时，返回 `Proxy(Proxy.Type.HTTP, 127.0.0.1:<port>)`；否则委托系统默认 `ProxySelector`。
  - WSS 引导客户端使用独立 `OkHttpClient`，不挂站点 CookieJar，开启 `pingInterval`（如 25s）防止 Cloudflare 空闲断开并尽早发现死连接；请求头只带 Worker 令牌，不带 `ews_key`/`ews_token`。
  - 配置变化时调用客户端 `connectionPool().evictAll()` 让新连接生效，不重建客户端。
- `TunnelProxyServer.kt`：`ServerSocket(0, 50, InetAddress.getLoopbackAddress())` 接受连接，解析 `CONNECT host:443 HTTP/1.1`，再次校验主机和端口，返回 `200 Connection Established`，然后把该 socket 的输入输出流与 Worker WebSocket 二进制帧双向桥接。
  - 解析 CONNECT 时复用同一个缓冲流，避免额外包装流吞掉后续 TLS ClientHello 字节。
  - 两个方向各一个 pump 协程；WebSocket 回调入队设缓冲上限；任一方向断开或失败都关闭对端。
  - 隧道连接数只由现有并发与连接池决定（共享客户端每主机 5、图片 8），不额外放大并发。

### 设置存储与设置界面

- `data/settings/SettingsDataStore.kt`：新增 `tunnel_enabled`（默认 false）、`tunnel_endpoint`、`tunnel_token`；读取时做规范化与校验，缺失或非法配置回到直连。无需 Room 迁移；本地备份的显式白名单只包含阅读器设置，不包含这些键，令牌不会进入备份文件。
- `domain/repository/Repositories.kt` 的 `SettingsRepository`：暴露隧道配置流，提供一个原子保存方法（开关、地址、令牌一起写入）。
- `ui/page/SettingsPage.kt`：在站点切换附近增加一个紧凑设置行或对话框，只包含开关、地址、令牌，不加说明小字；文本使用 `GlobalText` 与 `globalStringResource`，三份 `strings.xml` 同步新增键名。保存时校验 `wss://` 与必填令牌，非法时不启用。

### 客户端接入

| 位置 | 改动 |
| --- | --- |
| `network/EsjzoneClient.kt` | 给 `sharedHttpClient` 增加 `.proxySelector(TunnelRuntime.proxySelector)`。`authenticatedClient`、`downloadClient`、`memberRecordClient`、`logoutClient`、`authorizationCheckClient` 都通过 `newBuilder()` 继承，自动生效；新增 `clearTransportConnections()` 供切换配置时清连接池。 |
| `network/features/Login.kt` | 登录客户端是独立 `OkHttpClient.Builder`，同样加一行 `.proxySelector(...)`。登录校验 `response.request.url.host == domain` 不变，因为 URL 未被改写。 |
| `app/AppContainer.kt` | 给 `imageHttpClient` 加 `.proxySelector(...)`（封面/图片不在 ESJ 域名时自动直连）。启动时在 `EsjzoneClient.initialize` 之前读取一次隧道配置并启动本地代理，随后收集配置变化；变化时更新 `TunnelRuntime` 并清空共享客户端与图片客户端连接池。 |
| 不改动 | `WenkuChapterClient`、`ReleaseUpdateChecker`/`ReleaseApkDownloader`、`ReaderFontStore`（外部域名或无登录态，保持直连）。`EsjzoneUrls`、`PersistentCookieJar`/`AuthorizationCookieJar`、`PageResponsePolicy`、缓存键、下载入队域名、`SettingsDefaults.DOMAINS` 全部不动。 |

整条链路的关键不变量保持不变：请求 URL 仍是 `https://www.esjzone.cc/...`，所以 `isEsjHost`、`AuthorizationCookieJar.isAuthorizationHost`、`touchChapterView` 的主机校验、`PageResponsePolicy` 的登录页/挑战页判断、按账号与 URL 隔离的页面缓存、离线下载记录域名都不受影响。Worker 只能看到目的主机名、TLS 密文和它自己的令牌，看不到 Cookie、密码或页面内容。

## 分阶段实施

### P0：外部可行性验证（不改 App）

1. 部署 Worker，确认 `cloudflare:sockets` 在该账号与套餐下可用、WebSocket 能建立、目标源站可达。
2. 检查 `www.esjzone.cc`/`www.esjzone.one` 是否在 Cloudflare 后面；若在，确认源站 IP 能否被 Worker 直连。
3. 在真实移动网络对比直连与经隧道的 DNS、TCP/TLS 建立、首页/详情/章节/图片首字节、吞吐、并发、空闲 5 分钟后的连接状态；确认登录会话、会员页、长等待的 `/inc/mem_record_data.php` 正常。
4. 只有时延或可用性确有改善时才进入 P1。

### P1：App 最小闭环

- 完成 Worker、`network/tunnel/`、设置项与界面，只接入 `sharedHttpClient` 与登录客户端；先验证免登录页面、登录、详情、章节、收藏和观看记录。保留缓存失败回退等现有行为。
- 验收：开启后所有 ESJ 请求经隧道且 Host/Cookie 不变；关闭后恢复直连；切换配置无需重启；令牌不写入日志。

### P2：加固与扩展

- 决定是否把图片等 ESJ 域外资源纳入白名单；压测长轮询与下载流；处理 WebSocket 关闭重连、空闲回收、网络切换；补充纯逻辑单元测试源码（配置校验、主机判定、ProxySelector 选择）；同步维护文档。

## 验证约束与风险

- 按仓库规范，默认只执行 `python3 tools/qa/verify_static_contracts.py` 与 `git diff --check`；不运行 Gradle、单元测试、Lint 或构建，除非用户明确授权（设备/构建验证走 GitHub Actions）。
- **最大风险**：Cloudflare 对把 Workers/`cloudflare:sockets` 当作通用 TCP 隧道有限制，可能被限流或封号；免费套餐有每日请求上限，长连接与 WS 稳定性有限。必须先经 P0 确认值得使用。
- 源站若在 Cloudflare 后面且不允许 Worker 直连源站 IP，路线 B 直接不可行。
- 隧道会多一跳 CF 边缘，且每个 OkHttp 连接会先做一次到 Worker 的 TLS 握手；有登录态的 HTML 无法被 CF 缓存，若瓶颈是源站慢而非线路被干扰，隧道通常更慢。
- `connectTimeout` 为 5 秒的客户端（包括登录与探测）现在要覆盖到 Worker 的 WSS 握手，需要实测后再决定是否给隧道连接单独放宽超时。

## 待确认

- 是否开始实现 P1，以及是否允许部署测试 Worker。
- 首测使用已有自定义域名还是先用 `workers.dev`。
- 原型先只代理 ESJ 页面与登录，还是同时把图片纳入隧道。
