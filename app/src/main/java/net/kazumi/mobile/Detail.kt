package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
fun DetailPage(s: Session, show: Show) {
    val id = show.id
    var published by remember(id) { mutableStateOf(s.library.directory(id)) }
    var refresh by remember { mutableIntStateOf(0) }
    var failed by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(id, refresh) {
        if(id<0)return@LaunchedEffect
        try { s.detail = s.catalog.info(id) }
        catch(e: CancellationException) { throw e }
        catch(_: Exception) { /* A cached title still permits playback. */ }
    }
    LaunchedEffect(id, refresh) {
        if(id<0){loading=false;return@LaunchedEffect}
        loading = true
        failed = false
        try {
            val result = s.catalog.episodes(id)
            if (result.isNotEmpty()) {
                published = result
                s.library.cache(id,result)
            }
        } catch(e: CancellationException) { throw e }
        catch(_: Exception) { failed = true }
        finally { loading = false }
    }
    val n = s.selected
    val rev = s.library.revision
    val episodes = remember(show, published, rev, n) {
        val map = published.associateBy {it.number}
        ((1..show.count).toList()+map.keys+s.library.bound(id)+n).distinct().sorted()
            .map { map[it] ?: Episode(it,it.toString(),"","") }
    }
    val mark = s.library.mark(id,n)
    LazyColumn(Modifier.fillMaxSize().safeDrawingPadding(),contentPadding=PaddingValues(bottom=24.dp)) {
        item {
            Box(Modifier.fillMaxWidth()) {
                Artwork(show,Modifier.matchParentSize())
                Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                    listOf(Color.Black.copy(.26f),Color.Black.copy(.80f)))))
                IconButton({s.detail=null},Modifier.padding(12.dp).background(Color.Black.copy(.48f),CircleShape)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack,"返回",tint=Color.White)
                }
                Row(Modifier.fillMaxWidth().padding(start=17.dp,end=16.dp,top=88.dp,bottom=21.dp),
                    verticalAlignment=Alignment.Bottom,horizontalArrangement=Arrangement.spacedBy(14.dp)) {
                    Surface(shape=RoundedCornerShape(12.dp),shadowElevation=4.dp) {
                        Artwork(show,Modifier.width(87.dp).aspectRatio(.70f))
                    }
                    Column(Modifier.weight(1f)) {
                        Text(show.title,fontWeight=FontWeight.Bold,fontSize=22.sp,lineHeight=27.sp,color=Color.White,
                            maxLines=3,overflow=TextOverflow.Ellipsis)
                        if(show.original != show.title) Text(show.original,color=Color.White.copy(.87f),fontSize=13.sp,
                            maxLines=2,lineHeight=17.sp,overflow=TextOverflow.Ellipsis)
                        Spacer(Modifier.height(5.dp))
                        Meta(show)
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(16.dp,14.dp),verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                Button({s.play(n)},Modifier.weight(1f).heightIn(min=48.dp),contentPadding=PaddingValues(8.dp),
                    colors=ButtonDefaults.buttonColors(Ink,Color.White)) {
                    Icon(Icons.Default.PlayArrow,null)
                    Text((if ((mark?.resume ?: 0L)>0)"续播" else "播放")+"第 $n 集",fontWeight=FontWeight.Bold)
                }
                Favorite(s,show)
                FilledTonalButton({s.edit(n)},Modifier.heightIn(min=48.dp),contentPadding=PaddingValues(horizontal=14.dp)) {
                    Text("选源")
                }
            }
            if(id<0 && s.library.shows.any {it.id==id}) PrivateInfo(s,show)
            if (show.summary.isNotBlank()) {
                Text(show.summary, Modifier.padding(horizontal=17.dp).clickable { expanded = !expanded },
                    maxLines=if(expanded) Int.MAX_VALUE else 3,overflow=TextOverflow.Ellipsis,fontSize=14.sp,lineHeight=21.sp)
                TextButton({expanded=!expanded},Modifier.padding(start=5.dp)) {Text(if(expanded)"收起简介" else "展开简介")}
            }
            if (failed) Notice("未能刷新分集，可按集号选源播放。") {refresh++}
            if (loading) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal=16.dp))
            Row(Modifier.padding(horizontal=16.dp).fillMaxWidth().heightIn(min=50.dp),
                verticalAlignment=Alignment.CenterVertically) {
                Text("剧集",fontWeight=FontWeight.Bold,fontSize=20.sp)
                if (show.count>0 || published.isNotEmpty()) Text("   "+episodes.size,color=Muted,fontSize=14.sp)
                Spacer(Modifier.weight(1f))
                TextButton({s.edit(n)}) { Text("选择视频源") }
            }
            if (id>0 && show.count == 0 && published.isEmpty()) {
                Text("集数待确认，可在选源时手动指定集号。",Modifier.padding(16.dp,4.dp),color=Muted,fontSize=13.sp)
            }
        }
        items(episodes,key={it.number}) { ep ->
            val number = ep.number
            val source = s.library.source(id,number)
            val saved = s.library.mark(id,number)
            Row(Modifier.fillMaxWidth().clickable {s.play(number)}.padding(start=16.dp,end=6.dp,top=10.dp,bottom=10.dp),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(48.dp).background(if(number==n) Teal else Mist,RoundedCornerShape(14.dp)),
                    contentAlignment=Alignment.Center) {
                    Text(ep.label,fontWeight=FontWeight.Bold,color=if(number==n) Color.White else Ink,fontSize=15.sp)
                }
                Column(Modifier.weight(1f)) {
                    Text(ep.title.ifBlank {"第 "+ep.label+" 集"},fontWeight=FontWeight.SemiBold,maxLines=2,overflow=TextOverflow.Ellipsis)
                    val info = listOfNotNull(if(ep.label != number.toString()) "本季 $number" else null,
                        saved?.let { if(it.completed) "已看完" else stamp(it.time) },
                        source?.name ?: ep.date.ifBlank { "选择来源" })
                    Text(info.joinToString("  ·  "),color=Muted,fontSize=12.sp,lineHeight=18.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    saved?.let { LinearProgressIndicator({it.fraction},Modifier.fillMaxWidth().padding(top=3.dp)) }
                }
                IconButton({s.edit(number)}) { Icon(Icons.Default.MoreVert,"第 $number 集来源",tint=Teal) }
            }
        }
    }
}

