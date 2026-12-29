import androidx.compose.material3.*
import androidx.compose.runtime.Composable

@Composable
fun SettingsScreen() {
    val router = LocalFuseRouter.current
    Button(onClick = { router.back(result = "Recife") }) { Text("Recife") }
}
