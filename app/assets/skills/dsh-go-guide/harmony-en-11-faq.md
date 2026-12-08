# Troubleshooting

## Messages won't send, or no reply comes

Check the host status at the bottom of the chat list.

- **Remote host**: the remote hosts page offers a fix for the cause, such as **Reconnect**, **Sign in again** or **Trust again**.
- If no model is set up, **Choose model** offers to enter an API key or add a provider.


<!-- nav: commonSettings,catalogDiagnostics -->
`Settings › Diagnostics` · [Open](dshgo://open/diagnostics)

To report a problem, export a diagnostics bundle here. It includes the version, device, bounded connection logs and captured errors, not all system logs or a complete crash history. The app attempts to remove keys and tokens; still inspect the bundle before sharing it.

### The keyboard covers the input

After reproducing it, tap **Export recent keyboard geometry** under **This app's keyboard geometry**. It takes only the last 120 seconds of keyboard show/hide, height and avoid-area records for this app's main window (at most 64), with no typed text, and doesn't read system input-method logs. No records don't prove the keyboard is fine. Share the result with the AI or attach it to your report along with a diagnostics bundle.

## Notifications do not arrive in the background

<!-- nav: commonSettings,hubBackgroundTitle -->
`Settings › Background connection` · [Open](dshgo://open/background)

Remote connections offer optional silent audio protection, off by default. When enabled, the app attempts to request continuous audio execution in the background and may use more battery. The system can refuse or revoke it; returning to the foreground checks the connection. HarmonyOS does not request location to keep the remote connection alive.

Alerts need the app running, the connection online, and the matching alerts enabled in **Notifications** and system settings. A suspended app cannot send alerts; commands and scheduled tasks on the remote host continue there.

## The app can chat, but headless reports MISSING_CREDENTIAL

`dsh --profile headless` starts a separate one-shot task. Its default profile disables the interactive credential store, authorization and DeepSeek account services, so it does not automatically use API keys or account sign-ins saved in the app. A working chat in the app does not mean this command has credentials configured.

The default DeepSeek official API route needs `DEEPSEEK_API_KEY`. Supply it in the process environment that launches the command, or set your own API key as `DEEPSEEK_API_KEY=...` in the launch directory's `.env` or `$DSH_HOME/.env`. These are read in order: process environment, launch directory's `.env`, then `$DSH_HOME/.env`. An exported empty variable also shadows the `.env` fallback; unset that empty variable before using a file instead. Keep real keys out of chats, issue reports and source control.

DeepSeek account sign-in and an official API key are different credentials. An account sign-in token cannot be used as `DEEPSEEK_API_KEY`. You can keep using the account in the app, or configure an API key separately for headless.

Adding the app's sign-in patch alone does not enable the services that headless disables by default. Custom profiles and remote hosts may use different configurations; follow the configuration of that host.

## The pet is gone

- Not in chats: if the pet page is set to **None**, choose a pet; if it's hidden for an hour, tap **Show now**.
- Not outside the app: HarmonyOS can't show the pet outside the app; it stays in the app.

See [Pets](06-pets.md).

## A plugin is installed but doesn't show up

Check that the plugin is enabled, and restart the engine if asked. A plugin's native UI needs the dsh-go bridge on the host: the remote host must supply it. A display place may also be turned off in the plugin's details. Use plugins without a native UI in DSH Web in a browser on your computer. See [Plugins](08-plugins.md).

## What the app sends

<!-- nav: commonSettings,hubPrivacy,usageStatsTitle -->
`Settings › Privacy and sharing › Send anonymous usage stats` · [Open](dshgo://open/usage-stats)

Usage statistics aren't sent on HarmonyOS for now. The switch is off and locked, and neither the welcome screen nor an upgrade notice offers it.

## The guide doesn't match what I see

Check the app version under **Version** in Settings and compare it with the version in the [guide index](../README.md). The app is always right.
