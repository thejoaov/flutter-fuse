package dev.fuse.streaks.goals

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import androidx.glance.Button
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.action.ActionParameters
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Column
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.padding
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.fuse.fuse_widgets.FuseWidgetData
import com.fuse.fuse_widgets.fuseWidgetData

class GoalsWidget : GlanceAppWidget() {
  override suspend fun provideGlance(context: Context, id: GlanceId) = provideContent {
    GlanceTheme { Goals() }
  }

  @Composable
  private fun Goals() {
    // Saved with FuseWidgetData('goals') in Dart.
    val goals = fuseWidgetData("goals")
    Column(
      GlanceModifier.fillMaxSize().background(GlanceTheme.colors.widgetBackground).padding(16.dp)
    ) {
      Text(
        goals?.let { "${it.optInt("done")} of ${it.optInt("total")}" } ?: "Open the app",
        style = TextStyle(color = GlanceTheme.colors.onSurface),
      )
      if (goals != null) Button("Finish one", actionRunCallback<FinishGoal>())
    }
  }
}

class FinishGoal : ActionCallback {
  override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
    val goals = FuseWidgetData(context, "goals")
    goals.send("finish")
    goals.change { it.put("done", it.optInt("done") + 1) }
  }
}

class GoalsReceiver : GlanceAppWidgetReceiver() {
  override val glanceAppWidget = GoalsWidget()
}
