import androidx.compose.runtime.*
import androidx.compose.material3.Text
import kotlinx.coroutines.delay

private data class UiState(val title: String)
private object Defaults { const val title = "Recife" }
private fun label() = Defaults.title

@Composable
fun Reply(@FuseQuery title: String = Defaults.title, slug: List<String>, @FuseQuery tag: List<String>? = null) {
    val router = LocalFuseRouter.current
    val state = UiState(sharedTitle(title))
    Text(state.title)
    LaunchedEffect(Unit) {
        delay(500)
        val valid = slug == listOf("0042", "books") && tag == listOf("a", "b") &&
            router.params["slug"] == "0042" && router.query["slug"] == "99"
        router.back(result = mapOf("items" to listOf(if (valid && label() == state.title) state.title else "invalid", null)))
    }
}
