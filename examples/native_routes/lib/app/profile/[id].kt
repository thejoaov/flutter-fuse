import androidx.compose.runtime.*
import androidx.compose.material3.*
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import kotlinx.coroutines.launch

private const val defaultTab = "overview"

@Composable
fun ProfileScreen(
    id: String,
    @FuseQuery tag: List<String>? = null,
    @FuseQuery tab: String = defaultTab,
) {
    val router = LocalFuseRouter.current
    var city by remember { mutableStateOf("Select city") }
    val scope = rememberCoroutineScope()
    var locked by remember { mutableStateOf(false) }
    var attempt by remember { mutableStateOf<FuseExitAttempt?>(null) }
    FuseCanPop(!locked) { attempt = it }
    FuseFocusEffect(dependencies = listOf(id)) {
        attempt = null
        null
    }
    Column(Modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) {
        Text("Compose · $id · $tab · ${tag?.joinToString()}")
        Button(onClick = {
            scope.launch {
                city = router.pushForResult<String>(Routes.cities()) ?: "Select city"
            }
        }) { Text(city) }
        if (router.canOpen(Routes.settings())) {
            Button(onClick = {
                scope.launch {
                    city = router.pushForResult<String>(Routes.settings()) ?: city
                }
            }) { Text("Select in Compose") }
        }
        Button(onClick = { locked = !locked }) { Text(if (locked) "Unlock exit" else "Lock exit") }
        attempt?.let { confirmation ->
            Button(onClick = { confirmation.retry() }) { Text("Confirm exit") }
        }
        Button(onClick = { router.back(result = city) }) { Text("Return to Flutter") }
    }
}
