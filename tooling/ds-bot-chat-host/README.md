# DS Bot chat host contract / 主机交接

本轮客户端直接使用 DS Bot 0.4.7 已有接口。**没有修改已安装包、线上状态、凭据或运行进程，也不需要部署或停服才能启用这些既有接口。** 这里提供独立的源码 mock 测试与接口交接，不包含需要安装的插件或运行时补丁。

The client uses endpoints already present in DS Bot 0.4.7. No installed package, live state, credentials or running process was changed. This directory contains an isolated source test and a contract handoff, not a deployable replacement plugin.

## Source and scope

Verified read-only package: `ds-bot@0.4.7`, Apache-2.0, upstream <https://github.com/Fei-Craft/DS-Bot> (`ds-bot/`). Paths below are relative to that source package:

| Source | Verified contract |
| --- | --- |
| `src/host/channel.js:417` | Bot `sessionId` is its current private-chat part; group `sessionId` is the group's own current part. Member sessions remain separate. |
| `src/host/channel.js:480` | `state.permissions` supplies persistent preset options and the default. |
| `src/host/channel.js:1064` | `update-bot` accepts `{id, permission}`. |
| `src/host/channel.js:1149` | `update-room` accepts `{id, permission}`; explicit `null` restores each member's Bot preset. |
| `src/host/channel.js:1450` | `stage-image({mediaType, data, name})` returns `{id}`. |
| `src/host/channel.js:1476` | `stage-file({name, data})` returns `{id}` when `fileUploads.uploadStream` exists. |
| `src/host/channel.js:1494` | `send({sessionId, text, images, files, requestId})` consumes stage receipts. `sessionId` here is a logical Bot/group ID; the host resolves the actual receiving session. |
| `src/host/permissions.js:59` | Member session permission is `room.permission ?? bot.permission`; future parts inherit the same rule. |
| `src/host/permissions.js:83` | Bot changes propagate to its actual current/background and inherited group sessions. |
| `src/host/permissions.js:249` | Group changes propagate to member sessions/tasks, without changing private-chat settings. |
| `src/host/mobile.js:731` | `image({sessionId, attachmentId, preview})` checks known ownership and returns `{mime, data}`. |
| `src/host/mobile.js:838` | `file-download` accepts an owned attachment ID or an actual part's `seq`/`index` for declared presented files. It does not authorize arbitrary host paths. |

## Limits and compatibility

- Base64 staging: at most 16 MiB per image/file. The binary upload route has a different limit; this client uses staging.
- The host's staging ring keeps 64 MiB (images count encoded data), up to 20 entries per kind, for 30 minutes. The client bounds a message to 9 items and 32 MiB of source bytes so its image encoding fits the ring.
- The host can impose a smaller image limit or refuse file uploads. Failed staging/sending leaves the client draft recoverable and never silently sends only the text.
- Whole-file downloads are bounded to 16 MiB. The host also offers chunked downloads; this implementation reports the host refusal for larger historical/presented files.
- `hello` declares `send-images`, `images`, and `file-download`, but 0.4.7 does not separately advertise `send-files`. The file action invokes the verified `stage-file` endpoint; older hosts may explicitly refuse it. No local switch is presented as host support.
- A `bot/unavailable` send result can follow admission while disk confirmation is uncertain. An unchanged attachment draft reuses its original `requestId` when the user retries; the client does not automatically resend. Do not change that ID to recover an uncertain write.
- HTTP and `dsBot/call` use the same payloads. Relay access still depends on the remote carrier forwarding `dsBot/call` and `dsBot/feed`.
- Preset options come from `state.permissions`. Session-only `auto` is not a persistent Bot/group option. Full access uses the app's existing risk confirmation, and the resulting setting is read back from the same host before the sheet closes.

## Isolated source test

The test imports only the installed package's permission module into a new Node process and supplies synthetic session/services. It does not start DSH, open Bot state, use real credentials, or invoke a model. Supply an explicit source root:

```bash
DS_BOT_SOURCE_ROOT=/path/to/ds-bot-0.4.7 node --test tooling/ds-bot-chat-host/permissions.test.mjs
```

The test covers catalog filtering, actual private/task/group session propagation, group inheritance and future parts, invalid-preset refusal, and rollback after an own-session apply failure. Different source versions deliberately fail the version precondition; inspect their contracts before adapting the test.

Client fixtures and verification inputs are in [the API tests](../../packages/dsh_client/test/dsbot_api_test.dart), [the upload/state tests](../../app/test/bots/bot_attachment_send_test.dart), [the UI behavior tests](../../app/test/bots/bot_chat_features_test.dart), and [the light/dark screenshot fixtures](../../app/test/bots/bot_chat_features_golden_test.dart). These mock results do not establish real-device picker, sharing, gallery, live model or network behavior.
