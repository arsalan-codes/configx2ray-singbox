package dev.arsalan.arsalan_confs

import android.app.Application
import com.tencent.mmkv.MMKV

class MyApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Must run before the Flutter engine: the VPN service reads the profile
        // hand-off keys from the multi-process MMKV instance.
        MMKV.initialize(this)
    }
}
