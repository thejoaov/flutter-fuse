import androidx.compose.runtime.*
import androidx.compose.material3.Text
import kotlinx.coroutines.*

private data class UiState(val title: String)
private object Defaults { const val title = "Start" }
private fun label() = Defaults.title

@Composable
fun Probe(@FuseQuery title: String = Defaults.title) {
    val router = LocalFuseRouter.current
    var starts by remember { mutableIntStateOf(0) }
    var stops by remember { mutableIntStateOf(0) }
    FuseFocusEffect {
        starts++
        val cleanup: () -> Unit = { stops++ }
        cleanup
    }
    FuseCanPop(false) { it.retry() }
    val state = UiState(sharedTitle(title))
    Text(state.title)
    LaunchedEffect(Unit) {
        delay(500)
        val href = Routes.reply(slug = listOf("0042", "books"), tag = listOf("a","b")) + "&slug=99"
        val result = router.pushForResult<Map<String, List<String?>>>(href)
        delay(500)
        val mismatch = try {
            router.pushForResult<String>(href)
            false
        } catch (e: FuseRouteError) {
            e.code == "typeMismatch"
        }
        delay(500)
        val waiting = async { router.pushForResult<String>(href) }
        delay(200)
        waiting.cancelAndJoin()
        delay(1000)
        val value = if (state.title == "Start" && label() == state.title && starts == 4 && stops == 3 && mismatch && waiting.isCancelled) result?.get("items")?.first()
            else "focus=$starts/$stops mismatch=$mismatch"
        router.back(result = value)
    }
}
