<p align="center">
  <img src="docs/images/logo.png" width="160" alt="EsjzoneViewer 标志">
</p>

<h1 align="center">EsjzoneViewer iOS</h1>

<p align="center">面向 iOS 26+ 的原生 SwiftUI ESJ Zone 第三方小说阅读客户端</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-26%2B-000000?logo=apple&amp;logoColor=white" alt="iOS 26 及以上">
  <a href="https://github.com/IamNewHands/EsjzoneViewer/releases/latest"><img src="https://img.shields.io/badge/version-v1.2.15-blue" alt="最新版本"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-blue" alt="GPL-3.0"></a>
  <a href="https://github.com/IamNewHands/EsjzoneViewer"><img src="https://img.shields.io/badge/iOS%20Port-IamNewHands-red" alt="iOS 移植 IamNewHands"></a>
</p>

<p align="center">
  <a href="#features">功能特性</a> ·
  <a href="#download">下载与安装</a> ·
  <a href="#changelog">更新日志</a> ·
  <a href="#usage-notes">使用与数据说明</a> ·
  <a href="#build">构建</a> ·
  <a href="https://github.com/IamNewHands/EsjzoneViewer/issues">反馈问题</a> ·
  <a href="#origin-and-rights">致谢与声明</a>
</p>

> 当前版本：**v1.2.15 最终定稿版**。功能开发已完成，后续以问题修复与兼容性维护为主。

