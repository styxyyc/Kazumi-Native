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

class MainActivity : ComponentActivity() {
    private lateinit var session: Session
    internal val appearance by lazy {Appearance(getSharedPreferences("appearance",MODE_PRIVATE))}
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        session = Session(Catalog(applicationContext), Library(applicationContext))
        savedInstanceState?.let {
            session.tab = it.getInt("tab")
            session.onlineQuery.submit(it.getString("query").orEmpty())
            session.localSearch=it.getBoolean("local")
            session.deviceQuery.submit(it.getString("localQuery").orEmpty())
            session.detail = it.getString("show")?.let { json -> Show.read(JSONObject(json)) }
            session.selected = it.getInt("episode",1)
        }
        if(savedInstanceState==null && intent.action==android.content.Intent.ACTION_SEND && intent.type?.startsWith("video/")==true){
            @Suppress("DEPRECATION")
            val uri=runCatching {intent.getParcelableExtra<android.net.Uri>(android.content.Intent.EXTRA_STREAM)}.getOrNull()
            if(uri?.scheme=="content" && !uri.authority.isNullOrBlank()) session.privateShow(uri)
        }
        if(savedInstanceState==null)openReminder(intent)
        setContent {
            KazumiTheme(appearance) {
                Surface(Modifier.fillMaxSize()) { CompositionLocalProvider(LocalPosterColumns provides appearance.columns,LocalLibrary provides session.library,LocalArtworkRetry provides session.refresh){Shell(session,this)} }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        session.library.reminders.restore(onlyMissing=true)
    }

    override fun onNewIntent(intent:android.content.Intent) {
        super.onNewIntent(intent)
        openReminder(intent)
    }

    private fun openReminder(intent:android.content.Intent) {
        val show=session.library.reminders.fromIntent(intent) ?: return
        session.playing=false
        session.switchTo(2,false)
        session.open(show)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putInt("tab",session.tab)
        outState.putString("query",session.onlineQuery.keyword)
        outState.putBoolean("local",session.localSearch)
        outState.putString("localQuery",session.deviceQuery.input)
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
    internal val onlineQuery=SearchModel()
    internal val deviceQuery=SearchModel()
    var localSearch by mutableStateOf(false)
    internal val feeds=mutableStateMapOf<Feed,FeedPage>()
    internal var failedFeeds by mutableStateOf<Set<Feed>>(emptySet())
    internal var date by mutableStateOf(java.time.LocalDate.now())
    internal val morePopular=mutableStateMapOf<Int,List<Show>>()
    internal val archives=mutableStateMapOf<Quarter,List<Show>>()
    val recommendations get()=(popular.orEmpty()+season.orEmpty()+today.orEmpty()+ranked.orEmpty()).distinctBy {it.id}
    val today get()=week?.get(dayIndex(date))
    var libraryTab by mutableStateOf("喜爱")
    var libraryPanel by mutableStateOf("")
    val week get()=feeds[Feed.WEEK]?.rows
    var recentIndex by mutableStateOf(emptyList<Show>())
    val season get()=feeds[Feed.SEASON]?.rows?.get(0) ?: recentIndex.takeIf {it.isNotEmpty()}
    val ranked get()=feeds[Feed.RANKED]?.rows?.get(0)
    val popular get()=feeds[Feed.POPULAR]?.rows?.get(0)
        ?: if(Feed.POPULAR in failedFeeds)week?.values?.flatten()?.distinctBy {it.id}?.sortedByDescending{it.votes}?.take(18) else null
    var refresh by mutableIntStateOf(0)
    internal var refreshing by mutableStateOf(false)


    var incoming by mutableStateOf<android.net.Uri?>(null)
    fun privateShow(uri:android.net.Uri?=null){
        val id=library.newPrivateId()
        incoming=uri
        detail=Show(id,"私人作品","","",0,"","","")
        edit(1)
    }
    private val parents=mutableListOf<Pair<Show,Int>>()
    private data class Trail(val work:Show,val episode:Int,val parents:List<Pair<Show,Int>>)
    private val trails=mutableMapOf<Int,Trail>()

    // Bottom tabs preserve where the viewer left off. Explicit shortcuts open the requested root.
    fun switchTo(index:Int,restore:Boolean=true){
        if(index!=tab)detail?.let {trails[tab]=Trail(it,selected,parents.toList())}
        val prior=trails.remove(index)?.takeIf{restore && index!=tab}
        parents.clear()
        sourceDialog=false
        incoming=null
        requested=null
        lookup=null
        rulePage=""
        tab=index
        detail=prior?.work?.let { work->
            if(work.id<0)library.shows.firstOrNull {it.id==work.id} ?: work else work
        }
        selected=prior?.episode ?: 1
        if(prior!=null)parents.addAll(prior.parents)
    }
    fun popDetail(){
        val prev=parents.removeLastOrNull()
        detail=prev?.first
        if(prev!=null)selected=prev.second
    }
    fun open(show: Show, play: Boolean = false) {
        detail?.let{if(it.id!=show.id){if(parents.size>=12)parents.removeAt(0);parents.add(it to selected)}}
        detail = show
        val last=library.latest(show.id)
        selected=last?.let {library.continueAt(show,it)?.episode ?: it.episode} ?: library.bound(show.id).firstOrNull() ?:1
        if (play) play(selected)
    }
    internal var lookup by mutableStateOf<AutoLookup?>(null)
    fun play(n: Int, choice:Source?=null) {
        requested=choice
        selected=n
        val show=requireNotNull(detail)
        val bound=library.source(show.id,n)!=null
        lookup=if(!bound && show.id>0 && library.auto && library.rules.any {it.enabled})
            library.autoLookup(show,n) else null
        playing=bound || lookup!=null
        sourceDialog=!playing
        rulePage=""
    }
    fun edit(n: Int) {
        lookup=null
        selected = n
        playing = false
        sourceDialog = true
    }
}
