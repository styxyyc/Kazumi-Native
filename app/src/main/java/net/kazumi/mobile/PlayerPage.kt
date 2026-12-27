package net.kazumi.mobile

import android.content.res.Configuration
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.lazy.LazyColumn
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.*
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.delay

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun PlayerPage(s: Session, show: Show, activity: MainActivity) {
    var forced by remember { mutableStateOf<Boolean?>(null) }
    val horizontal = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    val full = forced ?: horizontal
    val n = s.selected
    val options=remember(n,s.requested) {
        (listOfNotNull(s.requested)+s.library.active(show.id,n)).distinctBy {it.uri}
    }
    var index by remember(n) {mutableIntStateOf(0)}
    val source=options.getOrNull(index) ?: return
    var attempt by remember(n) {mutableIntStateOf(0)}
    val prefs=remember {activity.getSharedPreferences("viewer",0)}
    var speed by remember {mutableFloatStateOf(prefs.getFloat("speed",1f))}
    var resume by remember {mutableStateOf(prefs.getBoolean("resume",true))}
    var auto by remember {mutableStateOf(prefs.getBoolean("auto",true))}
    var step by remember {mutableIntStateOf(prefs.getInt("step",10))}
    var intro by remember {mutableIntStateOf(prefs.getInt("intro"+show.id,0))}
    var outro by remember {mutableIntStateOf(prefs.getInt("outro"+show.id,0))}
    var locked by remember {mutableStateOf(false)}
    fun back() {
        if(locked){locked=false;return}
        if (full) forced = false else s.playing = false
    }
    BackHandler {back()}
    LaunchedEffect(full,forced) {
        activity.display(true,full,forced)
    }
    DisposableEffect(Unit) { onDispose {activity.display(false,false)} }
    val bound = remember(show.id) { s.library.bound(show.id) }
    val max = maxOf(show.count,n,bound.maxOrNull() ?: 1,s.library.directory(show.id).maxOfOrNull {it.number} ?: 1)
    val layers=remember(show.id,n){TextLayers(activity.applicationContext,show.id,n)}
    LaunchedEffect(layers){layers.restore()}
    key(n,attempt,index) {
        val player = remember {
            ExoPlayer.Builder(activity).build().apply {
                setAudioAttributes(AudioAttributes.DEFAULT,true)
                setHandleAudioBecomingNoisy(true)
            }
        }
        var tracks by remember {mutableStateOf(Tracks.EMPTY)}
        val audioOptions=remember(tracks){ tracks.options(C.TRACK_TYPE_AUDIO) }
        val textOptions=remember(tracks){ tracks.options(C.TRACK_TYPE_TEXT) }
        LaunchedEffect(audioOptions,layers.audio){
            player.choose(C.TRACK_TYPE_AUDIO,layers.audio,audioOptions)
        }
        LaunchedEffect(textOptions,layers.text){
            player.choose(C.TRACK_TYPE_TEXT,layers.text,textOptions)
        }
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        var ready by remember { mutableStateOf(false) }
        var error by remember { mutableStateOf(false) }
        var running by remember { mutableStateOf(false) }
        var buffering by remember { mutableStateOf(true) }
        var ended by remember { mutableStateOf(false) }
        var time by remember { mutableLongStateOf(if(resume || index>0 || attempt>0) s.library.mark(show.id,n)?.resume ?: 0L else 0L) }
        var total by remember { mutableLongStateOf(0L) }
        var dragging by remember { mutableStateOf<Long?>(null) }
        var controls by remember { mutableStateOf(true) }
        var interaction by remember { mutableIntStateOf(0) }
        var diagnostic by remember {mutableStateOf(false)}
        var resolved by remember {mutableStateOf(false)}
        var rendered by remember {mutableStateOf(false)}
        var failure by remember {mutableStateOf("媒体连接失败")}
        var stalled by remember { mutableStateOf(false) }
        LaunchedEffect(buffering) {
            if (buffering) {
                delay(25000)
                if (buffering) {
                    stalled = true
                    player.pause()
                }
            }
        }
        val failed = error || stalled
        var panel by remember {mutableStateOf("")}
        var boost by remember {mutableStateOf(false)}
        var cancel by remember {mutableStateOf(false)}
        var seconds by remember {mutableIntStateOf(5)}
        var foreground by remember {mutableStateOf(lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))}
        val next=remember(n,max){ adjacentEpisode(n,max){s.library.source(show.id,it)!=null} }
        val countdown=ended && rendered && auto && next!=null && !cancel && foreground && panel.isEmpty() && !diagnostic && !failed
        LaunchedEffect(ended,failed){if(ended || failed) locked=false else cancel=false}
        LaunchedEffect(countdown){
            if(countdown){
                for(i in 5 downTo 1){seconds=i;delay(1000)}
                if(lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) && !cancel && player.playbackState==Player.STATE_ENDED) s.play(n+1)
            }
        }
        LaunchedEffect(speed,boost){player.setPlaybackSpeed(if(boost)3f else speed)}
        if(panel=="轨道") {
            LayersPanel(layers,s.library,audioOptions,textOptions){panel=""}
        } else if(panel.isNotEmpty()) {
            AlertDialog(onDismissRequest={panel=""},title={Text(panel)},confirmButton={TextButton({panel=""}){Text("关闭")}},text={
                if(panel=="选集"){
                    var q by remember {mutableStateOf("")}
                    val titles=remember {s.library.directory(show.id).associate {it.number to it.title}}
                    Column {
                        OutlinedTextField(q,{q=it},singleLine=true,label={Text("集号或标题")})
                        LazyColumn(Modifier.heightIn(max=350.dp)){
                            items((1..max).filter {it.toString().contains(q)||titles[it].orEmpty().contains(q,true)}) { ep ->
                                val m=s.library.mark(show.id,ep)
                                Column(Modifier.fillMaxWidth().clickable {panel="";if(ep!=n)s.play(ep)}.padding(vertical=10.dp)){
                                    Text("第 $ep 集 "+titles[ep].orEmpty(),maxLines=1,overflow=TextOverflow.Ellipsis)
                                    Text((if(ep==n)"当前 · " else "")+(if(s.library.source(show.id,ep)==null)"未配源 · " else "")+
                                        (if(m?.completed==true)"已看完" else if(m==null)"未观看" else stamp(m.time)),fontSize=12.sp)
                                    if(m!=null) LinearProgressIndicator({m.fraction},Modifier.fillMaxWidth())
                                }
                            }
                        }
                    }
                } else Column(Modifier.verticalScroll(rememberScrollState())){
                    Text("默认倍速 · 长按画面临时 3×")
                    LazyRow {items(listOf(.75f,1f,1.25f,1.5f,2f)){v->
                        FilterChip(speed==v,{speed=v;prefs.edit().putFloat("speed",v).apply()},{Text("$v×")},Modifier.padding(end=4.dp))
                    }}
                    Row(verticalAlignment=Alignment.CenterVertically){Text("记住进度并续播",Modifier.weight(1f));Switch(resume,{resume=it;prefs.edit().putBoolean("resume",it).apply()})}
                    Row(verticalAlignment=Alignment.CenterVertically){Text("自动连播",Modifier.weight(1f));Switch(auto,{auto=it;prefs.edit().putBoolean("auto",it).apply()})}
                    TextButton({step=when(step){5->10;10->15;15->30;else->5};prefs.edit().putInt("step",step).apply()}){Text("双击左右快退 / 快进 $step 秒")}
                    Text("本作跳过按钮 · 0 秒关闭")
                    Text("片头 $intro 秒")
                    Slider(intro.toFloat(),{intro=it.toInt()},valueRange=0f..180f,onValueChangeFinished={prefs.edit().putInt("intro"+show.id,intro).apply()})
                    Text("片尾 $outro 秒")
                    Slider(outro.toFloat(),{outro=it.toInt()},valueRange=0f..180f,onValueChangeFinished={prefs.edit().putInt("outro"+show.id,outro).apply()})
                    TextButton({panel="";player.seekTo(0);player.play()}){Text("从头播放")}
                }
            })
        }

        LaunchedEffect(failed) {
            if(failed && !rendered && index+1<options.size) index++
        }
        LaunchedEffect(source) {
            val url=try { s.library.resolve(source) }
            catch(e:kotlinx.coroutines.CancellationException){throw e}
            catch(_:Exception){failure="线路解析失败，请重新搜源";error=true;return@LaunchedEffect}
            resolved=true
            player.setMediaItem(MediaItem.fromUri(url),time)
            player.prepare()
            player.playWhenReady=lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        }
        fun persist() {
            if (!ready || error || !rendered) return
            time = player.currentPosition
            s.library.save(show,n,time,total,ended)
        }
        DisposableEffect(player,lifecycle) {
            val listener = object : Player.Listener {
                override fun onTracksChanged(current:Tracks) {tracks=current}
                override fun onPlaybackStateChanged(state: Int) {
                    buffering = state == Player.STATE_BUFFERING
                    ended = state == Player.STATE_ENDED
                    if (state == Player.STATE_READY) {
                        ready = true
                        total = player.duration.coerceAtLeast(0L)
                        persist()
                    }
                    if (ended) persist()
                }
                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    running = isPlaying
                    if (!isPlaying) { controls=true; persist() }
                }
                override fun onRenderedFirstFrame() {
                    rendered=true
                    s.library.prefer(show.id,n,source)
                    persist()
                }
                override fun onPlayerError(e: PlaybackException) {
                    failure=when(e.errorCode) {
                        in 3000..3999 -> "媒体格式异常"
                        in 4000..4999 -> "视频解码失败"
                        else -> "媒体连接失败"
                    }+" · "+e.errorCode
                    error=true; controls=true
                }
            }
            val observer = LifecycleEventObserver { _, event ->
                if(event==Lifecycle.Event.ON_RESUME) foreground=true
                if (event == Lifecycle.Event.ON_PAUSE) {foreground=false;boost=false;player.pause();persist()}
            }
            lifecycle.addObserver(observer)
            player.addListener(listener)
            onDispose {
                persist()
                lifecycle.removeObserver(observer)
                player.removeListener(listener)
                player.release()
            }
        }
        DisposableEffect(running) {
            if (running) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            onDispose {activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)}
        }
        LaunchedEffect(player) {
            var ticks = 0
            while (true) {
                delay(300)
                if (running) {
                    time = player.currentPosition
                    if (++ticks % 8 == 0) persist()
                }
            }
        }
        LaunchedEffect(running,controls,dragging,interaction) {
            if(running && controls && dragging == null) {delay(4100);controls=false}
        }

        val white = Color.White
        val soft = Color(0xFFBBEAF0)
        Column(Modifier.fillMaxSize().background(Color.Black)
            .then(if(full)Modifier else Modifier.safeDrawingPadding())) {
            Box(Modifier.fillMaxWidth().then(if(full) Modifier.weight(1f) else Modifier.aspectRatio(1.65f))) {
                AndroidView(factory={ ctx -> PlayerView(ctx).apply {
                    useController=false
                    this.player=player
                } },modifier=Modifier.fillMaxSize(),onRelease={it.player=null},update={view->
                    view.subtitleView?.apply {
                        setApplyEmbeddedStyles(false)
                        setFixedTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,layers.font.toFloat())
                        setStyle(androidx.media3.ui.CaptionStyleCompat(-1,if(layers.shade)0xAA000000.toInt() else 0,0,
                            androidx.media3.ui.CaptionStyleCompat.EDGE_TYPE_OUTLINE,android.graphics.Color.BLACK,null))
                        setBottomPaddingFraction(if(controls && !full).24f else .07f)
                    }
                })
                TextOverlay(layers,player,running,time,controls && !locked)
                Box(Modifier.matchParentSize().pointerInput(locked,step){
                    if(!locked) detectTapGestures(
                        onTap={controls=!controls},
                        onDoubleTap={if(total>0){player.seekTo(jump(player.currentPosition,total,if(it.x<size.width/2f) -step else step));interaction++;controls=true}},
                        onLongPress={if(running)boost=true},
                        onPress={try{tryAwaitRelease()}finally{boost=false}}
                    )
                })
                if (buffering && !failed) LinearProgressIndicator(Modifier.align(Alignment.BottomCenter).fillMaxWidth(),color=white)
                if (failed) {
                    Column(Modifier.align(Alignment.Center).padding(top=24.dp),horizontalAlignment=Alignment.CenterHorizontally) {
                        Text(if(stalled)"等待视频超时" else failure,color=white,fontWeight=FontWeight.Bold)
                        Text("请检查文件权限、链接或视频格式",color=Color.LightGray,fontSize=13.sp)
                        Row {
                            TextButton({index=0;attempt++}) {Text("重试",color=soft)}
                            TextButton({s.edit(n)}) {Text("更换来源",color=soft)}
                            TextButton({s.playing=false}) {Text("返回详情",color=soft)}
                        }
                    }
                }
                if (!locked && (controls || !running || failed)) {
                    Column(Modifier.matchParentSize()
                        .background(Brush.verticalGradient(listOf(Color.Black.copy(.7f),Color.Transparent,
                            if(failed)Color.Transparent else Color.Black.copy(.8f))))
                        .then(if(full) Modifier.displayCutoutPadding().padding(horizontal=14.dp) else Modifier)) {
                        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                            IconButton({back()}) {Icon(Icons.Default.KeyboardArrowDown,if(full)"退出全屏" else "返回详情",tint=white)}
                            Text(show.title+" · 第 $n 集",Modifier.weight(1f),color=white,maxLines=1,overflow=TextOverflow.Ellipsis,
                                fontSize=15.sp,fontWeight=FontWeight.Bold)
                            TextButton({panel="选集"}){Text("选集",color=white)}
                            TextButton({panel="播放设置"}){Text("$speed×",color=white)}
                            if(full) TextButton({panel="轨道"}){Text("音轨字幕",color=white)}
                            if(full) IconButton({locked=true}){Icon(Icons.Default.Lock,"锁定",tint=white)}
                            TextButton({forced=!full;interaction++}) { Text(if(full)"退出全屏" else "全屏",color=white) }
                        }
                        Spacer(Modifier.weight(1f))
                        if (!failed) {
                            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.Center) {
                                IconButton({s.play(n-1)},enabled=n>1) {
                                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft,"上一集",tint=if(n>1)white else Color.Gray)
                                }
                                IconButton({
                                    interaction++
                                    if (player.playWhenReady && !ended) player.pause() else {
                                        if (ended) player.seekTo(0L)
                                        player.play()
                                    }
                                },Modifier.padding(horizontal=22.dp).background(Color.Black.copy(.45f),CircleShape)) {
                                    if (running) Canvas(Modifier.size(22.dp).semantics { contentDescription="暂停" }) {
                                        for (x in listOf(.18f,.60f)) drawRect(white,
                                            topLeft=androidx.compose.ui.geometry.Offset(x*size.width,0f),
                                            size=androidx.compose.ui.geometry.Size(size.width*.22f,size.height))
                                    } else Icon(Icons.Default.PlayArrow,"播放",Modifier.size(34.dp),tint=white)
                                }
                                IconButton({s.play(n+1)},enabled=n<max) {
                                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,"下一集",tint=if(n<max)white else Color.Gray)
                                }
                            }
                            Spacer(Modifier.weight(1f))
                            Row(Modifier.fillMaxWidth().padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically) {
                                Text(stamp(dragging ?: time),color=white,fontSize=12.sp)
                                Slider(value=(dragging ?: time).toFloat().coerceIn(0f,total.coerceAtLeast(1).toFloat()),
                                    onValueChange={dragging=it.toLong()},
                                    modifier=Modifier.weight(1f).padding(horizontal=10.dp).semantics {contentDescription="播放进度"},
                                    valueRange=0f..total.coerceAtLeast(1L).toFloat(),enabled=total>0,
                                    onValueChangeFinished={
                                        dragging?.let { player.seekTo(it);time=it;ended=false;persist() }
                                        dragging=null
                                        interaction++
                                    },colors=SliderDefaults.colors(thumbColor=white,activeTrackColor=white,inactiveTrackColor=white.copy(.38f)))
                                Text(stamp(total),color=white,fontSize=12.sp)
                            }
                        }
                    }
                }
                if(locked) TextButton({locked=false},Modifier.align(Alignment.CenterStart)){Text("解锁",color=white)}
                if(boost) Text("3× 加速中",Modifier.align(Alignment.TopCenter).background(Color.Black),color=white)
                if(countdown) Button({cancel=true},Modifier.align(Alignment.Center)){Text("${seconds} 秒后播放第 ${n+1} 集 · 取消")}
                if(!locked && !ended && !failed && !countdown) skipTarget(time,total,intro,outro)?.let { target ->
                    Button({player.seekTo(target)},Modifier.align(Alignment.CenterEnd)){Text(if(target==total)"跳片尾" else "跳片头")}
                }
            }
            if(!full) {
                Column(Modifier.fillMaxWidth().weight(1f).background(Color(0xFF16191C)).verticalScroll(rememberScrollState())
                    .padding(18.dp)) {
                    Text(show.title,color=white,fontWeight=FontWeight.Bold,fontSize=21.sp)
                    Row(verticalAlignment=Alignment.CenterVertically) {
                        Text("第 $n 集  ·  "+source.name,Modifier.weight(1f),color=Color.LightGray,
                            maxLines=2,overflow=TextOverflow.Ellipsis,fontSize=13.sp)
                        TextButton({s.edit(n)}) {Text("换源",color=soft)}
                    }
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        Text("选集",Modifier.weight(1f),color=white,fontWeight=FontWeight.Bold)
                        TextButton({panel="轨道"}){Text("音轨、字幕与弹幕",color=soft)}
                    }
                    LazyRow(horizontalArrangement=Arrangement.spacedBy(10.dp),state=androidx.compose.foundation.lazy.rememberLazyListState((n-2).coerceAtLeast(0))) {
                        items((1..max).toList()) { ep ->
                            Box(Modifier.size(52.dp).background(if(ep==n) Teal else Color(0xFF2E3338),CircleShape)
                                .clickable {if(ep!=n)s.play(ep)},contentAlignment=Alignment.Center) {
                                Text(ep.toString(),color=if(ep in bound) white else Color(0xFFB4BBC1))
                            }
                        }
                    }
                    Row(Modifier.padding(top=16.dp)) {
                        TextButton({s.playing=false}) {Text("返回详情",color=soft)}
                        TextButton({diagnostic=true}) {Text("播放诊断",color=soft)}
                    }
                    if(index>0) Text("之前的来源未能出画，已切至备选 "+(index+1),color=soft)
                    if(diagnostic) {
                        val state=when {
                            error->failure
                            stalled->"等待超时"
                            !resolved->"正在解析线路"
                            buffering->"视频缓冲中"
                            ended->"已播完"
                            running->"播放中"
                            else->"已暂停"
                        }
                        val kind=when {
                            source.ref()!=null -> "规则线路"
                            source.uri.startsWith("https:")->"HTTPS 直链"
                            else->"本地文件"
                        }
                        AlertDialog(onDismissRequest={diagnostic=false},title={Text("播放诊断")},
                            text={Text("第 $n 集 · "+kind+"\n本次候选 "+(index+1)+" / "+options.size+
                                "\n状态 · "+state+"\n首帧 · "+(if(rendered)"已出画" else "未出画")+
                                "\n位置 · "+stamp(time)+" / "+stamp(total))},
                            confirmButton={TextButton({diagnostic=false}){Text("关闭")}})
                    }
                }
            }
        }
    }
}