@Composable
fun About(close: () -> Unit) {
    val context = LocalContext.current
    var license by remember { mutableStateOf(false) }
    val content = if(license) remember { listOf("NOTICE.txt","LICENSE","Apache-2.0.txt").joinToString("\n\n") { name -> context.assets.open(name).bufferedReader().use { it.readText() } } }
        else "Android 0.2.0 · 2026-12-27\n\n基于 Kazumi Native 的独立 Android 实现，与 Kazumi 官方团队无隶属关系。设计与暖霞琥珀图标 © 2026 Kazumi Native 贡献者。\n\nBangumi 提供公开目录与封面。搜索会发送关键词。仅播放你有权使用的文件或 HTTPS 直链。浏览记录、来源和收藏保存在本机。\n\n本软件按 GNU GPL v3 分发，不提供担保。"
    AlertDialog(onDismissRequest=close,title={Text("关于 Kazumi")},text={
        key(license) {Text(content,Modifier.verticalScroll(rememberScrollState()))}
    },confirmButton={TextButton(close){Text("关闭")}},dismissButton={
        TextButton({license=!license}) {Text(if(license)"返回" else "查看许可")}
    })
}
@Composable
private fun PrivateInfo(s:Session,show:Show) {
    var open by remember {mutableStateOf(false)}
    TextButton({open=true},Modifier.padding(start=10.dp)){ Text("私人作品 · 编辑与匹配资料") }
    if(!open)return
    var word by remember {mutableStateOf(show.title)}
    var result by remember {mutableStateOf(emptyList<Show>())}
    var message by remember {mutableStateOf("搜索会发送关键词至 Bangumi。点选结果复制资料，保留本机身份和进度。")}
    val scope=rememberCoroutineScope()
    var busy by remember {mutableStateOf(false)}
    fun applyInfo(work:Show){
        s.library.updatePrivate(work)
        s.detail=work
        open=false
    }
    AlertDialog(onDismissRequest={open=false},title={Text("编辑私人作品")},text={
        Column {
            OutlinedTextField(word,{word=it.take(100);result=emptyList()},singleLine=true,enabled=!busy)
            Text(message,fontSize=13.sp)
            TextButton({
                scope.launch {
                    busy=true
                    try{
                        result=s.catalog.search(word.trim())
                        message=if(result.isEmpty()) "未找到匹配" else "点选作品以复制资料"
                    }catch(e:CancellationException){throw e}
                    catch(_:Exception){message="无法搜索，仍可本机改名"}
                    finally{busy=false}
                }
            },enabled=!busy && word.isNotBlank()){Text(if(busy)"搜索中…" else "搜索 Bangumi")}
            LazyColumn(Modifier.heightIn(max=280.dp)){
                items(result){ match ->
                    TextButton({applyInfo(match.copy(id=show.id,count=show.count))}){Text(match.title+" · "+match.year)}
                }
            }
        }
    },confirmButton={TextButton({applyInfo(show.copy(title=word.trim()))},enabled=word.isNotBlank()){Text("仅改名")}},
        dismissButton={TextButton({open=false}){Text("取消")}})
}
