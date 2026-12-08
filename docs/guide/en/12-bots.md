# DS Bot

DS Bot is a plugin on the host. Each Bot has its own role, chat and memory. Open DS Bot from Remote work, or tap [Open](dshgo://open/ds-bot). Check the host name at the top: the Bots and group chats below belong to that host.

## Mobile support

**DS Bot isn't on mobile yet** means this host's DS Bot has no usable mobile interface. Open this host’s DSH Web in a browser on your computer to use it there for now. After the plugin is updated and restarted on the host, tap **Retry** to check again. This message doesn't mean your Bots or group chats have been deleted.

If DS Bot isn't detected, the page offers installation or a command to run on the computer. DSH Remote availability depends on the host exposing Bot calls and event streams; if the page is unavailable, connect through SSH instead. For the web interface, open DSH Web on the computer.

## Send images and files

Tap the plus button beside a Bot or group chat's composer and choose **Photos**, **Take photo** or **File**. Preview or remove attachments in the draft; attachments can be sent without text. A message accepts up to 9 attachments, at most 16 MiB each and 32 MiB total. The host may impose smaller limits and reports a refusal when they are exceeded.

Attachments are staged on the current host before its returned references are sent with the message. Failed uploads or sends keep the draft for retry after the connection is fixed. An unconfirmed result is not a reason to create the same message repeatedly. After changing hosts, select the target again.

## View images, files and outputs

Tap an image in message history to open it at full size. Files and outputs declared by a Bot can be downloaded and shared through the system share sheet. Open the original message to download the attachment from its corresponding conversation part. Whole-file downloads currently have a 16 MiB limit; exceeding that limit or a host refusal shows the reason.

## Bot and group permissions

Tap the permission button beside the composer and choose a preset supplied by the current host. Read the risk confirmation before selecting Full access. A change takes effect only after the host confirms the saved value.

A Bot's preset persists into later conversation parts. A group can override permissions for every member or restore each Bot's inherited preset. The group override does not change the Bot's private-chat permissions. Existing tool approvals still follow the requests and results actually reported by the host.

## Working directory

Open a Bot or group chat, open its details from the top bar, then tap **Working directory**. You are choosing a directory on the connected host; a remote host's directories aren't on your phone.

1. Check **Current directory** and choose from the directories supplied by the host.
2. Tap **Save**, check the directory shown in “Use this working directory?”, then tap **Save** again.

For a Bot, choose **Team workspace** to restore the default. For a group chat, choose **Each Bot’s own directory** to let members use their individual working directories.

If the connection or folder has changed, close the sheet and open it again. If the host refuses a directory, it may be gone, inaccessible or protected; choose another or retry.

## Duplicate a Bot

In the Bot's details, tap **Duplicate Bot**, read the explanation and confirm. The new Bot keeps its job, instructions and model settings, starts with a fresh chat and personal memory, and gets its name from the host. When a model is available, it opens with a greeting.

After copying, the app normally opens the new Bot. If it says the copy will appear in the list shortly, return to the DS Bot list to check; you don't need to duplicate it again. If disconnected, on a different host or in read-only mode, restore the connection and reopen the details before trying.
