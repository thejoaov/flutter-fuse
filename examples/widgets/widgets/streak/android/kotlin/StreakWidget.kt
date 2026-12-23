package dev.fuse.streaks.widget

import android.content.Context
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.fillMaxSize
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import es.antonborri.home_widget.HomeWidgetGlanceState
import es.antonborri.home_widget.HomeWidgetGlanceStateDefinition

class StreakWidget : GlanceAppWidget() {
  override val stateDefinition = HomeWidgetGlanceStateDefinition()

  override suspend fun provideGlance(context: Context, id: GlanceId) {
    provideContent {
      val days = currentState<HomeWidgetGlanceState>().preferences.getInt("days", 0)
      GlanceTheme {
        Column(
          modifier = GlanceModifier.fillMaxSize().background(GlanceTheme.colors.widgetBackground),
          verticalAlignment = Alignment.CenterVertically,
          horizontalAlignment = Alignment.CenterHorizontally,
        ) {
          Text("$days", style = TextStyle(color = GlanceTheme.colors.primary, fontSize = 34.sp))
          Text("days in a row", style = TextStyle(color = GlanceTheme.colors.onSurface))
        }
      }
    }
  }
}

class StreakReceiver : GlanceAppWidgetReceiver() {
  override val glanceAppWidget = StreakWidget()
}
