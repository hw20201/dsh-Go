package io.github.ccch1mneyyy.dsh_app.update.shell

/** Setup probe protocol; the limits fields remain wire-compatible with existing update clients. */
object ShellProtocol {
    const val REVISION = "dsh.android-shell.v1"
    const val TAG = "dsh.android-shell"
    const val DEFAULT_TIMEOUT_MS = 30_000L
    const val MAX_TIMEOUT_MS = 60_000L
    const val MAX_OUTPUT_BYTES = 64 * 1024
    const val MAX_COMMAND_BYTES = 2048
    const val RPC_TIMEOUT_MS = 5_000L

    fun validUid(backend: String, uid: Int): Boolean = when (backend) {
        "adb" -> uid == 2000
        "shizuku" -> uid == 2000 || uid == 0
        else -> false
    }

    fun failure(code: String): Map<String, Any?> = mapOf("ok" to false, "errorCode" to code)
}
