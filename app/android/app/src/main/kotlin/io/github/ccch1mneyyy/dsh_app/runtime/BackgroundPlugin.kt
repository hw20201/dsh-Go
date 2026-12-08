package io.github.ccch1mneyyy.dsh_app.runtime

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.github.ccch1mneyyy.dsh_app.remote.RemoteBackgroundService

/** System background access and remote connection resources, independent of an on-device engine. */
class BackgroundPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.ActivityResultListener, PluginRegistry.RequestPermissionsResultListener {
    private lateinit var app: Context
    private lateinit var methods: MethodChannel
    private lateinit var remoteMethods: MethodChannel
    private var binding: ActivityPluginBinding? = null
    private var batteryReply: MethodChannel.Result? = null
    private var locationReply: MethodChannel.Result? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        app = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, "dsh/background")
        remoteMethods = MethodChannel(binding.binaryMessenger, "io.github.ccch1mneyyy.dsh_app/remote_background")
        methods.setMethodCallHandler(this)
        remoteMethods.setMethodCallHandler { call, result ->
            respond(result) {
                when (call.method) {
                    "requestRemoteLocation" -> requestLocation(result)
                    "setRemoteActive", "setRemoteAudio", "setRemoteLocation" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled == null) result.error("bad_args", "Expected a boolean", null)
                        else {
                            when (call.method) {
                                "setRemoteActive" -> RemoteBackgroundService.setRemoteActive(app, enabled)
                                "setRemoteAudio" -> RemoteBackgroundService.setRemoteAudio(enabled)
                                "setRemoteLocation" -> RemoteBackgroundService.setRemoteLocation(enabled)
                            }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        remoteMethods.setMethodCallHandler(null)
        detachActivity(cancel = true)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = detachActivity(cancel = false)
    override fun onDetachedFromActivity() = detachActivity(cancel = true)

    private fun detachActivity(cancel: Boolean) {
        binding?.removeActivityResultListener(this)
        binding?.removeRequestPermissionsResultListener(this)
        binding = null
        if (cancel) {
            batteryReply?.success(false)
            batteryReply = null
            finishLocation(false)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) = respond(result) {
        when (call.method) {
            "batteryExempt" -> result.success(batteryExempt())
            "requestBatteryExempt" -> requestBattery(result)
            "backgroundSettings" -> result.success(mapOf("vendor" to vendor(), "label" to label()))
            "openBackgroundSettings" -> result.success(openVendor(VendorSettings.Switch.BACKGROUND))
            "openVendorSettings" -> {
                val selected = VendorSettings.Switch.parse(call.argument<String>("switch"))
                if (selected == null) result.error("bad_args", "Unknown vendor setting", null)
                else result.success(openVendor(selected))
            }
            "networkMetered" -> result.success((app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered)
            "backgroundProtection" -> result.success(RemoteBackgroundService.backgroundStatus(app))
            "setBackgroundProtection" -> {
                val args = call.arguments as? Map<*, *>
                if (args == null || args.keys.any { it !in setOf("audioEnabled", "locationEnabled", "taskEnabled") } ||
                    args.values.any { it !is Boolean }) {
                    result.error("bad_args", "Expected background preference booleans", null)
                } else if (args["taskEnabled"] == true) {
                    result.error("background_task_unsupported", "This platform has no local engine task grant", null)
                } else {
                    (args["audioEnabled"] as? Boolean)?.let(RemoteBackgroundService::setRemoteAudio)
                    (args["locationEnabled"] as? Boolean)?.let(RemoteBackgroundService::setRemoteLocation)
                    result.success(RemoteBackgroundService.backgroundStatus(app))
                }
            }
            "openBackgroundProtectionSettings" -> result.success(openAppDetails())
            else -> result.notImplemented()
        }
    }

    private inline fun respond(result: MethodChannel.Result, operation: () -> Unit) {
        try {
            operation()
        } catch (_: RuntimeException) {
            if (batteryReply === result) batteryReply = null
            if (locationReply === result) locationReply = null
            result.error("background_unavailable", "The system background setting could not be accessed", null)
        }
    }

    private fun activity(): Activity? = binding?.activity?.takeUnless { it.isFinishing || it.isDestroyed }
    private fun vendor(): String? = VendorSettings.vendorOf(Build.MANUFACTURER, Build.BRAND)
    private fun label(): String = app.packageManager.getApplicationLabel(app.applicationInfo).toString()
    private fun batteryExempt(): Boolean = (app.getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(app.packageName)
    private fun granted(permission: String): Boolean = app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    private fun hasCoarseLocation(): Boolean = granted(Manifest.permission.ACCESS_COARSE_LOCATION)
    private fun hasBackgroundLocation(): Boolean = hasCoarseLocation() &&
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION))

    private fun locationEnabled(): Boolean {
        val manager = app.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) manager.isLocationEnabled
        else manager.getProviders(true).any { it != LocationManager.PASSIVE_PROVIDER }
    }

    private fun requestBattery(result: MethodChannel.Result) {
        if (batteryReply != null) {
            result.error("background_request_busy", "A battery setting request is already open", null)
            return
        }
        if (batteryExempt()) { result.success(true); return }
        val host = activity()?.takeIf { it.hasWindowFocus() }
        if (host == null) { result.success(false); return }
        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${app.packageName}"))
        if (intent.resolveActivity(app.packageManager) == null) { result.success(false); return }
        batteryReply = result
        try {
            host.startActivityForResult(intent, BATTERY_REQUEST)
        } catch (_: RuntimeException) {
            batteryReply = null
            result.error("background_unavailable", "The battery setting could not be opened", null)
        }
    }

    private fun requestLocation(result: MethodChannel.Result) {
        if (locationReply != null) {
            result.error("background_request_busy", "A location permission request is already open", null)
            return
        }
        val host = activity()?.takeIf { it.hasWindowFocus() }
        if (host == null) { result.success(false); return }
        locationReply = result
        if (!hasCoarseLocation()) host.requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), COARSE_REQUEST)
        else requestBackgroundLocation()
    }

    private fun requestBackgroundLocation() {
        val host = activity()
        if (host == null || !hasCoarseLocation()) { finishLocation(false); return }
        if (hasBackgroundLocation()) { finishOrOpenLocationSettings(); return }
        if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) {
            host.requestPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), BACKGROUND_REQUEST)
        } else {
            openLocationPage(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${app.packageName}")), BACKGROUND_SETTINGS)
        }
    }

    private fun finishOrOpenLocationSettings() {
        if (!hasBackgroundLocation()) { finishLocation(false); return }
        if (locationEnabled()) finishLocation(true)
        else openLocationPage(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), LOCATION_SETTINGS)
    }

    private fun openLocationPage(intent: Intent, requestCode: Int) {
        val host = activity()
        if (host == null || intent.resolveActivity(app.packageManager) == null) { finishLocation(false); return }
        try { host.startActivityForResult(intent, requestCode) }
        catch (_: RuntimeException) { finishLocation(false) }
    }

    private fun finishLocation(granted: Boolean) {
        val result = locationReply
        locationReply = null
        result?.success(granted)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != COARSE_REQUEST && requestCode != BACKGROUND_REQUEST) return false
        val result = locationReply ?: return true
        respond(result) {
            if (requestCode == COARSE_REQUEST && hasCoarseLocation()) requestBackgroundLocation()
            else if (requestCode == BACKGROUND_REQUEST && hasBackgroundLocation()) finishOrOpenLocationSettings()
            else finishLocation(false)
        }
        return true
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            BATTERY_REQUEST -> {
                val result = batteryReply ?: return true
                batteryReply = null
                respond(result) { result.success(batteryExempt()) }
            }
            BACKGROUND_SETTINGS -> {
                val result = locationReply ?: return true
                respond(result) { finishOrOpenLocationSettings() }
            }
            LOCATION_SETTINGS -> {
                val result = locationReply ?: return true
                locationReply = null
                respond(result) { result.success(hasBackgroundLocation() && locationEnabled()) }
            }
            else -> return false
        }
        return true
    }

    private fun openVendor(selected: VendorSettings.Switch): String? {
        val vendor = vendor()
        for (page in VendorSettings.pages(vendor, selected)) {
            val intent = if (page.cls != null) Intent().setComponent(ComponentName(page.pkg, page.cls))
            else Intent(page.action).setPackage(page.pkg)
            page.packageExtra?.let { intent.putExtra(it, app.packageName) }
            page.labelExtra?.let { intent.putExtra(it, label()) }
            if (open(intent)) return vendor ?: "app"
        }
        return if (openAppDetails()) "app" else null
    }

    private fun openAppDetails(): Boolean = open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${app.packageName}")))

    private fun open(intent: Intent): Boolean {
        val info = intent.resolveActivityInfo(app.packageManager, 0) ?: return false
        if (!info.exported || !info.enabled || !info.applicationInfo.enabled) return false
        return try {
            val host = activity()
            if (host != null) host.startActivity(intent)
            else app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: RuntimeException) { false }
    }

    private companion object {
        const val BATTERY_REQUEST = 4820
        const val COARSE_REQUEST = 4821
        const val BACKGROUND_REQUEST = 4822
        const val BACKGROUND_SETTINGS = 4823
        const val LOCATION_SETTINGS = 4824
    }
}
