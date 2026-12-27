package net.kazumi.mobile

import android.os.SystemClock
import android.view.TextureView
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.media3.common.*
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.*

internal const val TRIAL_LIMIT = 4
internal data class Sample(val ms:Long = 0, val duration:Long = 0, val error:String = "") {
    val usable get() = error.isEmpty() && ms > 0 && duration > 0
}

internal fun List<Sample>.fastest():Int? =
    indices.filter { this[it].usable }.minByOrNull { this[it].ms }

internal fun checkSample(ms:Long, duration:Long, mark:Mark?, earlier:List<Sample>):Sample {
    val expected=mark?.duration?.takeIf { it>0 } ?: earlier.firstOrNull {it.usable}?.duration ?: 0
    val point=PlaybackPoint(mark?.resume ?: 0L,expected)
    return when {
        duration<=0 -> Sample(error="时长未知")
        !point.matches(duration) -> Sample(error="时长不符")
        else -> Sample(ms.coerceAtLeast(1),duration)
    }
}

@Composable
internal fun TrialPanel(s:Session,show:Show,n:Int,back:()->Unit) {
    val candidates=remember(show.id,n){s.library.active(show.id,n).distinctBy { it.uri }.take(TRIAL_LIMIT)}
    val mark=remember(show.id,n){s.library.mark(show.id,n)}
    val results=remember {mutableStateListOf<Sample>()}
    val index=results.size
    val best=results.fastest()
    val current=candidates.getOrNull(index)
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    var stopped by remember { mutableStateOf(false) }
    LaunchedEffect(lifecycle) {
        if(!lifecycle.isAtLeast(Lifecycle.State.STARTED)) stopped=true
    }
    val running=current!=null && !stopped && lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    fun choose(i:Int) {
        if(results.getOrNull(i)?.usable==true) {
            s.sourceDialog=false
            s.play(n,candidates[i])
        }
    }
    MediaSheet(onDismissRequest=back,title={Text("第 $n 集 · 试播择优")},
        dismissButton={TextButton(back){Text("返回")}},
        text={
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
                verticalArrangement=Arrangement.spacedBy(10.dp)) {
                if(current!=null && running) {
                    Box(Modifier.fillMaxWidth().aspectRatio(2.1f).clip(RoundedCornerShape(18.dp)).background(Color.Black),
                        contentAlignment=Alignment.Center){
                        key(index) {
                            TrialFrame(s.library,current) { result ->
                                results.add(if(result.error.isNotEmpty()) result
                                    else checkSample(result.ms,result.duration,mark,results))
                            }
                        }
                        Text("静音试播  ${index+1} / ${candidates.size}",fontSize=12.sp,color=Color.White,
                            modifier=Modifier.align(Alignment.BottomStart).padding(10.dp)
                                .background(Color.Black.copy(.55f),RoundedCornerShape(10.dp)).padding(horizontal=10.dp,vertical=5.dp))
                    }
                } else {
                    val title=when {
                        stopped && current!=null -> "试播已停止"
                        best==null -> "没有可推荐的来源"
                        else -> "试播完成"
                    }
                    Text(title,fontSize=18.sp,fontWeight=FontWeight.Bold)
                }
                Text("比较解析、缓冲到首帧可见的时间。结果受网络和缓存影响，不改变观看进度。",
                    fontSize=13.sp,lineHeight=19.sp,color=Muted)
                candidates.forEachIndexed { i,source ->
                    val result=results.getOrNull(i)
                    val recommended=best==i && !running
                    val usable=result?.usable==true
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
                        .background(if(recommended) Teal.copy(.12f) else Mist)
                        .clickable(enabled=usable){choose(i)}.padding(14.dp),
                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
                        if(i==index && running)CircularProgressIndicator(Modifier.size(20.dp),strokeWidth=2.dp)
                        else Icon(if(usable) Icons.Default.PlayArrow else Icons.Default.Info,null,
                            Modifier.size(21.dp),tint=if(usable) Teal else Muted)
                        Column(Modifier.weight(1f)){
                            Text(source.name,color=Ink,fontSize=15.sp,fontWeight=FontWeight.Medium,
                                maxLines=2,overflow=TextOverflow.Ellipsis)
                            if(usable)Text((if(recommended)"最快  ·  " else "")+"时长 "+stamp(requireNotNull(result).duration),
                                fontSize=12.sp,color=if(recommended) Teal else Muted)
                        }
                        val label=when {
                            result!=null && usable -> "${result.ms} ms"
                            result!=null -> result.error
                            stopped -> "未试播"
                            i==index -> "试播中"
                            else -> "等待"
                        }
                        Text(label,fontSize=13.sp,fontWeight=FontWeight.SemiBold,color=if(usable) Teal else Muted)
                    }
                }
            }
        },
        confirmButton={
            Row(Modifier.fillMaxWidth().padding(vertical=8.dp),verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                if(running) OutlinedButton({stopped=true},Modifier.fillMaxWidth()){Text("停止试播")}
                else {
                    OutlinedButton({results.clear();stopped=false},Modifier.weight(1f)){Text("重新试播")}
                    if(best!=null)Button({choose(best)},Modifier.weight(1.5f)){
                        Icon(Icons.Default.PlayArrow,null)
                        Text("播放最快来源")
                    }
                }
            }
        })
}

