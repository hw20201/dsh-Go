package io.github.ccch1mneyyy.dsh_app.update.shell

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Completion belongs to one cleanup attempt, never to a later bind using the same tag. */
internal class ShizukuCleanup {
    private val done = CountDownLatch(1)
    private var failure: String? = null

    fun complete(reasonCode: String?) {
        failure = reasonCode
        done.countDown()
    }

    fun await(timeout: Long, unit: TimeUnit): String? =
        if (done.await(timeout, unit)) failure else "unbindTimeout"
}

internal fun shizukuUnbind(detach: () -> Unit, remove: () -> Unit): String? {
    // API 13.1.5 recreates a missing local connection on detach; failed removal remains retryable.
    val detached = runCatching(detach).isSuccess
    val removed = runCatching(remove).isSuccess
    return if (detached && removed) null else "unbindFailed"
}
