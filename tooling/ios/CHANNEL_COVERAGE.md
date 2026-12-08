# iOS 原生通道核对

Flutter 的 `MethodChannel` 能编译通过，即使 iOS 没有注册同名通道。`test-channel-contract.py` 核对当前 Dart 通道集合、保留的 ASR/录音方法和 iOS 注册，还验证 App 与测试 target 的源码归属。手机操控、AI 通话/TTS 与伙伴小屋的通道已移除；像素宠物画中画、通知、远程连接、本机引擎和独立浏览器/系统工具保留。

以下是仍保留但没有同名 iOS 通道的能力：

| 通道 | 当前 iOS 路径 | 后续工作 |
| --- | --- | --- |
| `dsh/attachment-files` | OHOS 专用附件接口 | 无需移植；iOS 走自己的文件入口 |
| `dsh/authorized-workspaces` | OHOS 手机文件夹授权（系统目录选择与持久授权）；Dart 侧尚未接入界面 | 无需移植；iOS 的工作目录授权走自己的路径 |
| `dsh/dynamic_color` | 缺失时退回预设配色 | 壁纸取色未实现 |
| `dsh/media_video` | 缺原生解码/纹理；页面明确说明不可在 App 内播放，并保留相册保存与外部打开 | **仍需实现 iOS 视频预览** |
| `dsh/paste` | 仅 OHOS（`PasteReader.ohos`）：系统粘贴按钮；其他平台用 Flutter 剪贴板 | 无需移植 |
| `dsh/picture_shortcut` | 缺失时返回“不支持” | iOS 快捷方式用另一入口 |
| `dsh/secrets` | iOS 使用 Keychain 的 FlutterSecureStorage | 无需移植 OHOS 密钥接口 |
| `dsh/streaming_asr` | 仅 OHOS（`operatingSystemProvider == 'ohos'`）：系统流式识别做实时字幕；iOS 走 `dsh/voice` 与模型 | 无需移植 |
| `dsh/update` | Android 应用内安装器 | iOS 更新入口需单独设计，不能复用 APK 安装 |
| `dsh/update-shell` | Android APK 更新所需的 Shizuku/ADB shell 设置接口 | iOS 不使用 Android shell 安装器 |
| `dsh/web-files` | 仅 Android WebView 显式连接此选择器 | 核对 iOS WebKit 文件上传实际行为 |

同名通道的**方法**也需核对：`dsh/media` 的 `saveVideoFile` 已补成 iOS 相册写入（编译和静态契约已验证，实际相册写入尚未做）；`dsh/voice` 的 `streamingPcm` 仍缺少 iOS 原生实时 PCM 帧（调用方捕获失败后回退到原来的识别方式）；`dsh/pet_overlay` 保留像素宠物的状态推送、气泡提醒、启用/始终显示偏好和画中画入口，展示需求由 `active || alwaysShow` 决定。`dsh/notify/actions` 在 iOS 注册为空事件流，不属于缺失通道。

这个清单只证明通道注册与静态调用关系，不证明真实设备上的麦克风、播放、后台或 WebKit 行为。新增共享 UI 功能若调用原生通道，应核对 iOS 注册、每个方法的返回类型和真机路径。