> **声明**：EsjzoneViewer iOS 是 ESJ Zone 的第三方 **iOS 原生客户端**，并非 ESJ Zone 官方应用。本仓库在 Android 源项目 [breakyuna/EsjzoneViewer](https://github.com/breakyuna/EsjzoneViewer) 与原始项目 [DeeChael/Esjzone](https://github.com/DeeChael/Esjzone) 的基础上，由 [IamNewHands](https://github.com/IamNewHands/EsjzoneViewer) 使用 SwiftUI 重制为 iOS 版本，遵循 [GPL-3.0](LICENSE) 开源协议；详见文末 [项目来源与权利声明](#origin-and-rights)。

<a id="features"></a>
## ✨ 功能特性（iOS 版）

### 📖 原生阅读体验

- **原生 SwiftUI + Liquid Glass**：针对 iOS 26 及以上系统设计，使用 `glassEffect`、玻璃按钮、可收起底部标签栏等原生控件。
- **多种翻页动画**：支持上下滚动、左右滑动、仿真翻页与无动画，可在阅读设置中随时切换；左右滑动与仿真翻页支持水平滑动翻页。
- **自定义点击区域**：提供九宫格、上下三等分、左右三等分等点击区域布局，可自定义上一页、下一页、上一章、下一章与菜单开关。
- **后台语音朗读**：使用系统 `AVSpeechSynthesizer` 朗读正文，支持锁屏与后台继续播放；锁屏界面与灵动岛可控制播放/暂停、上一章、下一章，章节读完后自动续读下一章。
- **章节互动与排版**：支持章节点赞与取消点赞、段落级书签、目录折叠与倒序、章节密码解锁、阅读进度定位；支持字体、字号、行距、段距、边距、亮度、护眼模式与简繁转换。
- **低流量模式**：开启后不加载封面、头像与正文图片，适合流量受限场景。

### 🔍 内容发现与社区互动

- **首页与分类**：首页包含上周热门轮播、一周更新、最新翻译/原创与编辑推荐；支持分类列表、关键词搜索、搜索历史与标签搜索。
- **小说详情**：展示封面、作者、标签、简介、目录、讨论区入口与评论预览；详情标签可点击直接搜索含该标签的作品。
- **评论与论坛**：支持发表、回复、举报与删除评论，支持查看书籍讨论区贴文列表与贴文内容。
- **消息与会员中心**：支持我的贴文、我的回覆、私信会话收发、系统消息、经验记录、错漏字回报与问题建议。
- **个人资料**：支持原生编辑昵称、简介、黑名单、私信/贴文展示设置与修改密码，也可查看其他用户公开资料。
- **可配置标签过滤**：默认过滤 `TS` 标签，可自行增删标签；通过站点标签索引与详情页动态记录建立本地缓存（12 小时有效），过滤首页列表、分类、搜索、书架与历史展示。

### 📚 本地数据与辅助功能

- **本地优先书架**：支持本地书架与云端收藏同步、云端历史、本地阅读历史、段落书签、阅读统计、离线下载与章节缓存；离线下载仅在完成后归入「已下载」，失败章节展示原因并支持重试。
- **设置与诊断**：支持主题模式、强调色、简繁转换、低流量模式、标签过滤、成人内容开关、缓存清理、应用内检查更新；内置诊断日志开关，可记录网络请求、朗读、点赞、头像缓存、首页轮播与我的贴文加载等排查信息（不记录密码、Cookie 或令牌）。
- **更新与自签**：应用内检查更新，已安装 LCSign 时下载 `Esjzone-unsigned.ipa` 并调起系统打开方式菜单直接导入自签；未安装时跳转 GitHub Release 页面。
- **双站点支持**：支持切换 `www.esjzone.cc` 与 `www.esjzone.one`，登录会话保存在系统 Keychain。

<a id="download"></a>
## 📥 下载与安装

**下载渠道：[GitHub Releases](https://github.com/IamNewHands/EsjzoneViewer/releases)**

1. 在 **iOS 26 及以上**设备下载 Release 中的 `Esjzone-unsigned.ipa`。
2. 使用 Sideloadly、AltStore、LCSign、ESign、爱思助手等工具自签安装（本项目不提供 App Store 版本，也不附带签名证书）。
3. 在登录页选择可用站点：`www.esjzone.cc` 或 `www.esjzone.one`；登录后可同步书架与使用社区功能，也可使用游客模式仅浏览本地数据。

> 💡 应用内「检查更新」在已安装 LCSign 时会下载 `Esjzone-unsigned.ipa` 并直接调起系统打开方式菜单导入 LCSign；未安装时跳转 GitHub Release 页面。

> 💡 Release 仅保留未签名的 `Esjzone-unsigned.ipa`；每次推送 `v*` 标签会触发 GitHub Actions 自动构建并更新对应 Release。当前仅保留最新 Release，历史版本已合并至最新说明。

<a id="changelog"></a>
## 🗒️ 更新日志

### v1.2.15 最终定稿版

**新增功能**
- 原生 SwiftUI + Liquid Glass 界面，适配 iOS 26/27。
- 阅读器：上下滚动、左右滑动、仿真翻页、无动画四种翻页动画；九宫格、上下三等分、左右三等分点击区域；字体、字号、行距、段距、边距、亮度、护眼模式与简繁转换。
- 后台朗读：系统 `AVSpeechSynthesizer`，支持锁屏与后台播放，灵动岛与控制中心可播放/暂停、切换上下章，章节结束后自动续读。
- 互动：章节点赞与取消点赞、评论发表/回复/举报/删除、书籍讨论区、我的贴文/回覆、私信、系统消息、经验记录、错漏字回报与问题建议。
- 发现：首页轮播、一周更新、最新翻译/原创、编辑推荐、分类、搜索历史、标签搜索、详情标签点击搜索、可配置标签过滤（默认 `TS`）与成人内容过滤。
- 本地数据：本地优先书架与云端收藏同步、云端历史、段落书签、阅读统计、离线下载与章节缓存。
- 更新：应用内检查更新，已安装 LCSign 时下载 IPA 并调起系统打开方式菜单导入自签，未安装时跳转 GitHub Release 页面。

**优化与改进**
- 延长页面缓存 TTL、合并同 URL 并发请求、减少重复刷新与轮播阻塞加载。
- 个人资料与头像本地持久化，头像按路径缓存避免切换页面闪烁。
- 仿真翻页采用原生 `UIPageViewController(.pageCurl)`，正文按安全区 1:1 快照，翻页时字体与段间距保持一致且不覆盖顶部灵动岛。
- 离线下载仅在完成后归入「已下载」，失败章节展示原因并支持重试。
- 新增诊断日志开关，记录请求路径、耗时与功能步骤（不记录密码、Cookie、令牌等凭据）。

**问题修复**
- 修复仿真翻页覆盖顶部灵动岛、先闪出下一页、字体与段间距缩放跳动、翻页动画消失。
- 修复后台/锁屏朗读停止、切换章节未回到开头。
- 修复云端历史标题栏浮动与缺少封面。
- 修复从阅读历史直接进入小说后顶部标题栏无法跳转详情。
- 修复 LCSign 导入更新空白页与自签流程。
- 修复我的贴文加载超时、首页轮播封面缺失、个人资料重复刷新与头像闪烁。
- 修复标签过滤索引同步时间、成人内容过滤与多处稳定性问题。

> 历史版本（v1.0.0–v1.2.14）的变更已合并至上述说明，对应 Release 与标签已清理。

<a id="usage-notes"></a>
## 📋 使用与数据说明

### 🌐 数据来源与网络请求

- 小说、封面、章节、评论等内容来自当前选择的 ESJ Zone 站点；部分外部章节链接会访问文库8获取正文。应用仅提供第三方 iOS 阅读界面，不代表原站发布内容或作出承诺。
- 检查更新会访问 GitHub Releases API，不携带 ESJ Zone 登录会话。
- 站点部分页面（详情、列表、标签搜索、我的贴文等）服务端响应可能较慢；应用会复用页面缓存并合并同 URL 并发请求以改善体验。

### 🔐 账户、会话与网站记录

- **双站点登录**：登录时会尝试向 `www.esjzone.cc` 与 `www.esjzone.one` 建立会话；会话仅保存在本机 Keychain，不写入日志或备份。
- **本地数据与网站观看记录**：书架、本地阅读历史、书签、阅读统计、搜索历史、标签索引等保存在本机；本地阅读历史不会上传。已登录时，阅读未请求过的章节会向站点请求章节页以更新站点最后观看位置。
- **书架与云端收藏**：云端收藏用于补充本地书架，云端同步失败时保留本地状态。

### 🔒 隐私与安全边界

- 诊断日志仅记录请求路径、耗时、状态码与功能步骤，不记录密码、Cookie、`ews_key`、`ews_token` 或其他凭据。
- 成人内容显示可在设置中开关，请根据年龄及所在地要求合理使用。
- 站点结构、登录状态或网络环境变化可能影响在线功能，应用不保证所有页面始终可用。

<a id="build"></a>
## 🛠️ 构建与开发

- **源码位置**：iOS 工程位于 [`ios/`](ios/)，入口工程为 `ios/Esjzone.xcodeproj`，应用目标 `Esjzone`。
- **技术栈**：Swift 5、SwiftUI、Observation、SwiftSoup、URLSession、AVFoundation、MediaPlayer、WebKit、SafariServices、ImageIO、Keychain、CryptoKit。
- **最低系统**：iOS 26.0；开发工具要求 macOS + Xcode 27。
- **自动构建**：GitHub Actions 工作流 [`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml) 在推送 `v*` 标签或手动触发时使用 Xcode 27 构建未签名 Release 包，并仅发布 `Esjzone-unsigned.ipa`。
- **网络与解析文档**：站点接口、认证、模型与解析说明整理在 [`NETWORK/`](NETWORK/) 目录中，供 iOS 与 Android 版本共同参考。

<a id="origin-and-rights"></a>
## 📜 项目来源与权利声明

本项目基于 [breakyuna/EsjzoneViewer](https://github.com/breakyuna/EsjzoneViewer)（Android 源项目）与原始项目 [DeeChael/Esjzone](https://github.com/DeeChael/Esjzone)，iOS 版本由 [IamNewHands](https://github.com/IamNewHands/EsjzoneViewer) 使用 SwiftUI 重制并持续维护，遵循 [GNU General Public License v3.0](LICENSE)。

- **iOS 仓库**：[IamNewHands/EsjzoneViewer](https://github.com/IamNewHands/EsjzoneViewer)
- **Android 源项目**：[breakyuna/EsjzoneViewer](https://github.com/breakyuna/EsjzoneViewer)
- **原始项目**：[DeeChael/Esjzone](https://github.com/DeeChael/Esjzone)
- **原作者**：[DeeChael](https://github.com/DeeChael)
- **Android 源项目维护者**：[breakyuna](https://github.com/breakyuna)
- **iOS 移植与维护**：[IamNewHands](https://github.com/IamNewHands)
- **开源许可证**：[GNU General Public License v3.0](LICENSE)

如需 Android 版本，请前往 [breakyuna/EsjzoneViewer](https://github.com/breakyuna/EsjzoneViewer) 获取。

<a id="acknowledgements"></a>
## 🙏 致谢

感谢原作者 [DeeChael](https://github.com/DeeChael) 奠定项目基础，感谢 [breakyuna](https://github.com/breakyuna) 维护 Android 源项目，感谢所有参与开发、测试与反馈的贡献者。

同时感谢 [SwiftSoup](https://github.com/scinfu/SwiftSoup) 以及 SwiftUI、AVFoundation、MediaPlayer、WebKit、SafariServices、ImageIO、CryptoKit、Security 等 Apple 框架。

## 📄 许可证

本项目采用 **GNU General Public License v3.0**，完整文本见 [LICENSE](LICENSE)。项目保留原始版权与许可证信息，第三方依赖各自遵循其开源协议。

应用内可在 **我的 → 关于与开源许可** 中离线查看本项目与第三方依赖的来源及许可说明。
