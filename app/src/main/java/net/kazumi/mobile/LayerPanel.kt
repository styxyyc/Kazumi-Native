package net.kazumi.mobile

import android.graphics.Paint
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.media3.common.Player
import kotlinx.coroutines.*
import kotlin.math.roundToInt

@Composable
internal fun TextOverlay(state:TextLayers,player:Player,playing:Boolean,time:Long,showControls:Boolean){
    val captions=state.captions.takeIf { state.text=="file" }
    val bullets=state.bullets.takeIf {state.enabled}.orEmpty()
    if(captions==null && bullets.isEmpty())return
    var clock by remember(player){mutableLongStateOf(time)}
    LaunchedEffect(player,playing,if(playing)0L else time,bullets.isEmpty()){
        clock=player.currentPosition
        while(playing){
            if(bullets.isEmpty())delay(70) else withFrameMillis { }
            clock=player.currentPosition
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val density=LocalDensity.current
        val px=with(density){ state.size.sp.toPx() }
        val width=constraints.maxWidth.toFloat()
        val rows=minOf(state.rows,(constraints.maxHeight*.68f/(px*1.32f)).toInt().coerceAtLeast(1))
        val paint=remember(px){ Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize=px
            setShadowLayer(3f,1f,1f,android.graphics.Color.BLACK)
        } }
        val lifetime=state.duration*1000L
        val block=state.block
        val hide=state.hideFixed
        val flights by produceState(emptyList<Flight>(),bullets,width,px,rows,lifetime,block,hide){
            value=emptyList()
            if(width>0 && bullets.isNotEmpty()){
                val measure=Paint(paint)
                value=withContext(Dispatchers.Default){
                    layoutComments(bullets,width,rows,lifetime,hide,block){ measure.measureText(it) }
                }
            }
        }
        if(bullets.isNotEmpty()) Canvas(Modifier.matchParentSize()) {
            val now=clock-state.commentDelay
            val list=flights
            var lo=0
            var hi=list.size
            while(lo<hi){
                val mid=(lo+hi) ushr 1
                if(list[mid].item.time<=now-lifetime)lo=mid+1 else hi=mid
            }
            val canvas=drawContext.canvas.nativeCanvas
            for(i in lo until list.size){
                val f=list[i]
                val t=now-f.item.time
                if(t<0)break
                if(t>=f.life)continue
                val x=if(f.item.mode==1)width-(width+f.width)*t/f.life else (width-f.width)*.5f
                paint.color=f.item.color or ((state.opacity*255/100) shl 24)
                canvas.drawText(f.item.text,x,px*(1.25f+1.32f*f.row),paint)
            }
        }
        if(captions!=null){
            val line by remember(captions,state.captionDelay) {derivedStateOf {captions.at(clock-state.captionDelay)}}
            if(line.isNotBlank()){
                Text(line,modifier=Modifier.align(Alignment.BottomCenter)
                    .padding(horizontal=10.dp,vertical=if(showControls)0.dp else 10.dp)
                    .padding(bottom=if(showControls)94.dp else 0.dp)
                    .background(if(state.shade)Color.Black.copy(.68f) else Color.Transparent,RoundedCornerShape(5.dp))
                    .padding(horizontal=6.dp,vertical=2.dp),
                    textAlign=TextAlign.Center,color=Color.White,fontSize=state.font.sp,lineHeight=(state.font*1.2f).sp,
                    style=LocalTextStyle.current.copy(shadow=androidx.compose.ui.graphics.Shadow(Color.Black,blurRadius=5f)),
                    maxLines=5)
            }
        }
    }
}

@Composable
private fun TracksList(title:String,tracks:List<TrackOption>,state:TextLayers,audio:Boolean){
    val mode=if(audio)state.audio else state.text
    if(tracks.isEmpty()){
        Text("没有可用的$title",fontSize=14.sp,color=Muted)
        return
    }
    Text(title)
    Row {
        FilterChip(mode=="auto",{state.select(audio,"auto")},{Text("自动")})
        if(!audio)FilterChip(mode=="off",{state.select(false,"off")},{Text("关闭")},Modifier.padding(start=8.dp))
    }
    tracks.forEach { track->
        Row(Modifier.fillMaxWidth().clickable(enabled=track.supported){
            state.select(audio,track.key,track.language)
        }.heightIn(min=46.dp),verticalAlignment=Alignment.CenterVertically){
            RadioButton(track.selected,null,enabled=track.supported)
            Text(track.label+if(!track.supported)" · 暂不支持" else "",Modifier.padding(start=10.dp),fontSize=14.sp)
        }
    }
}

@Composable
private fun Calibration(delay:Int,change:(Int)->Unit){
    Text("时间偏移   ${delay/1000f} 秒",fontSize=14.sp)
    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
        TextButton({change((delay-500).coerceAtLeast(-120000))}){Text("提前 0.5") }
        TextButton({change(0)}){Text("归零")}
        TextButton({change((delay+500).coerceAtMost(120000))}){Text("延后 0.5")}
    }
}

@Composable
private fun LayerSlider(label:String,n:Int,min:Int,max:Int,onEnd:()->Unit,change:(Int)->Unit){
    Row(verticalAlignment=Alignment.CenterVertically){
        Text("$label $n",Modifier.width(92.dp),fontSize=14.sp)
        Slider(n.toFloat(),{change(it.roundToInt())},Modifier.weight(1f),valueRange=min.toFloat()..max.toFloat(),onValueChangeFinished=onEnd)
    }
}

@Composable
private fun CheckRow(label:String,value:Boolean,change:(Boolean)->Unit){
    Row(verticalAlignment=Alignment.CenterVertically){
        Text(label,Modifier.weight(1f),fontSize=14.sp)
        Switch(value,change)
    }
}

