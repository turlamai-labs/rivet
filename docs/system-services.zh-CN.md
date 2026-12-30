# 系统服务

[English](system-services.md) · **简体中文**

商业桌面能力位于 `rivet/system` 和原生平台适配器中，而不是 RVT1。这个边界让嵌入式传输
保持小巧，并让 UI 线程和生命周期所有权显式化。

## 共享 API

`rivet/system` 导出单实例获取与激活路由、系统通知、托盘/菜单栏配置、登录/自启动控制、
安全二进制秘密存储、原子 JSON 设置、结构化日志，以及提供方中立的崩溃报告钩子。

生成的原生宿主直接调用第一方 Swift/C++ 系统库，运行在拥有该操作的 UI 或生命周期线程上。
它们不会把 Racket 过程安装到嵌入运行时，系统服务也不扩展 RVT1。Racket 侧提供方和无头测试
可以参数化 `current-system-adapter`；没有提供方时，Racket 便捷过程会明确失败，而不是静默
使用不安全存储或假通知。

### 跨平台全局快捷键

每个适配器都通过相同的回调形状报告激活——快捷键 id、平台毫秒时间戳和激活 token（仅 portal
平台；其他平台为空）——因此宿主共享同一条分发路径。直接注册平台（macOS、Windows）使用
共享的触发器语法：大小写不敏感的 `'+'` 分隔修饰键（`ctrl|control`、`alt|option`、
`shift`、`cmd|command|meta|super|win`）和恰好一个键（`a`–`z`、`0`–`9`、`f1`–`f24`、
`space`、`tab`、`enter|return`、`escape|esc`、`backspace`、`delete|del`、`insert`、
`home`、`end`、`pageup`、`pagedown`、方向键和常见标点名称）。两个适配器都拒绝重复 id 和
重复的生效触发器。Linux 有意不同：Wayland 没有全局 grab，因此绑定走合成器的 portal 提示，
最终触发器由合成器拥有。

### 跨平台剪贴板

原生适配器契约有意只支持纯文本：读取最新文本、用文本替换剪贴板、观察所有权/内容变化。
内嵌 NUL 字符会被拒绝，因为 Win32 和 GTK 表示以 NUL 结尾。剪贴板没有文本表示时，变化回调
不接收值。原生对象属于创建它的 UI 线程；对象销毁时观察停止。

Linux 异步读取，因为 Wayland 按需从当前所有者传输剪贴板内容。因此其回调还携带错误字符串，
把“不是文本”与传输失败区分开。Windows 和 macOS 读取是同步平台调用。快于观察者消费速度的
变化可能被合并；这是状态通知，不是无损历史流。

### 跨平台原生文件对话框

每个桌面适配器都暴露第一方打开、保存和文件夹选择对话框，支持文件扩展名过滤和可选的打开
多选。取消是正常的空结果；实际平台或传输失败仍可区分。对话框属于 UI 线程，可挂到原生应用
窗口作为 parent。

适配器只返回本地文件系统路径。Windows 使用 Common Item Dialog
（`IFileOpenDialog` / `IFileSaveDialog`），macOS 使用异步 `NSOpenPanel` /
`NSSavePanel`，Linux 使用 GTK4 `GtkFileDialog`（GTK 4.10+），在可用时委托给桌面 portal。
如果提供方返回非本地资源，Linux 会报告明确错误，而不是把其 URI 假装成文件系统路径。

已合入主分支的 macOS 和 Linux 适配器支持应用主动取消：

- macOS：取消正在等待 `RivetFileDialogs.openFiles` 或 `saveFile` 的 Swift Task。预取消直接返回空结果；面板在 MainActor 上取消，迟到的 AppKit 回调不会重复恢复 continuation。
- Linux：使用接受调用者持有的 `GCancellable*` 的重载。GTK 在操作未完成时保留该 token；取消返回空结果和空错误字符串。回调在所属 GTK 主上下文交付（预取消可能同步完成）。

