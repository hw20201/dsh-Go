# dsh-Go 架构与代码地图

本文描述当前 fork 的入口和代码归属。源码与平台注册是事实来源；`docs/design/`、`docs/maintenance/` 与 `docs/testing/` 中保留的旧实现记录不能作为当前功能清单。

## 0. 当前边界与数据流

```text
Flutter: main.dart → DshApp → RootGate → HomeShell
                         UI → Riverpod state → DshClient
                                                ├─ DirectHost: HTTP + WebSocket
                                                └─ SSH: 本地转发 → 远端 DSH HTTP + WebSocket
                         MethodChannel/EventChannel → 平台原生能力
```

- Android 是远程客户端，不注册本机 DSH 引擎，不分发 PRoot/Linux 运行时。远程主机页只提供 DirectHost 与 SSH；Relay/P2P/TURN/WebRTC、Remote 登录与扫码配对入口已移除。
- 保留聊天、审批与提问、子代理、工作区、文件、终端、模型与插件管理、DS Bot、分享回放、ASR、像素宠物、工坊、视频壁纸和自定义开屏视频音轨。业务功能取决于所连接主机的真实能力。
- 手机操控、Tavern、应用内社区、内嵌官方 Web 界面、AI 通话、TTS 与伙伴房间已退役。用于其他功能的 WebView、媒体与文件通道仍保留。
- 彩蛋徽章、Star 认证/求 Star 和启动/操作 Cue 音效已移除；触感、系统通知声与媒体音轨保留。
- iOS 与 OH 的原生本机引擎及运行时实现保留，见 §3.2 和 §3B。当前共享首页没有 Android 式安装/自动启动引擎流程，保留引擎代码不等于承诺任一构建已完成本机运行验收。

## 1. 仓库地图

| 路径 | 当前职责与入口 |
|---|---|
| `app/lib/` | Flutter 界面与 Riverpod 状态；`main.dart`、`app.dart`、`ui/shell/root_gate.dart` |
| `app/android/` | Kotlin 宿主与系统通道；`DshFlutterEngine.kt` 集中注册，`MainActivity.kt` 处理 Activity 生命周期 |
| `app/ios/` | Swift 宿主、系统通道、可选引擎/guest 与宠物 PiP |
| `app/ohos/` | ArkTS 宿主；`entry/src/main/ets/entryability/EntryAbility.ets` 注册通道 |
| `packages/dsh_client/` | 纯 Dart HTTP/RPC/mux 客户端与聊天事件 reducer；入口 `lib/dsh_client.dart` |
| `packages/dsh_remote/` | 保留的纯 Dart 协议/工具包；SSH 与 DirectHost 仍有共享消费者，App 不再装配它的 Relay/WebRTC 链 |
| `packages/dartssh2/` | vendored dartssh2 与压缩补丁；来源见 `VENDORED.md` |
| `runtime/ios/`、`runtime/ohos/`、`runtime/media/` | iOS/OH 运行时与共享媒体实现，不是 Android 引擎安装包 |
| `sdk/plugin-kit/`、`examples/plugins/` | 原生插件 SDK、schema、教程输入与示例 |
| `tooling/` | 工具链、APK/iOS/OH 构建与验证入口 |
| `docs/guide/` | 用户指南输入；普通版和 Harmony 版均有中英版本 |
| `.github/workflows/`、`.agents/skills/` | CI 与仓库工作约定 |

## 2. Dart 入口与状态所有权

### 2.1 启动与外壳

`app/lib/main.dart` 载入语言、开屏和平台路径，注册许可并创建唯一的 `ProviderScope`。`app.dart` 管理 MaterialApp、主题、语言、性能与开屏层；`ui/shell/root_gate.dart` 恢复保存的主机、分派首次引导或 `HomeShell`，不自动安装本机引擎。

`ui/shell/home_shell.dart` 组合聊天、会话抽屉、右侧快捷面板和自适应布局。二级页通常使用 `ui/shell/page_frame.dart` 的 `AppPage`。设置索引在 `ui/settings/index/spots.dart`，深链在 `links/page_links.dart`；新增入口须核对两处及 `ui/features/feature_catalog.dart`，不能只写一个孤立页面。

### 2.2 主要 owner

以下路径相对 `app/lib/`。跨页状态由对应 Notifier 管理，UI 经 notifier 方法修改。

