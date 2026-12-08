# Troubleshooting

## Messages won't send, or no reply comes

Check the host status at the bottom of the chat list.

- **Remote host**: the remote hosts page offers a fix for the cause, such as **Reconnect**, **Sign in again** or **Trust again**.
- If no model is set up, **Choose model** offers to enter an API key or add a provider.


<!-- nav: commonSettings,catalogDiagnostics -->
`Settings › Diagnostics` · [Open](dshgo://open/diagnostics)

To report a problem, export a diagnostics bundle here. It includes the version, device, bounded connection logs and captured errors, not all system logs or a complete crash history. The app attempts to remove keys and tokens; still inspect the bundle before sharing it.

## Notifications do not arrive in the background

<!-- nav: commonSettings,hubBackgroundTitle -->
`Settings › Background connection` · [Open](dshgo://open/background)

On Android, a separate service maintains the remote connection without an app-imposed time limit when you switch apps or lock the screen. Network changes, force stop and system restrictions can still disconnect it. Optional silent audio and background location protections are off by default; location requires approximate access and does not save or send coordinates. Follow the page's guidance for system battery restrictions.

Alerts need the app running, the connection online, and the matching alerts enabled in **Notifications** and system settings. Disconnecting the phone UI does not prove a host task stopped; reconnect and check the host's actual state.

## The app can chat, but headless reports MISSING_CREDENTIAL

`dsh --profile headless` starts a separate one-shot task. Its default profile disables the interactive credential store, authorization and DeepSeek account services, so it does not automatically use API keys or account sign-ins saved in the app. A working chat in the app does not mean this command has credentials configured.

The default DeepSeek official API route needs `DEEPSEEK_API_KEY`. Supply it in the process environment that launches the command, or set your own API key as `DEEPSEEK_API_KEY=...` in the launch directory's `.env` or `$DSH_HOME/.env`. These are read in order: process environment, launch directory's `.env`, then `$DSH_HOME/.env`. An exported empty variable also shadows the `.env` fallback; unset that empty variable before using a file instead. Keep real keys out of chats, issue reports and source control.

DeepSeek account sign-in and an official API key are different credentials. An account sign-in token cannot be used as `DEEPSEEK_API_KEY`. You can keep using the account in the app, or configure an API key separately for headless.

Adding the app's sign-in patch alone does not enable the services that headless disables by default. Custom profiles and remote hosts may use different configurations; follow the configuration of that host.

## The pet is gone

- Not in chats: if the pet page is set to **None**, choose a pet; if it's hidden for an hour, tap **Show now**.
- Not outside the app: check that **Show outside the app** is on and display over other apps is allowed. **When to show** defaults to **When active**, which hides the pet after 5 quiet minutes. If it was hidden for today, tap **Restore** on the pet page. It also hides while the app is in the foreground.

See [Pets](06-pets.md).

## A plugin is installed but doesn't show up

Check that the plugin is enabled, and restart the engine if asked. A plugin's native UI needs the dsh-go bridge on the host: the remote host must supply it. A display place may also be turned off in the plugin's details. Plugin panels without a native UI appear in the Plugins group of Remote work, opening in the app or as Web entries. See [Plugins](08-plugins.md).

## What the app sends

<!-- nav: commonSettings,hubPrivacy,usageStatsTitle -->
`Settings › Privacy and sharing › Send anonymous usage stats` · [Open](dshgo://open/usage-stats)

You can disable the app's anonymous usage statistics here. Reports include app, system and device categories, interface language, daily counts of retained features and token usage reported by model replies. Unreported tokens are not estimated. A random identifier distinguishes devices and rotates every 90 days.

On Android, daily totals also include foreground activity, the first day of collection, reported model usage, feature outcomes, and crashes or hangs confirmed by Android. Collection is on by default; showing the notice only informs you and does not change when it starts. These reports cannot measure who is online now.

These statistics never include accounts, API keys, chats, character cards, files, prompts, host addresses or which model you use, or device identifiers such as phone number or IMEI. Turning this switch off stops the feature and model collection and deletes that unsent data; on Android, one anonymous daily-activity count with no content is still reported. Reports already received by the server cannot be withdrawn.

## Remote pairing scanner and Google ML Kit

Opening Remote's pairing scanner initializes the ML Kit SDK on demand. Camera access captures QR codes; choosing a gallery image or pasting a pairing link remains available. Google's SDK may collect device model, app version and processing-time statistics independently of the app's anonymous statistics setting. You can connect by Remote account sign-in without using the scanner.

See [Google ML Kit terms](https://developers.google.com/ml-kit/terms) and [Android SDK data disclosure](https://developers.google.com/ml-kit/android-data-disclosure).

## The guide doesn't match what I see

Check the app version under **Version** in Settings and compare it with the version in the [guide index](../README.md). The app is always right.
