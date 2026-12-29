package com.fuse.fuse_router

import android.content.Context
import android.view.ContextThemeWrapper
import android.view.MenuItem
import android.view.View
import android.widget.Toolbar
import com.google.android.material.tabs.TabLayout
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

private const val TYPE = "fuse_router/bar"

class FuseRouterPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding.platformViewRegistry.registerViewFactory(TYPE, object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
            override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
                Bar(context, viewId, binding.binaryMessenger, args as Map<*, *>)
        })
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {}
}

private class Bar(context: Context, id: Int, messenger: BinaryMessenger, initial: Map<*, *>) : PlatformView {
    private val channel = MethodChannel(messenger, "$TYPE/$id")
    private val theme = ContextThemeWrapper(context, com.google.android.material.R.style.Theme_MaterialComponents_DayNight_NoActionBar)
    private val bar: View = if (initial["title"] == null) TabLayout(theme) else Toolbar(theme)
    private var updating = false
    private var labels = emptyList<String>()

    init {
        if (bar is TabLayout) {
            bar.tabMode = TabLayout.MODE_AUTO
            bar.addOnTabSelectedListener(object : TabLayout.OnTabSelectedListener {
                override fun onTabSelected(tab: TabLayout.Tab) = tap(tab.position)
                override fun onTabReselected(tab: TabLayout.Tab) = tap(tab.position)
                override fun onTabUnselected(tab: TabLayout.Tab) {}
            })
        }
        update(initial)
        channel.setMethodCallHandler { call, result ->
            if (call.method == "update") {
                update(call.arguments as Map<*, *>)
                result.success(null)
            } else result.notImplemented()
        }
    }

    private fun tap(index: Int) {
        if (!updating) channel.invokeMethod("tap", index)
    }

    private fun update(data: Map<*, *>) {
        updating = true
        val next = (data["labels"] as List<*>).filterIsInstance<String>()
        when (bar) {
            is TabLayout -> {
                if (labels != next) {
                    bar.removeAllTabs()
                    next.forEach { bar.addTab(bar.newTab().setText(it), false) }
                }
                val selected = data["selected"] as Int
                if (selected != bar.selectedTabPosition) {
                    bar.selectTab(if (selected < 0) null else bar.getTabAt(selected))
                }
            }
            is Toolbar -> {
                bar.title = data["title"] as String
                bar.navigationIcon = if (data["back"] == true) theme.getDrawable(android.R.drawable.ic_menu_revert) else null
                bar.navigationContentDescription = theme.getString(androidx.appcompat.R.string.abc_action_bar_up_description)
                bar.setNavigationOnClickListener { tap(-1) }
                if (labels != next) {
                    bar.menu.clear()
                    next.forEachIndexed { i, title ->
                        bar.menu.add(0, i + 1, i, title).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
                    }
                    bar.setOnMenuItemClickListener { tap(it.itemId - 1); true }
                }
            }
        }
        labels = next
        updating = false
    }

    override fun getView() = bar
    override fun dispose() { channel.setMethodCallHandler(null) }
}