| 功能 | 入口与 owner |
|---|---|
| 保存主机与当前主机 | `state/hosts_state.dart`：DirectHost/SSH 配置与安全存储引用；历史 relay 标识仅供解码 |
| 连接装配 | `state/connection_state.dart`：`hostLinkProvider`、`remoteConnectionProvider`、`activeConnectionProvider`；销毁时关闭 link/client |
| DirectHost | `remote/direct/direct_link.dart`、`direct_host_config.dart`；HTTP/WS、登录令牌、会话 Cookie、可选 Basic Auth |
| SSH | `remote/ssh/ssh_link.dart`、`ssh_transport.dart`、`remote_bootstrap.dart`、`local_forward.dart`；主机指纹、托管/只连接及转发 |
| 对话与会话列表 | `state/chat_state.dart`、`state/sessions_state.dart` → `dsh_client` 的会话 API、mux 和 `ChatTranscript` |
| 设置与凭据 | `state/settings_state.dart`、`remote/secret_store.dart`；普通配置与安全存储分开 |
| 插件与原生卡片 | `state/plugins_state.dart`、`plugins/native/`、`plugins/seams/`；按主机实际能力提供 |
| Bot | `ui/bots/` 与 Bot 状态；消息、图片/文件、权限由对应主机与 Bot API 确认 |
| 更新 | `state/update_state.dart`、`update/`；下载、校验、确认安装与特权配对 |
| ASR | `voice/`、`ui/chat/voice/`、语音设置；录音、识别、流式预览，不含 AI 通话/TTS |
| 宠物与工坊 | `pets/`、`ui/pets/`、`workshop/`、`ui/workshop/`；共享媒体/WebView 消费者仍保留 |
| 外观与反馈 | `performance/`、`wallpaper/`、`launch/`、`feel/`；视频音轨与系统通知声不属于已删 Cue 音效 |
| 其他工作功能 | `ui/terminal/`、`ui/files/`、`ui/workspace/`、`ui/agents/`、`ui/session/`；复用当前连接 |

### 2.3 维护约束

- `ui/` 外不新增对 `ui/` 的依赖；导入方向守卫在 `app/test/arch/import_direction_test.dart`。
- 聊天事件经单一 reducer 折叠；修改行缓存或流式布局时核对 `ui/chat/chat_rows.dart`、`chat_rows_cache.dart` 与相应测试，避免把全量聊天状态的重建扩散到外壳。
- `ui_config/` 负责 `ui.json` 解析与消费者接线，改 schema 不代表 UI 自动生效。
- 文案改 `app/lib/l10n/parts/` 中英输入，指南改 `docs/guide/` 四版输入，再由生成器同步；不手改生成物。命令见 `CONTRIBUTING.md`。

## 3. 原生层

### 3.1 Android

入口为 `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/DshFlutterEngine.kt`。它复用 `dsh-main` FlutterEngine，集中注册 App 自有插件；Android 本机 `RuntimePlugin` 和 phone/speech/companion 专属服务不再注册。

| 原生目录/通道 | 当前职责 |
|---|---|
| `runtime/BackgroundPlugin.kt`、`dsh/background` | 电池优化、厂商后台设置、远程保活状态与定位等共享能力；不提供引擎安装/启动 |
| `update/`、`dsh/update`、`dsh/update-shell` | APK 更新与 Shizuku/ADB 配对、状态及特权安装；不恢复通用手机命令执行器 |
| `voice/`、`dsh/voice` | 语音输入、WAV 录音与流式 ASR PCM；无 TTS/AI 通话或神经判停模型 |
| `pet/`、`notify/` | 像素宠物浮层、通知和动作回调；系统通知声保留 |
| `media/`、`nativemedia/`、`nativefiles/`、`files/`、`web/`、`islands/` | 保留文件、插件媒体/预览、Web 文件与岛接口；不能因官方 Web UI 退役删除这些共享消费者 |
| `feel/`、`launch/`、`icons/`、`shortcuts/` | 触感、开屏视频及其音轨、图标和系统快捷入口 |
| `performance/`、`diagnostics/`、`share/`、`links/`、`usage/` | 性能、诊断、系统分享、深链与匿名统计 |

Android ASR 由 sherpa-onnx 的 C API 和 ONNX Runtime 1.27.0 C 库提供。原 Java Maven ORT、Silero VAD 与 smart-turn 判停模型已退役；不能据此删去 ASR 仍需的 C 库或许可。

`app/lib/runtime/runtime_bridge.dart` 的 Android `supportsLocalRuntime` 为 false，共享后台能力另走 `dsh/background`；缺失本机引擎方法必须返回不可用，不能伪装引擎运行。

### 3.2 iOS