@Composable
internal fun LayersPanel(state:TextLayers,library:Library,audio:List<TrackOption>,text:List<TrackOption>,close:()->Unit){
    val scope=rememberCoroutineScope()
    var page by remember {mutableIntStateOf(0)}
    var batch by remember {mutableStateOf(listOf<Pair<Int,Uri>>())}
    var skipped by remember {mutableIntStateOf(0)}
    var pickComments by remember {mutableStateOf(false)}
    val picker=rememberLauncherForActivityResult(OpenMultipleDocuments()){ picked ->
        val uris=picked.distinct()
        val comments=pickComments
        if(uris.size==1)scope.launch{state.importFiles(listOf(state.episode to uris.first()),comments)}
        else if(uris.size>1){
            if(comments || uris.size>100) state.status=if(comments)"每集请选择一份弹幕" else "一次最多选择 100 个字幕文件"
            else scope.launch{
                state.working=true
                try{
                    val matches=withContext(Dispatchers.IO){
                        val videos=library.bound(state.showId).associateWith { n ->
                            library.all(state.showId,n).filter {it.ref()==null}.map {it.name}
                        }
                        sidecarMatches(videos,uris.map {library.describe(it).name})
                    }
                    batch=matches.mapIndexedNotNull { i,n ->n?.let {it to uris[i]} }
                    skipped=uris.size-batch.size
                    if(batch.isEmpty())state.status="没有唯一的同名视频，请单选文件手动绑定"
                }catch(e:CancellationException){throw e}
                catch(_:Exception){state.status="无法读取所选字幕"}
                finally{state.working=false}
            }
        }
    }
    fun choose(comments:Boolean){
        pickComments=comments
        state.status=""
        runCatching {picker.launch(arrayOf("*/*"))}.onFailure {state.status="无法打开文件选择器"}
    }
    if(batch.isNotEmpty()){
        AlertDialog(onDismissRequest={batch=emptyList()},title={Text("确认同名字幕")},text={
            Text("匹配到第 "+batch.map {it.first}.sorted().joinToString("、")+" 集。跳过 $skipped 份未匹配或重名文件。导入将替换这些集的外挂字幕副本。",Modifier.verticalScroll(rememberScrollState()))
        },confirmButton={TextButton({
            val pending=batch
            batch=emptyList()
            scope.launch {state.importFiles(pending,false)}
        }){Text("确认导入")}},dismissButton={TextButton({batch=emptyList()}){Text("取消")}})
    }
    AlertDialog(onDismissRequest={if(!state.working) close()},title={Text("第 ${state.episode} 集 · 播放轨道")},text={
        Column {
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
                listOf("音轨","字幕","弹幕").forEachIndexed {i,name->
                    FilterChip(page==i,{page=i},{Text(name)})
                }
            }
            if(state.working) LinearProgressIndicator(Modifier.fillMaxWidth())
            if(state.status.isNotBlank())Text(state.status,color=Teal,fontSize=13.sp)
            key(page){
                Column(Modifier.verticalScroll(rememberScrollState())){
                    when(page){
                        0 -> TracksList("音轨",audio,state,true)
                        1 -> {
                            TracksList("内嵌字幕",text,state,false)
                            HorizontalDivider()
                            val cues=state.captions
                            if(cues!=null){
                                CheckRow("外挂字幕 · ${cues.lines.size} 条",state.text=="file"){state.select(false,if(it)"file" else "off")}
                                Calibration(state.captionDelay){state.captionDelay=it;state.saveStyle()}
                                TextButton({state.remove(false)},enabled=!state.working){Text("移除本集字幕副本")}
                            }
                            OutlinedButton({choose(false)},Modifier.fillMaxWidth(),enabled=!state.working){Text("导入字幕 · 可多选")}
                            Text("SRT / VTT / ASS / SSA，每份最多 4 MB。单选替换本集副本，多选按视频文件名匹配。",fontSize=12.sp)
                            val charsets=listOf("自动","GB18030","Big5","Shift_JIS","UTF-8")
                            TextButton({state.charset=charsets[(charsets.indexOf(state.charset)+1)%charsets.size]}){Text("导入编码 · "+state.charset)}
                            LayerSlider("字号",state.font,12,34,state::saveStyle){state.font=it}
                            CheckRow("字幕底色",state.shade){state.shade=it;state.saveStyle()}
                        }
                        else -> {
                            OutlinedButton({choose(true)},Modifier.fillMaxWidth(),enabled=!state.working){Text("导入本集弹幕")}
                            Text("支持 Bilibili XML 或弹弹play JSON，最多 6 MB。本机保存副本。",fontSize=12.sp)
                            if(state.bullets.isNotEmpty()){
                                CheckRow("显示弹幕 · ${state.bullets.size} 条",state.enabled){state.enabled=it;state.saveStyle()}
                                Calibration(state.commentDelay){state.commentDelay=it;state.saveStyle()}
                                TextButton({state.remove(true)},enabled=!state.working){Text("移除本集弹幕副本")}
                            }
                            LayerSlider("行数",state.rows,1,12,state::saveStyle){state.rows=it}
                            LayerSlider("字号",state.size,12,30,state::saveStyle){state.size=it}
                            LayerSlider("不透明度",state.opacity,20,100,state::saveStyle){state.opacity=it}
                            LayerSlider("滚动秒数",state.duration,4,14,state::saveStyle){state.duration=it}
                            CheckRow("隐藏固定弹幕",state.hideFixed){state.hideFixed=it;state.saveStyle()}
                            OutlinedTextField(state.block,{state.block=it.take(300);state.saveStyle()},label={Text("屏蔽词，逗号分隔")})
                        }
                    }
                }
            }
        }
    },confirmButton={TextButton(close,enabled=!state.working){Text("完成")}})
}