取消不代表文件系统操作回滚、严格实时截止时间或父窗口销毁时自动取消。宿主需要明确管理 UI 所有权及关闭顺序。Windows 对应的取消 API 正在 PR #528 中验收，原有同步接口仍然受支持。

## Windows

`platform/windows/system` 使用第一方 Win32 表面：

- 命名 mutex 用于进程唯一性；
- 命令行激活，用于 MSI 注册的 URL scheme 和文件关联。MSI 使用 `Scope="perMachine"`，因此协议与文件处理器必须注册到 `HKLM\\Software\\Classes`，而非提升权限的安装进程所对应的 HKCU，卸载时应由 MSI 清除；
- 生成的 WinUI 3 宿主和 Taskboard 示例现在在创建窗口前调用 `ActivationArguments()`，
  将最新 64 条非空 Unicode 参数（单条最多 4096 个 UTF-16 码元）保存到窗口的
  `ActivationInbox`。产品代码必须显式调用 `TakeActivationArguments()` 并验证后才映射到
  经过授权的类型化 RPC。父 PR **仅支持新进程启动参数接收**；后续堆叠的**实验性 AppLifecycle 方案**利用产品唯一
  标识键和 `AppInstance.FindOrRegisterForKey` / `RedirectActivationToAsync`，尝试把第二实例
  的 Launch/File/Protocol 参数送达主实例 WinUI dispatcher 的有界队列。主实例在创建第一个窗口之前另设有界的 App 层队列，先收到的重定向事件会在窗口创建后按顺序转交，不因窗口未就绪被直接丢弃。CI 对普通打包可执行文件及 **MSI 安装后的可执行文件** 都执行双进程启动，要求第一个实例
  的原生队列恰好接收一次预期 URI，且原进程仍运行。此验收**不能替代** ShellExecute 的
  已注册 URL/文件关联测试，也未验收产品定义的类型化 Racket RPC；
- `Shell_NotifyIconW` 用于托盘存在和通知气泡，另有 `TrayController` 拥有窗口 subclass、
  原生弹出菜单、命令路由和 `TaskbarCreated` 恢复；
- `GlobalShortcuts` 基于 `RegisterHotKey`：每个实例一个 message-only 窗口，`WM_HOTKEY`
  分发到共享激活回调形状。`ParseTrigger` 实现跨平台触发器语法；在泵送窗口消息的线程
  （生成宿主中的 WinUI 线程）注册和注销；
- `Clipboard` 基于 `CF_UNICODETEXT`，使用 message-only owner 窗口和
  `AddClipboardFormatListener` / `WM_CLIPBOARDUPDATE` 观察；
- `FileDialogs` 基于 Common Item Dialog，包括打开多选、文件夹选择、保存建议和扩展名过滤；
- 当前用户的 `Run` 注册表值用于可选自启动；
- Windows Credential Manager（`CredWriteW`/`CredReadW`）用于秘密；
- `SetUnhandledExceptionFilter` 和 `RegisterApplicationRestart` 作为底层崩溃/重启钩子。

宿主拥有窗口句柄，并在其 WinUI 线程接收托盘回调。只有宿主有意拥有全部消息路由时才使用
底层 `TrayIcon`。常规托盘常驻宿主使用 `TrayController`：传入本地化 `TrayMenuItem` 标签和
应用回调，并在其 `HWND` 之前销毁 controller。controller 安装/移除 `SetWindowSubclass`，
Explorer 重启后恢复图标，在 `TrackPopupMenu` 之前调用 `SetForegroundWindow` 以便外部点击
关闭弹窗，并且只路由自己的菜单命令标识符。回调异常绝不会穿过 Win32 消息过程展开。参考
Taskboard 是可执行配方。

应用可以把内置崩溃回调替换为 Crashpad、Sentry、私有端点，或完全不上传；Rivet 不绑定任何
提供方。

## macOS

`RivetSystem` 使用 AppKit 和 Apple 系统框架：