`app/ios/Runner/DshPlugin.swift` 注册文件、通知、语音输入、触感、媒体、开屏等通道；`EngineChannel` 按 `isBundled` 决定注册引擎还是静默事件占位。NodeMobile、本机运行时与可选 guest 的实现仍在 `runtime/ios/`、`tooling/ios/` 和 iOS 工程中。

`IOSNativeToolsBridge.swift` / `IOSNativeToolConsent.swift` 保留浏览器与系统工具共享桥；它们不恢复已删 phone/XCTest 操控、通话/TTS 或伙伴房间。像素宠物 PiP 保留。以 `app/ios/README.md` 和 `tooling/ios/CHANNEL_COVERAGE.md` 核对具体平台实现；编译通过不能替代签名、后台、麦克风和真机行为验收。

## 3B. 鸿蒙宿主层（ArkTS）

鸿蒙共用 `app/lib/`，宿主入口为 `app/ohos/entry/src/main/ets/entryability/EntryAbility.ets`。它注册 `RuntimePlugin`、语音输入/流式识别、文件/媒体、通知、开屏视频、快捷方式等插件，并向各 owner 转发生命周期。

`app/ohos/.../ets/runtime/` 与 `runtime/ohos/` 保留 Node 宿主、虚拟进程、运行时安装与生命周期实现；`runtime/ohos/package/compose-runtime.py` 负责组成。它们不依赖 Android PRoot，也不等于具备 Android 无障碍或跨 App 浮层权限。phone/伙伴房间/通话专属注册已退役；共享媒体与岛接口继续使用。

- 平台差异按 `state/android_features.dart` 的实际功能判断；iOS 和 OH 的 `androidSystemFeaturesProvider` 都为 false，不能把 false 当成 OH 专属条件。
- 原生实现与构建说明见 [鸿蒙设计目录](design/harmonyos/README.md) 和 `app/ohos/README.md`；其中历史方案与当前入口不一致时，以实际注册为准。
- 本机引擎代码和原生能力保留不代表已在真机验收。严格 ArkTS、真实 SDK 链接、HAP 签名和真机行为应分别记录。

## 4. 包

### 4.1 dsh_client（连接层）

```text
DshConnection      单个 Host 的物理连接：launch-token → cookie、Host 头、HTTP/WS upgrade
  └─ DshCarrier    传输抽象；默认 DshHttpCarrier（POST /api/<endpoint> + WS）
       ├─ DshRpc     unary Typert 调用（{type:client-request,rpcId,method,payload}）
       └─ DshMux     /api/remote.mux 逻辑流 + $events ready 世代 + 重连退避
            └─ DshClient  会话/提示/审批/模型/工作区/插件/终端…（27 个 *_api.dart extension）
                 └─ ChatTranscript  $events → 聊天条目 reducer
```

- 业务/网关错误：**HTTP 200 + `result.ok:false`**；只有传输拒绝用 4xx。
- 错误类型 `DshRemoteException`（Host 决定）vs `DshCarrierRefusedException`（管道故障）要分清。
- 没导出的内部件：`background_session_read`、`rpc_envelope` 等只供 `lib/src/` 内部 import（barrel 头注释只列 5 层，不列它们）。

### 4.2 dsh_remote 与 dartssh2

`packages/dsh_remote/` 保留独立的纯 Dart 协议实现及其许可；App 的 SSH/DirectHost 还有共享类型、校验或错误消费者。该包留在源码不代表 App 仍暴露 Remote 登录、Relay/WebRTC 或 session-transfer 入口。`packages/dartssh2/` 是 SSH 的 vendored 依赖，修改和来源按包内说明维护。

## 5. 协议与数据流

### 5.1 一次对话

```text
UI 输入 ─> ChatController.send() ─> DshClient.prompt(sessionId, text)
                                    │ POST /api/session/prompt（RPC 信封）
引擎 ─> $events 流 ─> DshMux ─> DshClient.watch(sessionId) ─> ChatTranscript.apply() ─> ChatState ─> UI
         （快照 + 连续 seq 事件 + assistant-stream 增量；断线重连后重开 follow 并重新快照）
```

- 审批/提问：引擎发 `approval/request`/`user-questions/request`，客户端经 `$events/result` 应答；
  断线重连后按同一 `eventId` 重投，已结算的不重放。
- 发送结果未知（连接中断）：同一内容重发复用 requestId，由 Host 去重。
- `watch()` 保证：每世代先快照；durable 事件 seq 严格连续；assistant revision 跳跃强制重同步；
  连续 6 次瞬时失败结束；401/403 等下一次登录。

