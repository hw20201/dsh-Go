# 端上流式识别后端

当前保留给语音输入的实时预览使用；AI 通话及其神经判停已退役。下文的 `call` PCM source 是保留的协议枚举，不代表存在通话入口。

## 接入

- `streamingAsrModelProvider`：`download/cancel/delete/refresh`，状态含下载字节进度、校验、就绪及错误。
- `streamingAsrManifestProvider`：可换下载源（`hosts`），固定 SHA256 仍生效。
- `streamingAsrProvider`：取得 `StreamingAsr`，先订阅 `events`，`await start(model)`，把 `Uint8List` PCM16LE 交给 `feed`。
- `streamingPcmCaptureProvider`：订阅 `frames`，再 `await start(StreamingPcmSource.call/dictation)`。
  它只打开 PCM 旁路，权限申请和原有录音的启停仍由调用方管理；不另抢麦克风。
- 正常收尾：结束原生录音和 PCM 旁路，再 `await asr.stop()`，等待 final。
  取消则 `await pcm.stop()` 后 `await asr.stop(finalize: false)`。模型删除会先停 PCM 与识别器，再等待下载写入结束。
- `StreamingAsrPartial` 是当前段的完整假设文本；`StreamingAsrFinal` 后模型 stream 重置，继续处理下一句。
  endpoint 的「已有输出后静音」为 1.0 秒，最长段 110 秒。推理和模型加载均在长期 Dart isolate。

`dsh/voice` 新增 `streamingPcm` 方法：`{source: call|dictation, pcmSession: int}` 开启；
`{pcmSession: int}` 停止对应旁路。`dsh/voice/events` 原 EventChannel 发送
`{type: pcm, bytes: Uint8List(640), rate: 16000, source, pcmSession}`。
`voicePlatformEvents` 共享一个原生订阅，避免通话 PCM 与旧听写桥互相覆盖。
默认不发送 PCM；停用、mute、旧捕获退役后的排队帧会被丢弃。
WavRecorder 的 48/44.1 kHz 回退来源连续分帧并重采样到 16 kHz / 20 ms。

## 模型与许可

采用题面指定 `sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20`，只安装三个 int8 ONNX 和 tokens。
[HF 模型卡](https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20)
与[原模型卡](https://huggingface.co/pfluo/k2fsa-zipformer-chinese-english-mixed)均声明 Apache-2.0。
[sherpa 官方文档](https://k2-fsa.github.io/sherpa/onnx/pretrained_models/online-transducer/zipformer-transducer-models.html#csukuangfj-sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20-bilingual-chinese-english)
说明来自内部训练数据集。原卡里的 WenetSpeech 是评测集；未据此推断为训练来源，也没有选用官方注明 WenetSpeech 训练的中文模型。
这些结论依据发布者声明，未独立审计未公开的内部数据集。
许可全文随 APK 的 `assets/licenses/streaming-asr-model-APACHE-2.0.txt` 提供。

四个文件（三个 int8 ONNX 和 tokens，共 198,270,793 bytes）按固定版本 `98590b7` 从 Hugging Face 逐个下载，
连不上时换 hf-mirror.com（国内常常只有它能到）；每个文件可续传，落地时按固定 SHA256 校验一次（在 isolate 里算），
校验过再改名，之后判断「装好了没」只看文件和大小。不下官方 511 MB 的整包，也就不用解压。

## 一份 ORT

精确固定 `sherpa_onnx: 1.13.4` 和 `sherpa_onnx_android_*: 1.13.4`。Android ASR 通过 Dart FFI 调用 sherpa 的 C API，由它加载随包的 ONNX Runtime 1.27.0 C 库 `libonnxruntime.so`。

原神经判停的 Java Maven 依赖 `com.microsoft.onnxruntime:onnxruntime-android` 已移除，不再需要为 Java JNI 与 sherpa 两个来源设置 `pickFirsts`。每个 APK 仍按自身 ABI 打包 sherpa C API 与 ORT，未使用的 sherpa C++ wrapper 排除。移除 Java 链不等于能删 ORT；sherpa 的 C API 仍直接依赖它。

升级时应重新核对实际 pub 产物、目标 ABI、动态链接与模型推理。旧版与 Maven AAR 对照的摘要不是当前分发库的证据，不能沿用。

## 验证入口

`flutter test test/voice/streaming_asr_test.dart test/speech/streaming_asr_download_test.dart`。
真实模型集成测试 `test/voice/streaming_asr_integration_test.dart` 使用
`DSH_ASR_MODEL_DIR` 指向模型目录（另放 `test_wavs/1.wav`）；缺少时跳过。
Android JVM 测试为 `StreamingPcmTest`，覆盖旁路生命周期、字节序、分帧与重采样。
APK 必须另查仅有一份目标 ABI 的 `libonnxruntime.so`，在真机验证麦克风、mute、连续两句与取消后重开。