// Use a real, attached video surface and keep playback paused. Ready alone can also mean audio-only.
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
private fun TrialFrame(library:Library,source:Source,complete:(Sample)->Unit) {
    val context=LocalContext.current
    val surface=remember {TextureView(context)}
    var ratio by remember {mutableFloatStateOf(16f/9f)}
    var visible by remember {mutableStateOf(false)}
    AndroidView(factory={surface},modifier=Modifier.aspectRatio(ratio))
    if(!visible)CircularProgressIndicator(Modifier.size(28.dp),color=Color.White,strokeWidth=2.dp)
    LaunchedEffect(source) {
        var player:ExoPlayer?=null
        val begin=SystemClock.elapsedRealtime()
        val outcome=try {
            withTimeoutOrNull(10_000L) {
                val url=library.resolve(source)
                ensureActive()
                val result=CompletableDeferred<Sample>()
                val buffer=DefaultLoadControl.Builder().setBufferDurationsMs(2500,5000,2500,2500).build()
                val engine=ExoPlayer.Builder(context).setLoadControl(buffer).build()
                player=engine
                engine.volume=0f
                engine.playWhenReady=false
                engine.setVideoTextureView(surface)
                engine.addListener(object:Player.Listener {
                    private fun finish(){
                        if(visible && engine.playbackState==Player.STATE_READY)
                            result.complete(Sample(SystemClock.elapsedRealtime()-begin,engine.duration))
                    }
                    override fun onVideoSizeChanged(videoSize:VideoSize) {
                        if(videoSize.width>0 && videoSize.height>0)
                            ratio=(videoSize.width.toFloat()*videoSize.pixelWidthHeightRatio/videoSize.height).coerceIn(.25f,5f)
                    }
                    override fun onRenderedFirstFrame(){ visible=true;finish() }
                    override fun onPlaybackStateChanged(playbackState:Int) {
                        if(playbackState==Player.STATE_READY && !engine.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO))
                            result.complete(Sample(error="无视频轨"))
                        else if(playbackState==Player.STATE_ENDED)result.complete(Sample(error="无画面"))
                        else finish()
                    }
                    override fun onPlayerError(error:PlaybackException){ result.complete(Sample(error="无法播放")) }
                })
                engine.setMediaItem(MediaItem.fromUri(url))
                engine.prepare()
                result.await()
            } ?: Sample(error="等待超时")
        } catch(cancel:CancellationException) {throw cancel}
        catch(_:Exception) {Sample(error="试播失败")}
        finally {player?.release()}
        ensureActive()
        complete(outcome)
    }
}
