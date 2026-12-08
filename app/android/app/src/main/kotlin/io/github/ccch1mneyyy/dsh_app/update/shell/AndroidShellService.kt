package io.github.ccch1mneyyy.dsh_app.update.shell

import android.content.Context
import android.os.Binder
import android.os.Bundle
import android.os.IBinder
import android.os.IInterface
import android.os.Parcel
import android.os.Process
import java.io.FileDescriptor
import java.io.FileOutputStream
import java.util.UUID
import kotlin.system.exitProcess

internal class ShellHost {
    private val instance = UUID.randomUUID().toString()
    fun handle(request: Bundle): Bundle {
        if (request.getString("revision") != ShellProtocol.REVISION) return shellBundle(ShellProtocol.failure("protocolMismatch"))
        val result = when (request.getString("op")) {
            "probe" -> mapOf("ok" to true, "revision" to ShellProtocol.REVISION, "instance" to instance, "uid" to Process.myUid())
            "destroy" -> mapOf("ok" to true)
            else -> ShellProtocol.failure("invalidArguments")
        }
        return shellBundle(result)
    }
}

interface IAndroidShell : IInterface {
    fun execute(request: Bundle): Bundle
    abstract class Stub : Binder(), IAndroidShell {
        init { attachInterface(this, DESCRIPTOR) }
        override fun asBinder(): IBinder = this
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags)
            data.enforceInterface(DESCRIPTOR)
            val result = execute(data.readBundle(javaClass.classLoader) ?: Bundle())
            reply?.writeNoException()
            reply?.writeBundle(result)
            return true
        }
    }
    companion object {
        const val DESCRIPTOR = "io.github.ccch1mneyyy.dsh_app.update.shell.IAndroidShell"
        const val DESTROY = 16777115
        fun remote(binder: IBinder): IAndroidShell = object : IAndroidShell {
            override fun asBinder(): IBinder = binder
            override fun execute(request: Bundle): Bundle {
                val data = Parcel.obtain()
                val reply = Parcel.obtain()
                try {
                    data.writeInterfaceToken(DESCRIPTOR)
                    data.writeBundle(request)
                    if (!binder.transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0)) throw java.io.IOException("protocolMismatch")
                    reply.readException()
                    return reply.readBundle(javaClass.classLoader) ?: throw java.io.IOException("protocolMismatch")
                } finally { data.recycle(); reply.recycle() }
            }
        }
    }
}

/** Shizuku instantiates this Binder, not an Android Service. */
@androidx.annotation.Keep
class AndroidShellService(context: Context) : IAndroidShell.Stub() {
    private val appUid = context.applicationInfo.uid
    private val host = ShellHost()
    private fun checkCaller() {
        val caller = Binder.getCallingUid()
        if (caller != appUid && caller != Process.myUid()) throw SecurityException("identityChanged")
    }
    override fun execute(request: Bundle): Bundle { checkCaller(); return host.handle(request) }
    override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
        if (code == IAndroidShell.DESTROY) {
            checkCaller()
            data.enforceInterface(IAndroidShell.DESCRIPTOR)
            exitProcess(0)
        }
        return super.onTransact(code, data, reply, flags)
    }
}

/** Self-ADB setup probe; EOF releases its private process. */
@androidx.annotation.Keep
object AndroidShellMain {
    @JvmStatic
    fun main(args: Array<String>) {
        val host = ShellHost()
        val output = FileOutputStream(FileDescriptor.out)
        try {
            output.write(ShellWire.magic); output.flush()
            while (true) {
                val bytes = ShellWire.read(System.`in`) ?: break
                val request = Bundles.unmarshal(bytes)
                ShellWire.write(output, Bundles.marshal(host.handle(request)))
                if (request.getString("op") == "destroy") break
            }
        } catch (_: Exception) {
            // Protocol loss retires this host; never print command data into the control stream.
        }
    }
}
