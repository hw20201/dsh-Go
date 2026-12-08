# Remote hosts

dsh-Go connects to DSH on your computer or server. Chats, workspaces and plugins belong to the connected host. The current app has no phone-local engine installation, startup, Linux environment, reset or uninstall entry, and opening the app does not start a phone-local engine.

## First launch

The first time you open the app, connect to DSH on your computer or server without installing an engine on the phone.

## Switch hosts

Open the chat list and tap the current host's name at the bottom to open **Switch host**, then choose a saved remote host. With no remote hosts yet, tap **Connect a computer or server**; otherwise tap **Manage remote hosts**.

Tap the icon to the left of the host name for details: remote hosts show their name, connection status and current network path, with an on-demand latency measurement where supported. The host name and dropdown arrow still switch hosts.

<!-- nav: remoteSwitchHost,remoteManageHosts -->
`Switch host › Manage remote hosts` · [Open](dshgo://open/remote)

It's in Settings too:

<!-- nav: commonSettings,commonRemoteHost -->
`Settings › Remote host`

On launch, the app reconnects to the host you used last. Saved hosts stay, and you can connect to them by hand any time.

## Add an SSH host

The host needs SSH enabled and DSH installed (`npm i -g @deepseek-ai/dsh`).

1. On the remote hosts page, tap **Add SSH host**.
2. Enter the **Host** and **Username**. **Port** defaults to 22. The name is optional.
3. Sign in with a **Password** or a **Private key**. You can **Import from file**, and add a **Private key passphrase (optional)**. Passwords and keys stay on this phone.
4. **Instance management** defaults to **Managed**: **Start command** defaults to `dsh web`; if you installed DSH with nvm, enter its full path. For an instance you manage yourself, select **Attach only** and enter its **Remote DSH port** and **DSH launch token** from its launch URL. **Working directory (optional)** is where new chats start; use an absolute path in attach-only mode.
5. Tap **Test connection**. The first time, **Trust this host?** appears: check the fingerprint on the host, and tap **Trust and connect** if it matches.
6. Tap **Save**, then select the host in the list.

In managed mode, testing starts or reuses DSH on the host, and it keeps running afterwards. **Attach only** opens an SSH tunnel to the specified port on remote `127.0.0.1`. It never discovers instances, starts, stops or restarts DSH, or reads/writes managed state files. Start the instance yourself first and keep it running. If connection fails, check the port and token; the app never restarts it as a repair. The token stays in secure storage on this phone, like the SSH password and private key.

Managed mode refuses to replace a live instance whose start command differs or launch log is missing. A rejected token or refused reused port never authorizes a restart either. Check the settings or use **Attach only** first. If you really intend to replace the app-recorded instance, choose **Restart managed DSH** in the DSH section of Edit host and confirm. This may interrupt other clients and active chats; normal **Test connection** never performs it. Confirmed dead managed processes can still be started automatically.

**SSH compression** is on by default, negotiating compression after authentication. Unsupported servers continue uncompressed. Turn it off in the host form if needed; save and establish a new SSH connection to apply.

To change or delete a host, tap **Edit** next to it to open **Edit host**; **Delete this host** is at the bottom. Deleting removes only the settings, password, key and launch token saved on this phone; DSH and chats on the host stay.

## Add a direct host

Direct connections use the existing DSH HTTP/WebSocket service without SSH or DSH Remote relay. The phone must be able to reach the server address; the app does not configure the server's listener, proxy or network.

1. On the remote hosts page, tap **Add a direct host**.
2. Enter the **Server address**, preserving the service's actual path prefix, for example `https://example.com/dsh/`.
3. Enter the **Login token** from the DSH launch URL. If the server has HTTP Basic Auth in front of it, also fill in its username and password.
4. Tap **Test connection**, then **Save** and select the host.

The launch token, session cookie and Basic Auth password stay in system secret storage, separate from ordinary host configuration. Direct hosts use the same chat, workspace, file, terminal, plugin and Bot capabilities, according to the host's support.

DSH Remote sign-in, QR pairing, Relay/P2P/TURN/WebRTC routes, compact history and Remote-only conversation backup/restore entries have been removed. Direct HTTP/WebSocket and SSH above remain the two supported connection methods.
