# Settings

Tap the gear at the bottom of the chat list for Settings; hold it to search. The round button beside it opens Remote work.

<!-- nav: commonSettings -->
`Settings` · [Open](dshgo://open/settings)

Settings has three groups: Hosts and work, Interface and preferences, and Maintenance and help. Rows show their current state on the right.

## Search

Tap **Search settings** and enter a name or common term in either language. A result opens the matching page and marks the row.

## Hosts and work

- **Remote host**: connect a computer or server over direct HTTP/WebSocket or SSH; see [Remote hosts](03-engine-hosts.md). Models, tools and workspaces depend on the connected host. DSH Remote account, QR pairing, relay and P2P/WebRTC settings have been removed.
- **Engine parameters**: current host runtime and plugin settings, including subagents, Agent loop, command execution and plugin inventory. [Open](dshgo://open/engine-settings)
- **Models**: see [Models and providers](02-models.md).
- **Permissions**: see below.
- **Personalization**: personal preferences and agent presets offered by the current host. Presets determine tools available in new chats; unsupported settings are hidden or explained by host capability.
- **Web search**: the current host's service, API key and **New search API**.
- **Plugins**: see [Plugins](08-plugins.md). Plugins may add settings entries.
- **Images and video**: current host generation services, API keys and default models. Enter the API root, not a complete generation endpoint. Changing origin or sharing a key across origins needs confirmation. **Check saved configuration** checks settings only, without testing keys, balance or model permissions online. Without the plugin, choose **Install on this host**; see [Chat](01-chat.md).

## Interface and preferences

- **Theme**, **Chat text size** and **Collapse steps when done**: see [Appearance](09-appearance.md). **Pets**: see [Pets](06-pets.md).
- **Interface**: configure swipe-left shortcuts. **Haptics** controls vibration feedback for taps, replies and actions where supported by the platform. App launch and action sounds have been removed. System notification sounds remain under system notification settings, and a custom launch video's audio track is controlled in launch-screen settings.
- **Language**: **System**, **简体中文** or **English**.
- **Notifications**: enable completion, error, approval and question alerts. Remote alerts need the app running and the connection online. System permission, banners and lock-screen display are configured separately in system settings.
- **Voice input**: voice input supports **Automatic**, **DeepSeek**, **System**, the host's **Voice model** where available, and **Another cloud service**. Cloud recognition uploads recordings; recognized text fills the composer for you to check and send. Live input preview and model management depend on the platform. iPhone currently uses system recognition.
- **Performance**: automatic, full or light mode, plus glass blur, interface motion, fluid motion and refresh rate. Available options depend on the platform.

## Maintenance and help

- **Background connection**: remote connection protection and system limits; see [Troubleshooting](11-faq.md).
- **System permissions**: permissions features actually use. [Open](dshgo://open/system-permissions)
- **Privacy and sharing**: shared links, configuration sharing and anonymous usage statistics; see [Sharing and replay](07-sharing.md) and [Troubleshooting](11-faq.md). Configuration sharing can include the current host's settings, plugins, remote skills and personal preferences.
- **Diagnostics**: inspect the environment and export a bundle. Check it for sensitive information before sharing.
- **Help**: ask the AI about app usage in a new chat using this guide.
- **About DSH Go**: app version, update checks, release notes and licenses. Automatic checks are on by default and do not repeat within 24 hours of a successful check. Skipped versions are not offered again; nothing downloads or installs automatically. Android downloads and verifies an update before you confirm installation, which may end the app process. Different signatures prevent an in-place update; uninstalling deletes settings and backups on the phone but leaves remote chats intact. HarmonyOS opens the release page for available packages and cannot install an update inside the app.

## Permissions

<!-- nav: commonSettings,featuresPermissions -->
`Settings › Permissions` · [Open](dshgo://open/permission)

**Current chat** changes the open conversation only. New-chat defaults come from the current host; where supported, choose **Read only**, **Workspace write** or **Full access**, relying on the host's confirmed result. Full access relaxes confirmation for commands and file changes. Changing defaults does not change existing conversations.