### 5.2 RPC 与 mux

- RPC：`POST /api/<namespace>/<method>`，body `{type:"client-request",rpcId,method,payload:{args}}`；
  响应 `{type:"server-response",rpcId,result:{ok,value|error}}`。
- mux：WebSocket `/api/remote.mux`；每世代先开 `$events` 流，首帧必须 `ready`；
  帧词汇 `open/item/end/cancel`（上行）、`item/end/error`（下行）。跨 socket 不重放任何东西。

### 5.3 插件与主机边界

原生卡片与插件配置由当前主机的 API 和能力协商提供，App 不把本地配置当成主机成功答复。相关入口在 `plugins/native/`、`plugins/seams/`、`state/plugins_state.dart` 与 `packages/dsh_client/`。修改协议时，同时核对消费者、宿主桥和旧主机降级；不要沿用历史 `/companion` 或 Android rootfs 注入说明。

### 5.4 打包

Android `app/android/app/build.gradle.kts` 定义 `arm64`（`arm64-v8a`）和 `x64`（`x86_64`）两种 ABI flavor，当前 `minSdk=26`、`targetSdk=28`，发行目标为侧载 APK。`tooling/build-apk.sh` 是构建入口，版本名来自 pubspec/参数，versionCode 按构建分钟生成；Android 不再读取 `runtime/out/<abi>` 或分发 Linux rootfs。

iOS/OH 引擎仍按各自工程与运行时组成脚本构建，不能复用已经移除的 Android PRoot 打包链。任何依赖裁剪都要对最终产物核对库、资产、许可和实际消费者；源码静态检查不能证明 APK/HAP/IPA 已排除某个组件。

## 6. 改动导航与验证边界

| 改动面 | 先看 |
|---|---|
| 聊天、工具卡、流式布局 | `ui/chat/`、`state/chat_state.dart`、[渲染设计](design/rendering.md) |
| 连接和认证 | `state/hosts_state.dart`、`state/connection_state.dart`、`remote/direct/`、`remote/ssh/`、`packages/dsh_client/` |
| 设置与深链 | `ui/settings/index/spots.dart`、`ui/settings/settings_pages.dart`、`links/page_links.dart` |
| 插件与 SDK | `plugins/native/`、`plugins/seams/`、`sdk/plugin-kit/`、`docs/plugins/` |
| 语音输入/ASR | `voice/`、`ui/chat/voice/`、[流式 ASR](design/streaming-asr.md) |
| Android 更新 | `state/update_state.dart`、Kotlin `update/`、[安装设计](design/self-update-installation.md) |
| iOS/OH 系统能力 | 各平台注册入口、同名 Dart channel、平台 README 与通道合同 |
| 许可与资源 | `THIRD_PARTY_NOTICES.md`、`ui/common/third_party_licenses.dart`、`ASSETS.md`、pubspec 及最终产物 |
| 文案/指南 | `app/lib/l10n/parts/`、`docs/guide/`；由现有生成器同步，不手工编辑输出 |
| 打包/CI | `tooling/build-apk.sh`、`.github/workflows/`、[发布说明](release.md)、`CONTRIBUTING.md` |

验证按实际改动选择，完整命令见 [CONTRIBUTING.md](../CONTRIBUTING.md)。源码阅读、静态检查、单测、平台编译和设备行为是不同证据：没有运行的检查必须写明，不能把缺 SDK 的跳过算通过。

- Flutter 和纯 Dart 包用各自的 analyze/test 入口；协议修改核对所有消费者与旧主机兼容。
- 更新安装、后台连接、麦克风、通知与宠物/视频实际行为需对应设备验收。
- iOS/OH 本机引擎要分别验证其原生构建、运行时组成及签名安装，不能从 Android 结论外推。
- 文案与指南分别使用 `app/tool/l10n_merge.py` 和 `app/tool/guide_sync.py`，SDK 使用其同步脚本；生成与检查由负责集成的人统一执行，避免覆盖并发编辑。

## 7. 文档索引

用户入口以 `docs/guide/` 四版指南为准；当前代码入口以本文和源码注册为准。`docs/design/` 是专题设计，`docs/maintenance/` 是维护合同与迁移记录，`docs/testing/` 是特定版本验证记录；含退役功能的旧文档保留历史用途，不表示当前 App 仍分发该功能。宠物包、插件和平台实现另见 `docs/pets/`、`docs/plugins/`、`docs/design/harmonyos/` 与平台 README。
