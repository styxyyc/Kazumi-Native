package net.kazumi.mobile

import android.os.Bundle
import android.content.pm.ActivityInfo
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat
import org.json.JSONObject

val Ink = Color(0xFF15171A)
val Teal = Color(0xFF007487)
val Muted = Color(0xFF626970)
val Mist = Color(0xFFF3F5F7)
val Aqua = Color(0xFFDDF2F4)

class MainActivity : ComponentActivity() {
    private lateinit var session: Session
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        session = Session(Catalog(applicationContext), Library(applicationContext))
        savedInstanceState?.let {
            session.tab = it.getInt("tab")
            session.query = it.getString("query").orEmpty()
            session.detail = it.getString("show")?.let { json -> Show.read(JSONObject(json)) }
            session.selected = it.getInt("episode",1)
        }
        if(savedInstanceState==null && intent.action==android.content.Intent.ACTION_SEND && intent.type?.startsWith("video/")==true){
            @Suppress("DEPRECATION")
            val uri=runCatching {intent.getParcelableExtra<android.net.Uri>(android.content.Intent.EXTRA_STREAM)}.getOrNull()
            if(uri?.scheme=="content" && !uri.authority.isNullOrBlank()) session.privateShow(uri)
        }
        setContent {
            MaterialTheme(colorScheme = lightColorScheme(
                background = Color.White, surface = Color.White, primary = Teal,
                onSurface = Ink, onBackground = Ink, secondaryContainer = Aqua,
                surfaceContainer = Mist, surfaceContainerLow = Mist, surfaceContainerHigh = Color.White
            )) {
                Surface(Modifier.fillMaxSize()) { App(session,this) }
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putInt("tab",session.tab)
        outState.putString("query",session.query)
        outState.putString("show",session.detail?.json()?.toString())
        outState.putInt("episode",session.selected)
        super.onSaveInstanceState(outState)
    }

    fun display(playing: Boolean, landscape: Boolean, forced: Boolean? = null) {
        val bars = WindowCompat.getInsetsController(window,window.decorView)
        bars.isAppearanceLightStatusBars = !playing
        bars.isAppearanceLightNavigationBars = !playing
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (landscape) bars.hide(WindowInsetsCompat.Type.systemBars())
        else bars.show(WindowInsetsCompat.Type.systemBars())
        requestedOrientation = when {
            forced == true -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            forced == false -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            playing -> ActivityInfo.SCREEN_ORIENTATION_USER
            else -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
    }
}

class Session(val catalog: Catalog, val library: Library) {
    var tab by mutableIntStateOf(0)
    var detail by mutableStateOf<Show?>(null)
    var selected by mutableIntStateOf(1)
    var rulePage by mutableStateOf("")
    var requested by mutableStateOf<Source?>(null)
    var sourceDialog by mutableStateOf(false)
    var playing by mutableStateOf(false)
    var query by mutableStateOf("")
    var results by mutableStateOf<List<Show>?>(null)
    var today by mutableStateOf<List<Show>?>(null)
    var dayError by mutableStateOf(false)
    var searchError by mutableStateOf(false)

    var incoming by mutableStateOf<android.net.Uri?>(null)
    fun privateShow(uri:android.net.Uri?=null){
        val id=(library.shows.minOfOrNull {it.id} ?: 0).coerceAtMost(0)-1
        incoming=uri
        detail=Show(id,"私人作品","","",0,"","","")
        edit(1)
    }
    fun open(show: Show, play: Boolean = false) {
        detail = show
        selected = library.latest(show.id)?.episode ?: library.bound(show.id).firstOrNull() ?: 1
        if (play) play(selected)
    }
    fun play(n: Int, choice:Source?=null) {
        requested=choice
        selected = n
        playing = library.source(requireNotNull(detail).id,n) != null
        sourceDialog = !playing
        rulePage=if(!playing && requireNotNull(detail).id>0 && library.auto && library.rules.any {it.enabled}) "auto" else ""
    }
    fun edit(n: Int) {
        selected = n
        playing = false
        sourceDialog = true
    }
}

@Composable
private fun App(s: Session, activity: MainActivity) {
    val saved = rememberSaveableStateHolder()
    val show = s.detail
    if(s.rulePage.isNotEmpty()) RulePanel(s)
    BackHandler(!s.playing && (show != null || s.tab != 0)) {
        if (show != null) s.detail = null else s.tab = 0
    }
    if (show != null) {
        if (s.playing) {
            PlayerPage(s,show,activity)
        } else {
            saved.SaveableStateProvider("detail-" + show.id) { DetailPage(s,show) }
            if (s.sourceDialog && s.rulePage.isEmpty()) Sources(s,show)
        }
    } else {
        val pages = listOf("首页","片库","历史","搜索")
        val icons = listOf(Icons.Default.Home, Icons.Default.Favorite, Icons.AutoMirrored.Filled.List, Icons.Default.Search)
        Scaffold(bottomBar = {
            NavigationBar(containerColor = Color.White, tonalElevation = 0.dp, modifier = Modifier.imePadding()) {
                pages.forEachIndexed { i, name ->
                    NavigationBarItem(s.tab == i, { s.tab = i },
                        icon = { Icon(icons[i],null) }, label = { Text(name) },
                        colors = NavigationBarItemDefaults.colors(selectedIconColor = Teal, selectedTextColor = Teal,
                            indicatorColor = Aqua, unselectedTextColor = Muted, unselectedIconColor = Muted))
                }
            }
        }) { pad ->
            Box(Modifier.fillMaxSize().padding(pad)) {
                saved.SaveableStateProvider(s.tab) {
                    when (s.tab) {
                        0 -> Home(s)
                        1 -> Shelf(s)
                        2 -> History(s)
                        3 -> SearchPage(s)
                    }
                }
            }
        }
    }
}
