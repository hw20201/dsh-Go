package io.github.ccch1mneyyy.dsh_app.update

import android.app.Activity
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.update.shell.AndroidShellController
import java.util.concurrent.Executors

/** Permission and pairing setup for privileged updates; never accepts a shell command. */
class UpdateShellPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var setup: AndroidShellController
    private val main = Handler(Looper.getMainLooper())
    private var worker = Executors.newSingleThreadExecutor()
    private var activity: Activity? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        setup = AndroidShellController(binding.applicationContext)
        if (worker.isShutdown) worker = Executors.newSingleThreadExecutor()
        channel = MethodChannel(binding.binaryMessenger, "dsh/update-shell")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        setup.cancelAll()
        worker.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) { activity = binding.activity }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onDetachedFromActivity() { activity = null }

    private fun read(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            val value = runCatching(action).getOrElse { mapOf("ok" to false, "errorCode" to "connectFailed") }
            main.post { result.success(value) }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "androidShellStatus" -> read(result) { setup.status() }
            "configureAndroidShell" -> {
                val enabled = call.argument<Boolean>("enabled")
                val backend = call.argument<String>("backend")
                if (enabled == null || backend == null) {
                    result.success(mapOf("ok" to false, "errorCode" to "invalidArguments"))
                } else read(result) { setup.configure(enabled, backend) }
            }
            "androidShellRequestPermission" -> result.success(
                activity?.let { !it.isFinishing && !it.isDestroyed && it.hasWindowFocus() } == true &&
                    runCatching { setup.requestShizukuPermission() }.getOrDefault(false),
            )
            "androidShellStartPairing" -> read(result) { setup.startAdbPairing() }
            "androidShellPair" -> {
                val code = call.argument<String>("code")
                if (code == null) result.success(mapOf("ok" to false, "errorCode" to "invalidArguments"))
                else read(result) { setup.pairAdb(code, call.argument<Int>("port")) }
            }
            "androidShellConnect" -> read(result) { setup.connect(call.argument<Int>("port")) }
            "androidShellStop" -> { setup.cancelAll(); result.success(true) }
            else -> result.notImplemented()
        }
    }
}
