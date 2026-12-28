package net.kazumi.mobile

import android.content.res.Configuration
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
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
    val lookup=s.lookup
    val options=lookup?.picks?.map {it.source} ?: remember(n,s.requested) {
        (listOfNotNull(s.requested)+s.library.active(show.id,n)).distinctBy {it.uri}
    }
    var index by remember(n) {mutableIntStateOf(0)}
    val source=options.getOrNull(index) ?: return
    var attempt by remember(n) {mutableIntStateOf(0)}
    val prefs=remember {activity.getSharedPreferences("viewer",0)}
    var speed by remember {mutableFloatStateOf(prefs.getFloat("speed",1f))}
    var resume by remember {mutableStateOf(prefs.getBoolean("resume",true))}
    var transfer by remember(n) {mutableStateOf<PlaybackPoint?>(null)}
    var recover by remember {mutableStateOf(prefs.getBoolean("recover",true))}
    var auto by remember {mutableStateOf(prefs.getBoolean("auto",true))}
    var step by remember {mutableIntStateOf(prefs.getInt("step",10))}
    var intro by remember {mutableIntStateOf(prefs.getInt("intro"+show.id,0))}
    var outro by remember {mutableIntStateOf(prefs.getInt("outro"+show.id,0))}
    var zoom by remember {mutableStateOf(prefs.getBoolean("zoom",false))}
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
    val directory=remember(show.id) { s.library.directory(show.id).associateBy {it.number} }
    val count=remember(show.id) {maxOf(show.count,s.library.bound(show.id).maxOrNull() ?: 1,directory.keys.maxOrNull() ?: 1)}
    val max=maxOf(count,n)
    val layers=remember(show.id,n){TextLayers(activity.applicationContext,show.id,n)}
    LaunchedEffect(layers){layers.restore()}
    key(n,attempt,index) {
        val player = remember {
            val buffer=androidx.media3.exoplayer.DefaultLoadControl.Builder()
                .setBufferDurationsMs(20_000,60_000,1_000,3_000).build()
            ExoPlayer.Builder(activity).setLoadControl(buffer).build().apply {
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
        var skippedEnding by remember { mutableStateOf(false) }
        fun seek(position:Long) {
            skippedEnding=false
            ended=false
            player.seekTo(position)
        }
        val start=remember {
            val saved=s.library.mark(show.id,n)
            transfer ?: if((resume || attempt>0) && saved!=null && !saved.completed)
                PlaybackPoint(saved.resume,saved.duration) else PlaybackPoint(0,0)
        }
        var time by remember {mutableLongStateOf(start.time)}
        var accepted by remember {mutableStateOf(false)}
        var mismatch by remember {mutableStateOf(false)}
        var total by remember { mutableLongStateOf(0L) }
        var dragging by remember { mutableStateOf<Long?>(null) }
        var scrubStart by remember { mutableStateOf<Long?>(null) }
        var controls by remember { mutableStateOf(true) }
        var interaction by remember { mutableIntStateOf(0) }
        var diagnostic by remember {mutableStateOf(false)}
        var resolved by remember {mutableStateOf(false)}
        var rendered by remember {mutableStateOf(false)}
        var failure by remember {mutableStateOf("媒体连接失败")}
        var stalled by remember { mutableStateOf(false) }
        var waiting by remember {mutableStateOf(false)}
        val failed = error || stalled || mismatch
        var panel by remember {mutableStateOf("")}
        var boost by remember {mutableStateOf(false)}
        var cancel by remember {mutableStateOf(false)}
        var seconds by remember {mutableIntStateOf(5)}
        var foreground by remember {mutableStateOf(lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))}
        LaunchedEffect(buffering,foreground,failed) {
            waiting=false
            if(buffering && foreground && !failed){
                delay(2500)
                waiting=true
                delay(if(accepted)9500L else 15500L)
                if(buffering && (!accepted || player.playWhenReady)){
                    if(accepted)time=player.currentPosition
                    stalled=true
                    player.pause()
                }
            }
        }
        val next=remember(n,max,accepted){ adjacentEpisode(n,max){s.library.source(show.id,it)!=null} }
        val countdown=ended && rendered && auto && next!=null && !cancel && scrubStart==null && foreground && panel.isEmpty() && !diagnostic && !failed
        LaunchedEffect(ended,failed){if(ended || failed) locked=false else cancel=false}
        LaunchedEffect(countdown){
            if(countdown){
                for(i in 5 downTo 1){seconds=i;delay(1000)}
                if(lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) && !cancel && ended) s.play(n+1)
            }
        }
        LaunchedEffect(speed,boost){player.setPlaybackSpeed(if(boost)3f else speed)}
        if(panel=="轨道") {
            LayersPanel(layers,s.library,audioOptions,textOptions){panel=""}
        } else if(panel=="选集") {
            EpisodePicker(s,show,n,max,directory){panel=""}
        } else if(panel.isNotEmpty()) {
            MediaSheet(onDismissRequest={panel=""},title={Text(panel)},
                dismissButton={TextButton({panel=""}){Text("完成")}},confirmButton={},text={
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())){
                    SpeedControl(speed){speed=it;prefs.edit().putFloat("speed",it).apply()}
                    Row(verticalAlignment=Alignment.CenterVertically){
                        Text("铺满画面（会裁切边缘）",Modifier.weight(1f))
                        Switch(zoom,{zoom=it;prefs.edit().putBoolean("zoom",it).apply()})
                    }
                    Row(verticalAlignment=Alignment.CenterVertically){Text("从上次位置续播",Modifier.weight(1f));Switch(resume,{resume=it;prefs.edit().putBoolean("resume",it).apply()})}
                    Row(verticalAlignment=Alignment.CenterVertically){Text("自动连播",Modifier.weight(1f));Switch(auto,{auto=it;prefs.edit().putBoolean("auto",it).apply()})}
                    Row(verticalAlignment=Alignment.CenterVertically){
                        Text("中断时切换同集备选",Modifier.weight(1f))
                        Switch(recover,{recover=it;prefs.edit().putBoolean("recover",it).apply()})
                    }
                    TextButton({step=when(step){5->10;10->15;15->30;else->5};prefs.edit().putInt("step",step).apply()}){Text("双击左右快退 / 快进 $step 秒")}
                    HorizontalDivider(color=Mist,modifier=Modifier.padding(vertical=9.dp))
                    Text("本作跳过按钮",fontWeight=FontWeight.SemiBold)
                    Text("设为 0 秒可隐藏按钮",fontSize=13.sp,color=Muted)
                    Text("片头 $intro 秒")
                    Slider(intro.toFloat(),{intro=it.toInt()},valueRange=0f..180f,onValueChangeFinished={prefs.edit().putInt("intro"+show.id,intro).apply()})
                    Text("片尾 $outro 秒")
                    Slider(outro.toFloat(),{outro=it.toInt()},valueRange=0f..180f,onValueChangeFinished={prefs.edit().putInt("outro"+show.id,outro).apply()})
                    if(!failed)TextButton({panel="";seek(0L);player.play()}){Text("从头播放")}
                }
            })
        }

        fun savePoint()=if(accepted)PlaybackPoint(time,total) else start
        LaunchedEffect(failed,foreground,options.size,lookup?.finished) {
            if(!failed || !foreground)return@LaunchedEffect
            val nextIndex=nextCandidate(index,options.size,accepted,recover)
            if(nextIndex!=null){
                transfer=savePoint()
                index=nextIndex
            }else if(!accepted && lookup==null && s.requested==null && show.id>0 &&
                s.library.auto && options.all {it.ref()!=null}){
                s.lookup=s.library.autoLookup(show,n,options.mapTo(mutableSetOf()){it.uri})
            }else if(!accepted && lookup?.finished==true){
                s.playing=false
                s.sourceDialog=true
                s.rulePage="search"
            }
        }
        LaunchedEffect(source) {
            val pick=lookup?.picks?.getOrNull(index)
            val url=try { if(pick!=null)pick.entry.rule.media(pick.clip) else s.library.resolve(source) }
            catch(e:kotlinx.coroutines.CancellationException){throw e}
            catch(_:Exception){failure="线路解析失败，请重新搜源";error=true;return@LaunchedEffect}
            if(failed || stalled)return@LaunchedEffect
            resolved=true
            val item=MediaItem.fromUri(url)
            val media=try { VideoCache.source(activity,item) }
                catch(e:kotlinx.coroutines.CancellationException){throw e}
                catch(_:Exception){null}
            if(media==null)player.setMediaItem(item,time) else player.setMediaSource(media,time)
            player.prepare()
            player.playWhenReady=lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        }
        fun persist() {
            if (!ready || error || stalled || mismatch || !rendered) return
            if(!accepted){
                accepted=true
                lookup?.let {run->
                    val pick=run.picks[index]
                    run.accepted=true
                    s.library.bind(show,pick.bindings(n,show.count,s.library.bound(show.id).toSet()))
                }
                s.library.rememberRule(source)
                s.library.prefer(show.id,n,source)
            }
            time = if(skippedEnding)total else player.currentPosition
            s.library.save(show,n,time,total,ended)
        }
        DisposableEffect(player,lifecycle) {
            val listener = object : Player.Listener {
                override fun onTracksChanged(current:Tracks) {tracks=current}
                override fun onPlaybackStateChanged(state: Int) {
                    buffering = state == Player.STATE_BUFFERING
                    ended = skippedEnding || state == Player.STATE_ENDED
                    if (state == Player.STATE_READY || ended) {
                        total=player.duration.coerceAtLeast(0L)
                        if(state==Player.STATE_READY && lookup!=null && !player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO)){
                            failure="来源没有视频画面"
                            error=true
                            player.pause()
                            return
                        }
                        if(!accepted && (index>0 || lookup!=null) && !start.matches(total)){
                            mismatch=true
                            failure="备选视频时长不符"
                            player.pause()
                            return
                        }
                        ready=state==Player.STATE_READY || ready
                        if(ended && !accepted && !rendered){
                            failure="视频未能出画"
                            error=true
                        }
                        persist()
                    }
                }
                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    running = isPlaying
                    if (!isPlaying) { controls=true; persist() }
                }
                override fun onRenderedFirstFrame() {
                    rendered=true
                    persist()
                }
                override fun onPlayerError(e: PlaybackException) {
                    if(accepted && !skippedEnding && player.currentPosition>0){
                        time=player.currentPosition
                        s.library.save(show,n,time,total,false)
                    }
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
                if (running && !skippedEnding) {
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
                    view.resizeMode=if(zoom)androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                        else androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_FIT
                    view.subtitleView?.apply {
                        setApplyEmbeddedStyles(false)
                        setFixedTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,layers.font.toFloat())
                        setStyle(androidx.media3.ui.CaptionStyleCompat(-1,if(layers.shade)0xAA000000.toInt() else 0,0,
                            androidx.media3.ui.CaptionStyleCompat.EDGE_TYPE_OUTLINE,android.graphics.Color.BLACK,null))
                        setBottomPaddingFraction(if((controls || !running) && !locked) (if(full).31f else .40f) else .07f)
                    }
                })
                TextOverlay(layers,player,running,time,(controls || !running) && !locked)
                Box(Modifier.matchParentSize().pointerInput(locked,failed,full) {
                    if(!locked && !failed) {
                        var distance=0f
                        try {
                            detectHorizontalDragGestures(
                                onDragStart={
                                    if(total>0 && player.isCurrentMediaItemSeekable && !boost){
                                        distance=0f
                                        scrubStart=if(skippedEnding)total else player.currentPosition
                                        dragging=scrubStart
                                    }
                                },
                                onDragEnd={
                                    if(scrubStart!=null){
                                        dragging?.let {seek(it);time=it;persist()}
                                        dragging=null
                                        scrubStart=null
                                        controls=true
                                        interaction++
                                    }
                                },
                                onDragCancel={if(scrubStart!=null){scrubStart=null;dragging=null}}
                            ){change,amount->
                                scrubStart?.let { origin->
                                    change.consume()
                                    distance+=amount
                                    dragging=scrubPosition(origin,total,distance,size.width)
                                }
                            }
                        }finally{
                            if(scrubStart!=null){scrubStart=null;dragging=null}
                        }
                    }
                }.pointerInput(locked,step,failed){
                    if(!locked && !failed) detectTapGestures(
                        onTap={controls=!controls},
                        onDoubleTap={if(total>0){seek(jump(if(skippedEnding)total else player.currentPosition,total,if(it.x<size.width/2f) -step else step));interaction++;controls=true}},
                        onLongPress={if(running)boost=true},
                        onPress={try{tryAwaitRelease()}finally{boost=false}}
                    )
                })
                if (buffering && !failed) LinearProgressIndicator(Modifier.align(Alignment.BottomCenter).fillMaxWidth(),color=white)
                if(waiting && !failed && !boost && scrubStart==null && !locked){
                    Text(if(index>0)"正在尝试备选来源 "+(index+1) else "正在缓冲第 $n 集…",
                        Modifier.align(Alignment.Center).background(Color.Black.copy(.7f),CircleShape)
                            .padding(12.dp,5.dp),color=white,fontSize=13.sp)
                }
                if(failed && lookup!=null && !lookup.finished && !lookup.accepted){
                    Text("正在尝试其他来源…",Modifier.align(Alignment.Center),color=white)
                }else if (failed) {
                    Column(Modifier.matchParentSize().background(Color(0xFC101317))
                        .padding(top=42.dp,bottom=6.dp),horizontalAlignment=Alignment.CenterHorizontally,
                        verticalArrangement=Arrangement.Center) {
                        Text(if(stalled)"等待视频超时" else failure,color=white,fontWeight=FontWeight.Bold)
                        val position=savePoint().time
                        Text(if(position>0)"第 $n 集 · 进度保留在 "+stamp(position) else "请检查来源、文件权限或视频格式",
                            color=Color.LightGray,fontSize=13.sp)
                        Row(verticalAlignment=Alignment.CenterVertically) {
                            Button({transfer=savePoint();index=0;attempt++},colors=ButtonDefaults.buttonColors(white,NightInk)){
                                Text("重试")
                            }
                            TextButton({s.edit(n)}) {Text("更换来源",color=soft)}
                            TextButton({s.playing=false}) {Text("返回详情",color=soft)}
                        }
                    }
                }
                if (!locked && !boost && scrubStart==null && (controls || !running || failed)) {
                    PlayerChrome(full,failed,show.title,"第 $n 集 · "+source.name,speed,step,running,
                        dragging ?: time,total,n>1,n<max,back={back()},options={panel="播放设置"},
                        layers={panel="轨道"},episodes={panel="选集"},lock={locked=true},
                        rotate={forced=!full;interaction++},zoomed=zoom,toggleZoom={
                            zoom=!zoom
                            prefs.edit().putBoolean("zoom",zoom).apply()
                            interaction++
                        },playPause={
                            interaction++
                            if(player.playWhenReady && !ended)player.pause() else {
                                if(ended){seek(0L);cancel=true}
                                player.play()
                            }
                        },change={s.play(n+it)},skip={seconds->
                            if(total>0){
                                val dest=jump(if(skippedEnding)total else player.currentPosition,total,seconds)
                                seek(dest)
                                time=dest
                                persist()
                                interaction++
                            }
                        },drag={dragging=it},finish={
                            dragging?.let {seek(it);time=it;persist()}
                            dragging=null
                            interaction++
                        })
                }
                if(locked) TextButton({locked=false},Modifier.align(Alignment.CenterStart)){Text("解锁",color=white)}
                if(boost)SpeedBubble(Modifier.align(Alignment.TopCenter))
                scrubStart?.let {start->
                    SeekBubble(source,start,dragging ?: start,total,full,Modifier.align(Alignment.Center))
                }
                if(countdown && scrubStart==null) Button({cancel=true},Modifier.align(Alignment.Center)){Text("${seconds} 秒后播放第 ${n+1} 集 · 取消")}
                if(accepted && !locked && !ended && !failed && !countdown && scrubStart==null && !boost) skipTarget(time,total,intro,outro)?.let { target ->
                    Button({
                        if(target==total){
                            // Seeking a paused player to its duration can land one millisecond short.
                            skippedEnding=true
                            ended=true
                            player.pause()
                            persist()
                        }else{
                            seek(target)
                            time=target
                            persist()
                        }
                    },Modifier.align(Alignment.CenterEnd)){Text(if(target==total)"跳片尾" else "跳片头")}
                }
            }
            if(!full) {
                PlayerQueue(Modifier.fillMaxWidth().weight(1f),s,show,n,max,directory[n],source,time,
                    if(failed)savePoint().duration else total,index>0 && accepted && !failed,
                    choose={panel="选集"},tracks={panel="轨道"},diagnostic={diagnostic=true})
                Box {
                    if(diagnostic) {
                        val state=when {
                            error || mismatch->failure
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
