# Plugins

Add abilities to DSH from the plugin market, and turn installed plugins on or off, change their settings or uninstall them. Plugins with a native UI appear above the composer, in the message menu and in panels.

Plugins install on the current remote host. The install button names the target; disconnected or unsupported hosts show the reason an operation is unavailable.

## Plugins page

<!-- nav: commonSettings,hubPlugins -->
`Settings › Plugins` · [Open](dshgo://open/plugins)

Three tabs: **Installed**, **Discover** and **Updates**. Installed uses separate cards, with search and **All**, **Enabled**, **Disabled** and **Needs attention** filters. The summary describes the current host. Your plugins and **DSH official** components remain separate; some official components need **Get** to install first. Pull down or tap refresh at the top right.

The first time you open the plugin market, **Plugin marketplace risks and disclaimer** comes up: third-party plugins are submitted and maintained by their developers, and being listed or passing automated checks is no official endorsement or guarantee of safety. **I’ve read this. Continue** goes in and is not asked again; **Not now** stays out, and it asks again next time.

## Install

<!-- nav: commonSettings,hubPlugins,pluginsManagerDiscover -->
`Settings › Plugins › Discover`

1. Search or browse by category, and tap a plugin for its description, source and required DSH version.
2. Tap the install button at the bottom; it names the target host.
3. If a restart is needed, restart DSH on the remote host as prompted. Restarting interrupts active replies.

If build scripts block the install, **Allow scripts and retry** appears. The scripts run on the target host; review the package list, then tap **Allow and retry**.

Web-only plugins are hidden by default; use the button in the market to show them.

When connected to a remote host, the app doesn’t upload plugin packages from your phone. If the host can access the file, you can install it there using DSH tools.

## Turn on or off, settings, update and uninstall

- **Enable**: use the switch in the Installed list, or in the plugin's details. Some plugins need an engine restart.
- **Settings**: if a plugin has settings, open them from its details once it's enabled; see Edit plugin settings in the app below. Some plugins also add rows under Plugins on the Settings page.
- **Update**: the Updates tab checks installed versions against the DSH Go catalogue. Unlisted plugins are not counted. Review the available version in its details before updating. A catalogue read failure offers a retry and cannot confirm that no updates exist. Updating uninstalls the old version first; if the new one fails to install, the plugin is left uninstalled and you can retry. The running engine keeps the old version until it restarts; restart DSH on the remote host as prompted.
- **Uninstall**: in the details, tap **Uninstall** and confirm; you can tap **Undo** on the notice within 4 seconds, and leaving the app uninstalls it at once. The plugin is removed from the host; its data and settings are kept. Sometimes an engine restart is needed to remove it fully.
- **DSH official** components can be turned on or off but not uninstalled, and the switch applies to every chat on that host.

Over DSH Remote, plugins can only be turned on or off. To install or uninstall, tap **Get install command** or **Get uninstall command** and run it on that computer. Plugins can't be installed or uninstalled in Safe mode.

## Edit plugin settings in the app

Enable the plugin, then open **Settings** in its details. When the plugin supplies supported settings, the app shows switches, choices, text or number inputs directly, within the native interface. Some changes take effect at once. If the page shows **Unsaved**, tap **Save** at the bottom and wait for **Applied**. For fields that need typing, tap **Done** in the sheet, then check whether the page still shows **Unsaved**. These changes apply to the plugin on the current host.

Some settings cannot be edited in the app. Open this host's DSH Web in a browser on your computer to change them; other supported items remain editable in the app. Plugins without usable native settings also need to be configured in that browser.

Locked settings, read-only hosts and disconnected hosts can't be edited. If a save fails, check the reason shown on the page and try again. For web settings, make the change in DSH Web in a browser on your computer.

## Native UI

Plugins with a native UI can appear in these places:

- **Composer buttons**: capsules above the composer. Tapping one fills in the composer or runs an action; it never sends on its own.
- **Status line**: a live line above the capsules; several plugins take turns. Tap it to open the plugin's panel or run its action.
- **Message menu**: touch and hold an AI reply; plugin actions are below, grouped by plugin.
- **Panels**: on the **Plugins** tab of chat details, and in the Plugins group of Remote work.
- **Plus panel tools**: a plugin's tools in the composer's plus panel.
- **Chat actions**: actions on this chat in the side panel's **Info**, with the plugin's name on the right.
- **Turn notes**: a few words at the end of a reply's footnote.

Turn off any of these places in the plugin's details. To turn off the whole plugin, use **Enable**. Tap **Native UI** to see how it's running and any problems.

The first time a plugin reads your draft, clipboard or a reply, it asks first. It reads only after you tap **Allow**, and only when you tap it. Once allowed, it can't be revoked separately; turn off that place or the plugin instead.

The native UI needs the dsh-go bridge on the remote host. It is unavailable when the host lacks that capability or over DSH Remote.

## DSH Go market

The market offers Official, Adapted for DSH Go and All sections. When an official index lists a package, its checked, pinned version takes precedence over other listings of the same name. Details include risk flags, native features, minimum app version, screenshots and localized descriptions. Risk flags describe capabilities rather than a guarantee of safety. Medium- and high-risk installations ask for confirmation.

Before installation or an update, the app compares the declared digest with npm registry metadata. An unavailable or mismatching digest stops the operation before removing an old version. This does not verify the bytes eventually downloaded by the host; that requires host protocol support. Changing host or connection invalidates pending consent. Withdrawn installed versions show a warning.

Share a plugin page from its details. Opening a shared link leads to the matching details so you can choose the installation host.

The Official section now includes Images and video, with no npm package name to enter. Connect to and select the target Host, then open the card to install.

<!-- nav: commonSettings,mediaSettingsTitle -->
`Settings › Images and video`

When the plugin is missing, this page also offers installation on the current Host. Configure the provider and key on that page afterwards. Over DSH Remote, in Safe mode or when this engine can't install, the page explains why direct installation is unavailable.
