package io.github.ccch1mneyyy.dsh_app.update.shell

import android.os.Bundle
import android.os.Parcel

/** Bundle ↔ bytes via Parcel (Android only). Requests/responses hold primitives, String[] and byte[]. */
object Bundles {
    fun marshal(bundle: Bundle): ByteArray {
        val parcel = Parcel.obtain()
        try {
            parcel.writeBundle(bundle)
            return parcel.marshall()
        } finally {
            parcel.recycle()
        }
    }

    fun unmarshal(bytes: ByteArray): Bundle {
        val parcel = Parcel.obtain()
        try {
            parcel.unmarshall(bytes, 0, bytes.size)
            parcel.setDataPosition(0)
            return parcel.readBundle(Bundles::class.java.classLoader) ?: Bundle()
        } finally {
            parcel.recycle()
        }
    }
}