- 放在 Application Support 下的持久 `flock` 单实例锁，并同时持有旧版 Caches 路径的兼容锁，在旧 Caches 锁文件未被删除的情况下防止升级前后的宿主同时成为主实例；如果旧版进程仍在运行但缓存锁文件已被删除，旧版无法识别新的持久锁。进程退出或崩溃时操作系统释放这两个锁；不要主动删除正在使用的锁文件，缓存条目被清理后新版宿主仍受持久锁保护；
- SwiftUI `onOpenURL` 加随包 `CFBundleURLTypes`/`CFBundleDocumentTypes` 元数据；
- `UNUserNotificationCenter`；
- `NSStatusItem` 用于菜单栏 UI；
- `RivetGlobalShortcuts` 基于 Carbon `RegisterEventHotKey`：直接注册，使用共享触发器语法
  和回调形状，激活在主线程事件循环上。`parse(_:)` 通过 Carbon 常量映射 ANSI 虚拟键码——
  这些码跟随物理 QWERTY 布局而非字母表——并公开用于测试和触发器渲染；
- `RivetClipboard` 基于 `NSPasteboard`，在主 run loop 轮询 `changeCount`（AppKit 不发布
  pasteboard 变化通知）；
- `RivetFileDialogs` 基于异步 AppKit 打开/保存面板，可选择性作为 supplied `NSWindow` 的
  sheet 呈现；
- `SMAppService.mainApp` 用于登录项注册；
- Security.framework Keychain generic-password 条目；
- 在 main actor 上运行的 URL/文件激活路由：注册原生回调前缓存最新 64 条事件，注册后按接收顺序交付，超限丢弃较早事件并通过 `droppedURLCount` 计数。生成的 SwiftUI 宿主直接把 `onOpenURL` 接入有界的 `AppModel.activatedURLs`，不依赖视图启动任务或已安装 Rivet 包中的新版路由器 API；但**不会自动调用后端 RPC**；产品需在后端就绪后自行校验事件并路由到产品定义的类型化 RPC。

macOS 会按操作系统要求询问通知和登录项同意。代码不得把拒绝当作崩溃。

`UserNotifications` 只对带应用标识符的已打包 `.app` 可用。`RivetNotifications.isAvailable`
报告运行进程是否具有该身份。因此 `.rivet/stage/RivetHost` 等开发可执行文件从
`requestAuthorization()` 返回 `false`，`show(...)` 抛出可捕获的
`RivetSystemError.notificationsUnavailable`，而不是进入 `UNUserNotificationCenter` 并触发
Objective-C 异常。

## Linux

`platform/linux/system` 使用第一方 Linux 桌面表面，按与其他平台相同的独立性规则选择：

- 抽象命名空间 Unix socket 用于单实例 lease；secondary 通过该 socket 把激活参数转发给
  primary；
- `ActivationArguments()` 从 `/proc/self/cmdline` 读取安装器注册的 URL scheme 和文件关联
  负载；
- 生成的 GTK4 宿主和 Taskboard 示例使用 `G_APPLICATION_HANDLES_COMMAND_LINE`，
  在主进程的 GTK 主上下文接收首次启动参数，以及会话总线可用时从第二次启动转发来的参数。
  `ActivationInbox` 最多保存 64 条非空且不超过 4096 字节的参数，记录超限拒绝和队列溢出，
  由产品代码显式 `take()` 后校验、路由。两类宿主都以生成的 `rivet_app::kIdentifier` 作为 GApplication ID，避免不同 Rivet 产品争用写死的 `dev.rivet.host` 激活入口。**本次只实现原生接收**，不会自动执行未经校验的 Racket RPC；
  Linux 文件/MIME 注册和实际安装包的端到端激活尚未通过验收；
