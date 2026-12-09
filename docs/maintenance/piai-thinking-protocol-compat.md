# 思考协议与 pi-ai 的 thinking 兼容字段

## 背景

dsh-Go 的模型设置页新增「思考协议」三选一，把选择写进模型条目的 `compat`：

| 协议 | 写入的 compat | pi-ai 的行为 |
| --- | --- | --- |
| DSH（原生） | 不写 | 沿用渠道或内置 catalog 的默认写法 |
| Codex | `supportsMidConvoEffort: true` | 把思考档位变化作为对话中的 effort 标记发送，保留 prompt 缓存 |
| 自适应 | `forceAdaptiveThinking: true` | Anthropic 发 `thinking.type: adaptive` + `output_config.effort` |

这三个字段是否可用由 DSH 服务端（`dsh-llm-pi-ai`）按协议的白名单决定，所以客户端要按渠道协议禁用写不了的选项。

## 400 的根因（已核实）

现象：自定义 Anthropic 兼容渠道的 `claude-sonnet-5-5` 发消息时报

```
INVALID_REQUEST 400
claude-sonnet-5-5 requires adaptive thinking or thinking.type=between_tools;
omit thinking or use one of those modes
```

原因链：

1. 该模型条目只声明了 `reasoningEfforts` 和空的 `chatTemplateKwargs`，没有 `compat.forceAdaptiveThinking`。示例配置在 `~/.dsh/profiles/web/cordis.patch.yml` 的 `providers.xxecv.models[]`（`api: anthropic-messages`，`baseURL: https://api.wokey.ai`）。
2. 路由键 `xxecv` 不在 pi-ai 的内置 provider 目录里，`catalogModels()` 返回空，模型不会继承内置 `anthropic` catalog 里同 id 条目的 `forceAdaptiveThinking`。
3. `pi-ai` 的 `streamSimple()`（`dist/api/anthropic-messages.js:839-873`）在没有 `forceAdaptiveThinking` 时走 budget 分支，`buildParams()`（同文件 `:1072-1108`）发出 `thinking: {type: "enabled", budget_tokens: …}`。
4. Claude 5.x 拒绝旧式 budget 写法，要求 `adaptive` 或 `between_tools`，否则省略 thinking。

## 修复：只改配置数据，不改代码

给该模型条目补上：

```yaml
compat:
  forceAdaptiveThinking: true
  supportsTemperature: false   # Claude 5.x 不接受非默认温度
```

或者装上带「思考协议」的 dsh-Go 后，在 `设置 › 模型 › 该渠道 › claude-sonnet-5-5 › 思考协议` 选「自适应」。

`dsh-llm-pi-ai` 对 `anthropic-messages` 协议是 **offer** 这个字段（`lib/index.js` 的 `COMPAT_GATES["anthropic-messages"]`），会校验并透传给 pi-ai，因此不需要改服务端代码。

## Codex 协议需要服务端改动

客户端写入的 `supportsMidConvoEffort` 目前会被服务端拒绝：

- `dsh-llm-pi-ai` 的 compat 门控在 `anthropic-messages`、`openai-responses`（以及 codex/azure 变体共用的 `RESPONSES_COMPAT_GATE`）上都把它标为 `withhold`；
- `assertOfferedCompatFields()` 与 `resolveModelCompat()` 会拒绝（或丢弃）声明了该字段的模型条目，整条路由的配置都可能因此起不来；
- pi-ai 本身在 Anthropic（`compat-schema.js` 的 `AnthropicMessagesCompatProperties`、`anthropic-messages.js:1009, 1077-1088`）和 Codex Responses（`openai-codex-responses.js:382, 433-440`）里都实现了这个开关。

要开放它，需要服务端（DSH 安装目录，通常需要 root）做两件事：

1. 把 `COMPAT_GATES` 里对应协议的 `supportsMidConvoEffort` 从 `"withhold"` 改成 `"offer"`；
2. 在 `compatProfile` 的运行时 schema 里补上该布尔字段。

然后重启 DSH 才生效。

风险与限制：

- Anthropic 路径会附加 `MID_CONVERSATION_OUTPUT_CONFIG_BETA`、`THINKING_BINDING_CONTROLS_BETA` 两个 beta header，并发送对话中的 system 消息与 `block_binding`；网关是否支持未核实。
- Codex Responses 路径只在 `openai-codex-responses` 等协议上有意义，普通 `anthropic-messages` 渠道用不到。
- 这是对已安装 npm 包的运行时补丁，DSH 升级后会被覆盖，需要重新打补丁。
- 本次只把 Codex 段保留在界面上并置灰，没有改服务端。

## `off` 档位的语义

- `reasoningEfforts` 没有声明 `off` 时，`dsh-llm-pi-ai` 会把 `off` 固定为 `null`，关闭思考时 pi-ai 不发送 thinking 字段，这是安全的。
- 显式写 `off: null` 才是「不发」；如果 `off` 缺省，pi-ai 在关闭思考时会发 `{type: "disabled"}`（`anthropic-messages.js:1007, 1072-1075`）。
- 对拒绝 `disabled` 的模型（如 `claude-sonnet-5-5`），不要给 `off` 写非 null 的值，否则关闭思考也会 400。

## 版本对照

| 主机 | DSH | pi-ai | 内置 catalog 的 `claude-sonnet-5-5` |
| --- | --- | --- | --- |
| 本机 | 0.2.2-rc.5 | 1.7.0 | 带 `forceAdaptiveThinking` |
| srv-main | 0.2.1-rc.5 | 1.5.2 | 带 `forceAdaptiveThinking` |

两台的 anthropic-messages thinking 逻辑一致，问题只出在自定义路由的条目没有继承 catalog 的 compat。
