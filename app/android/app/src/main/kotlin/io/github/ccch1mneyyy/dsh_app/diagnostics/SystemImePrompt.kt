package io.github.ccch1mneyyy.dsh_app.diagnostics

import android.app.Activity
import io.flutter.plugin.common.MethodChannel

/** Privileged IME collection was part of the removed phone-control runtime. */
internal class SystemImePrompt {
    fun attach(activity: Activity) {}
    fun detach() {}
    fun cancel() {}
    fun collect(result: MethodChannel.Result) { result.success(SystemImeEvidence.result("unsupported")) }
}