- 会话总线上的 `org.freedesktop.Notifications`（GDBus），带稳定通知 id 以支持标记替换；
- `GlobalShortcuts`——异步 `org.freedesktop.portal.GlobalShortcuts` 会话 API。`support()`
  暴露 portal 版本，`bind(...)` 在不阻塞 GTK 主上下文的情况下报告 bound、cancelled、
  unavailable 和 failed 结果，激活回调保留合成器时间戳和激活 token。最终快捷键由合成器
  拥有，可能替换或拒绝应用偏好的触发器。Rivet 不回退到 `XGrabKey`；没有该 portal 的会话
  上的应用可以暴露既有的单实例激活命令（例如可执行的 `--toggle` 动作），让用户在合成器
  设置中绑定；
- `Clipboard`——在宿主的 GTK 主上下文上进行 GTK4/GDK 文本读取、写入和 `changed` 观察；
  能力发现只有在交互式显示初始化后才报告它；
- `FileDialogs`——GTK4 原生打开/保存/文件夹选择器，带 portal 委托、过滤、多选和主上下文
  上的异步完成；
- `TrayIcon`——org.kde.StatusNotifierItem 加 com.canonical.dbusmenu 菜单，通过会话总线
  （GDBus）。这是显式 opt-in，不是适配器默认行为：桌面托管依赖合成器（GNOME 只有通过
  AppIndicator 扩展才托管，KDE 原生支持），因此应用检查 `TrayIcon::available()`（或
  `tray` 能力）后决定。图标、tooltip 和扁平菜单（带标签项、分隔符、enabled 状态）原地
  更新；watcher 在重新出现时重新注册，因此 GNOME Shell 重启和扩展重载不会让运行中的进程
  丢失图标。方法和菜单回调在构造图标时的 thread-default 主上下文上运行——对 GTK 宿主
  就是主循环线程；
- `$XDG_CONFIG_HOME/autostart` 下的 XDG autostart 条目；
- 通过 libsecret 的 Secret Service 提供方（GNOME Keyring、KWallet bridge）用于二进制秘密；
  libsecret 存在时能力被编译进来，只有在提供方可达时才在运行时报告；
- `sigaction` 致命信号钩子，向 XDG state 目录下的文件追加预格式化说明（信号编号加重启
  参数）。

`rivet::system::Capabilities()` 报告运行会话实际提供的能力；缺少会话总线、Secret Service
提供方或 libsecret 构建时会在调用时明确失败，而不是静默降级。

只有在嵌入 backend 的 `start()` 完成 Hello 握手之后才安装
`rivet::system::InstallShutdownHook`。`racket_boot` 在启动期间建立 Racket CS 信号处理；
过早安装应用钩子会让该初始化替换它，把 `SIGTERM` 变成 backend break，而 GTK 主循环仍然
存活。生成的宿主和参考 Taskboard 强制这个顺序，deb 生命周期门禁会向已安装应用发送真实
`SIGTERM`。

Linux 集成二进制自检适配器（`RivetIntegration --system`）：lease 获取和激活转发、autostart
条目和崩溃钩子总会运行；通知、托盘和安全存储检查在会话缺少相应服务时自行跳过。一个独立的
封闭测试启动私有 D-Bus 会话和 mock GlobalShortcuts portal，然后校验发现、会话创建、绑定
结果和激活投递，不依赖特定 CI 桌面。

## 设置、日志与崩溃

`make-settings-store` 返回不透明句柄，读取 JSON 对象，并在共享进程内信号量和操作系统文件锁
下通过原子替换写入更新。操作会在事务内刷新，因此多个句柄和协作进程不会用陈旧缓存互相覆盖。
快照和存储的 JSON 树深度不可变；调用方无法在同步边界周围修改缓存状态。持久空 `.lock`
同级文件不携带事务状态。使用 `settings-ref`、`settings-set!`、`settings-remove!` 和
`settings-snapshot`。应用选择路径，通常是其平台 Application Support/AppData 目录
（Linux 上是 XDG state 或 config 目录下的文件）。秘密不属于设置；请使用安全存储。

