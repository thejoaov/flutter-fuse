package dev.fuse.modules.battery

import android.content.Context
import android.os.BatteryManager

class Battery(private val context: Context) : BatterySpec {
    override suspend fun level(): Long? {
        val manager = context.getSystemService(BatteryManager::class.java)
        val level = manager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        return level.takeIf { it in 0..100 }?.toLong()
    }
}
