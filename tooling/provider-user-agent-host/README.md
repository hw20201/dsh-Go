# 按渠道设置 User-Agent 的 DSH 主机 bundle

[English](README.en.md)

本包让 DSH 的 `llm-pi-ai` 渠道使用自己保存的 `headers.User-Agent`，并提供只读接口 `providerUserAgent/describe`。默认值仍由当前引擎的 `attributionHeaders()` 计算，包括 `DSH_USER_AGENT_SUFFIX`。同一函数处理推理、联网获取模型列表和接口查询，因此界面显示的值与实际请求一致。

兼容范围固定为 DSH / `@deepseek-ai/dsh-llm-pi-ai` **0.2.2-rc.5**、`@earendil-works/pi-ai` **1.7.0**、Node **24.9.0+**。升级前需要重新审查上游源码、版本约束与三个替换位置，并重新构建；本包不会尝试在不同版本上猜测补丁。

## 行为

- 渠道配置仍保存在 `llm-pi-ai.providers.<route>.headers`，不引入第二份配置，也不保存凭据。
- `User-Agent` 字段名不区分大小写；同一对象有多个大小写别名时，最后一项生效，与原适配器的 `Headers.set` 顺序一致。
- 删除字段恢复引擎默认。显式空字符串保留空 UA；前后空白按 Fetch 的规则去除，因此全空白也成为空字符串。
- 查询只读取指定渠道的 UA，返回规范化后的值；不返回其他请求头、API key 或 cookie，不访问 provider 网络或凭据服务。
- 原有请求头 waterfall 继续运行。保存的渠道 UA 在归因合并处拥有最终优先级，其他归因字段仍由引擎提供。
- 只覆盖本包管理的 pi-ai 渠道。`llm-deepseek` 等其他适配器和已有会话内容不经过此策略。模型发现使用草稿提供的请求头；未提供草稿请求头时使用已存渠道配置，再退回引擎默认 UA。

## 构建与本地验证

在本目录安装开发依赖后，指定准备支持的 DSH 安装目录：

```sh
npm install --ignore-scripts
export DSH_INSTALL_DIR=/absolute/path/to/dsh
npm test
npm run build
npm pack --ignore-scripts
```

也可直接使用 `node build.mjs --host /absolute/path/to/dsh`。`npm test` 先生成专用 `.test/host.mjs`，再运行 Node 测试；该产物仅在测试中把共享依赖解析到指定的主机安装，不打入安装包。测试只连接 `127.0.0.1`，使用合成凭据；实际经过三种 SDK 的 HTTP 推理路径和模型发现路径。捕获服务器对推理返回固定的终止 400，以验证出站请求而不伪造三种协议的成功流。测试还覆盖并发隔离、下一次请求读取更新配置、大小写、空值、清除、查询边界、Gateway 调用与生命周期、上游替换位置漂移。

`npm pack --ignore-scripts` 要求此前已经执行构建。安装产物只需预构建的 tarball，不需要在主机 profile 中执行安装脚本。测试和构建不会加载运行中的 profile、重启 DSH 或写入全局安装目录。

## 安装到用户 profile

把构建后的 tarball 作为本地 bundle 安装进需要使用的 profile，例如：

```sh
dsh plugin --profile <profile> add /absolute/path/to/dsh-go-provider-user-agent-host-0.1.0.tgz
```

本包的 composition patch 把已有 `id: llm-pi-ai` 的模块换成本包，保留该 id、设置命名空间和原来的完整 `apply` 注册逻辑；不另装第二个争抢同一渠道的适配器。先在目标 profile 查看 `dsh --profile <profile> --dump-config`，确认该行的有效 `name` 为 `@dsh-go/provider-user-agent-host`。晚于 bundle 的 profile、home 或 CLI patch 仍可覆盖这一行。

按 DSH 的 profile 生命周期重新加载后生效；运行中的旧进程不会因打包而改变。移除此 bundle 并重新加载后恢复上游模块。安装、启用、重载由主机操作者执行；本仓库不会自动执行这些操作。

## 只读接口

与现有设置接口相同，通过已认证的 DSH Gateway / Remote 连接调用：

```text
providerUserAgent/describe {}
providerUserAgent/describe {"provider":"my-gateway"}
```

省略 `provider` 返回引擎默认。有值时必须是本适配器已配置的渠道：

```json
{
  "supported": true,
  "provider": "my-gateway",
  "effectiveUserAgent": "custom-client/1",
  "configuredUserAgent": "custom-client/1"
}
```

未配置 UA 时省略 `configuredUserAgent`；显式空 UA 时保留 `""`。未知或不属于本适配器的渠道返回 `provider-user-agent/provider-unavailable`。接口注册到公开 Typert host registry，使用严格命名参数和标准 Gateway 权限检查；没有匿名 HTTP 路由。

旧主机没有此接口时，客户端把 `gateway/invocation-unavailable` 和 `gateway/method-unavailable` 视为“不支持设置 UA”。rc.5 在找不到 Remote 定义时返回前者，活动服务缺少对应方法时返回后者。`gateway/definition-unavailable`、`gateway/service-unavailable`、网络错误和超时表示加载或连接失败，应保留重试，不应伪装成“不支持”。

## 保存前获取模型

扩展还注册 `llm/discoverModelsWithHeaders`，供手机在新建或编辑渠道时使用当前草稿请求头获取模型。接口保持原 `settingsNs`、`request` 参数；`request.headers` 为必填的 `{name, value}` 数组。空数组清空该次请求的已存请求头，省略请求头仍走原 `llm/discoverModels`，保留已存配置。请求头只用于本次探测，不写入设置。重复或无效字段会明确拒绝，不会丢掉请求头重试。

接口使用独立的插件服务，保留原 LLM 的模型目录、凭据惰性读取、错误和取消处理。填写的 API Key 优先于已存凭据。主机不支持该接口时，客户端保留失败，不会用另一组请求头悄悄再次发送。

## 受控源码扩展

上游公开 `llm-pi-ai/request-headers` waterfall 在引擎归因覆盖之前执行，不能实现自定义 UA。本包通过上游显式导出的 `./src/*` 在构建时复用其源码，只在 esbuild 读取以下两个文件时替换内存中的三个明确位置：

- `adapter.ts`：请求头 waterfall 之后的归因合并。
- `discovery.ts`：草稿请求头选择，以及模型列表请求的归因合并。

两条请求路径调用同一个本地 resolver；原 `Config`、`name`、`inject` 和完整 `apply` 保留。版本不符或替换位置缺失、重复时构建明确失败。全局 `fetch`、进程级身份和安装包源码都不被修改。这是固定版本的受控扩展，不能宣称是上游已有的 UA override API。

本仓库代码遵循 AGPL-3.0-only。构建包含的上游 DSH 代码保留其 MIT 授权，见 [第三方声明](THIRD_PARTY_NOTICES.md)。