`rivet-log` 向 `current-rivet-log-sink` 发出结构化记录；`make-rotating-log-sink` 是
可选的、有界的 JSONL 文件 sink，支持按大小轮转和私有权限；`make-crash-file-reporter` 把未捕获的 Racket 异常写成同样的有界记录。`call-with-crash-reporting` 记录
逃逸的 Racket 异常，并在重新抛出前调用 `current-rivet-crash-reporter`。原生致命钩子有意
保持最小：崩溃处理器必须避免分配和网络访问，然后让 helper 在下次启动时提交报告。

## 窗口几何持久化

生成的宿主在多次启动之间持久化窗口几何。WinUI 宿主保存常态矩形
（`GetWindowPlacement` 的 `rcNormalPosition`）和最大化标志，在窗口显示前用
`SetWindowPlacement` 一并恢复。GTK 宿主在窗口关闭请求时保存最后一次非最大化的
尺寸和最大化标志，并在激活时恢复——Wayland 下位置归合成器所有。SwiftUI 宿主让
AppKit 的 `frameAutosaveName` 把框架持久化进用户默认项。Windows 与 Linux 的
文档共用封闭的 `rivet::window_state` 模式
（`<roaming AppData | $XDG_STATE_HOME>/<identifier>/window-state.json`）；
无法解析的文档不恢复任何状态。

## 睡眠与唤醒

系统会在挂起前和恢复后告知有窗口的产品，每个平台都通过同一个形状的 helper
路由：一个 `void(bool sleeping)` 处理器——true 表示现在保存状态并暂停工作，
false 表示系统已唤醒。

| 平台 | 表面 | 线程 |
| --- | --- | --- |
| Windows | `rivet::system::PowerEvents` —— 消息窗口上的 `WM_POWERBROADCAST`（`PBT_APMSUSPEND`、`PBT_APMRESUMECRITICAL`/`PBT_APMRESUMEAUTOMATIC`） | 创建、设置处理器、销毁都在一个线程上；处理器在该线程运行，该线程必须泵消息 |
| macOS | `RivetPowerEvents` —— 主队列上的 `NSWorkspace.willSleepNotification` / `didWakeNotification` | 处理器在主线程运行 |
| Linux | `rivet::system::PowerEvents` —— 系统总线上的 logind `PrepareForSleep`（`org.freedesktop.login1.Manager`） | 处理器在默认主上下文派发，与 activation 收件箱和状态 relay 相同 |

产品配方：让 helper 存活整个进程生命周期，睡眠一步保存内存状态，唤醒一步重新
武装轮询或定时器。把广播当参考性信号——暂停工作，别开始新工作——因为操作系统不
保证通知与其他进程状态之间的顺序。WinUI 宿主把系统会话结束（注销/关机）汇入与
窗口关闭相同的有序后端停机；这里的睡眠/唤醒 helper 针对挂起，挂起不会结束进程。

## 打印文档

打印在每个平台都是产品配方案：产品把自己的文档渲染成 PDF（Racket 侧或产品自己的
原生代码），再把文件交给系统。Rivet 交付的是这个递交动作，不是渲染管线——文本排版
与分页属于产品。

| 平台 | 递交 |
| --- | --- |
| Windows | `rivet::system::PrintDocument` —— `ShellExecuteW` 的 `print` 动词：该文件类型的注册处理器（PDF 阅读器）执行打印；类型没有打印处理器时返回 false，产品回落为打开文档预览 |
| macOS | `RivetPrinting.printDocument(at:)` —— CUPS 的 `lpr`（`/usr/bin/lpr`，标准安装）把文件加入队列 |
| Linux | `rivet::system::print_document` —— PATH 上的 `lpr`，经 `g_spawn_async` |

三处都是异步——调用在任务入队后即返回，不等出纸——且三处都报告失败（无打印处理器、
无 `lpr`、队列不可达）让产品能回落。配方：渲染到临时 PDF，调递交，失败时改为打开
文档（预览 → 系统打印对话框）。
