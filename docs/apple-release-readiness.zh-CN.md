# Apple 发布就绪：按分发渠道检查

**[English](apple-release-readiness.md)** · 简体中文

Rivet 不能承诺苹果审核通过，也不能保证审核速度。本指南定义框架的预检能力、
证据边界和应用方的审核职责。正式提交前，必须重新核对
[苹果最新审核指南](https://developer.apple.com/app-store/review/guidelines/)。

## 先确定分发渠道

| 渠道 | Rivet 当前能力 | 尚需完成的发布验收 |
| --- | --- | --- |
| macOS 官网下载（Developer ID） | 已有 Developer ID 签名、公证、stapling 和 Gatekeeper 验证流程 | 使用正式发布凭据的 canary、真机干净安装、升级与恢复 |
| Mac App Store | 已有 SwiftUI/AppKit 桌面宿主，**尚无通过验收的商店归档/提交流程** | Xcode/商店签名、App Sandbox、商店更新、必要的 StoreKit 和实际商店安装 |
| iOS/iPadOS App Store | 已有 companion 与可移植 runtime 基础，**尚不能生成和签署独立 iOS 应用** | 无受限 JIT 的 Release 真机嵌入、预打包业务代码、签名、沙盒、生命周期和商店提交 |
| watchOS | 已有 WatchConnectivity relay 与 SwiftUI 基础 | 产品 Watch 应用、设备配对、打包、签名和审核 |

整个产品组合目前的 Mac 首选发布路径为 Developer ID 官网直接分发，
而不是自动转入 Mac App Store。参见
[全局分发政策](https://github.com/turlamai-labs/turlamai.github.io/blob/master/docs/DISTRIBUTION.md)
与 Rivet [生产签名说明](production-signing.md)。

## 运行构建产物预检

在 Rivet 仓库中，对**实际生成的 macOS .app** 执行：

```bash
raco rivet apple-review --channel developer-id --app dist/MyApp.app --json
# Mac App Store 仅是风险分类，不会产生可上架的商店归档：
raco rivet apple-review --channel mac-app-store --app dist/MyApp.app --json
python3 .github/scripts/test-apple-review-preflight.py
```

命令通过已安装的 Rivet CLI 调用打包在 `rivet-cli` 中的 Python 3 标准库扫描器；
应用项目不需要复制本仓库的 `.github` 目录。机器缺少 Python 3 时会报告
`needs-evidence`，绝不冒充预检成功。

这个只读脚本不需要开发者密钥。它检查 Info.plist、应用主可执行文件、
Bundle ID、隐私清单的基本结构；在 macOS 上还检查真实代码签名、
签名后的 entitlements、沙盒、调试权限与有风险的 hardened runtime 例外。
它**不能**替代 SDK/API 使用理由审查、隐私声明、商业方案、真机行为、商店
上传或用户体验验收。

JSON 协议版本是 `rivet.apple-review-preflight.v1`，包含 `blockers`、
`warnings`、`unverified`、`manual_review` 和 `status`。退出码 0
仅代表机器可执行的检查通过；1 表示发现阻塞；2 表示缺少关键平台证据。
任何一种结果均不表示苹果已经批准应用。正式 Developer ID 产物还应执行
`raco rivet verify --production` 检查公证票据与 Gatekeeper。

## 已声明的 macOS entitlement 策略（issue #358）

macOS 打包器不再硬编码 entitlements。Rivet 现在携带按渠道、按架构声明
的清单（`raco rivet entitlements --json`，schema
`rivet.macos-entitlements.v1`），并严格按声明的键集合签名：

- **Developer ID / ad-hoc 开发，arm64**：仅
  `com.apple.security.cs.allow-jit`。2026-11-02 完成鉴定：打包应用以
  hardened runtime（`--options runtime`）重签后，仅凭该键即可启动内嵌
  Racket CS 并通过打包启动冒烟；Apple Silicon 上**不再需要**更宽的
  `allow-unsigned-executable-memory`。CI 每次运行都会以 hardened 重签并
  端到端演练内嵌运行时来复证。
- **Intel 版 macOS**：2026-12-24 起不再构建，没有 x64 策略；`raco rivet build`、`doctor` 和 `package` 在 Intel Mac 上直接拒绝。历史：此前在等效的 Intel 探针完成
  `allow-jit` 鉴定之前一直保留
  `com.apple.security.cs.allow-unsigned-executable-memory`，但该探针从未执行；此前的
  hardened CI 门禁曾在 Intel 上覆盖声明的权限集合。
- **mac-app-store / ios-app-store**：尚无鉴定过的策略。请求这些渠道会
  fail closed（`raco rivet entitlements`、打包、production verify 均拒绝），
  不会在别的旗号下静默复用 Developer ID 集合。

`raco rivet verify --production` 双重 fail closed：打包应用必须是
hardened runtime 签名，**且**实际 entitlements 与声明清单完全一致——
多出的键或缺失的键都会拒绝发布。`--dev-overlay` 模式在声明键之上追加
`disable-library-validation`；该豁免是 **ad-hoc 开发签名专用**（ad-hoc
应用否则无法加载同样 ad-hoc 的内嵌框架：AMFI "different Team IDs"），
永不进入分发清单；换用真实 Developer ID 凭据后框架与应用同属一个
Team ID，该豁免既无必要也不会生成。

预检仍会对实际签名的 hardened 例外告警——包括已鉴定的
`allow-jit`——因为最小权限审查与渠道鉴定独立于打包器默认值。

## Rivet 框架应承担

- 编译并打包全部可执行业务模块与签名依赖，禁止在审核后下载 Racket
  源码、字节码或插件来增加新功能；参考
  [2.5.2 条款](https://developer.apple.com/app-store/review/guidelines/#software-requirements)。
- 在**真实 iOS 设备的 Release 版本**验证嵌入式 Racket 不依赖受限 JIT
  或非法可执行内存。macOS 编译通过、iOS companion 测试通过都不算此项验收。
- 区分 Developer ID、Mac App Store 与 iOS 的签名、更新和发布渠道。
  不可把官网自动更新器或 Permit 自有授权码界面原样带入 Mac App Store。
- 向产品验收暴露 entitlements、沙盒数据目录、权限错误、隐私资源、
  打包依赖、原生无障碍和生命周期，并默认使用最小必要系统权限。

## 应用开发者必须承担

产品方需要核查 API/SDK 清单与隐私用途理由，提供真实的 App Privacy 信息、
隐私政策链接，测试权限请求、数据删除、更新恢复、账号、语言本地化，
以及适用时的 IAP 与购买恢复。
提交到 App Store Connect 时，提供能使用的审核账号或演示模式、
正常运转的服务、真实截图、测试设备与系统版本、功能说明；
依赖硬件的应用可能还需要真机演示视频。详见
[苹果审核材料指南](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review/)。

数字功能解锁应按[苹果支付规则及适用例外](https://developer.apple.com/app-store/review/guidelines/#business)
实施。Rivet 不负责选择产品的商业方案，也不代替 StoreKit。
如果没有真机和商店交付证据，状态必须仍为**未就绪**。
后续里程碑见[桌面收尾与移动端计划](desktop-closeout-mobile-plan.md)。
