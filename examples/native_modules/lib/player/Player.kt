package dev.fuse.modules.player

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

@Composable
fun Player(props: PlayerProps) {
    var elapsed by rememberSaveable { mutableStateOf(0L) }
    var isPlaying by rememberSaveable { mutableStateOf(false) }

    LaunchedEffect(isPlaying, props.duration) {
        while (isPlaying) {
            delay(1000)
            elapsed += 1
            if (elapsed >= props.duration) {
                isPlaying = false
                props.onEnded(elapsed)
            }
        }
    }

    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surfaceVariant) {
        Column(
            Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(props.title, style = MaterialTheme.typography.titleMedium)
            LinearProgressIndicator(progress = { elapsed / props.duration.toFloat() })
            Button(onClick = {
                if (elapsed >= props.duration) elapsed = 0
                isPlaying = !isPlaying
            }) { Text(if (isPlaying) "Pause" else "Play") }
            Text("Compose, $elapsed of ${props.duration} s", style = MaterialTheme.typography.bodySmall)
        }
    }
}
