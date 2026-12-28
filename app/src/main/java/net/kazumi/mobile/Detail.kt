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
import androidx.compose.ui.draw.clip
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
        try {
            if(refresh==0 && show.summary.isBlank())s.catalog.cachedInfo(id)?.let {
                if(s.detail?.id==id)s.detail=it
            }
            val updated=s.catalog.info(id,refresh>0)
            if(s.detail?.id==id){
                s.detail=updated
                if(s.library.shows.any {it.id==id})s.library.remember(updated)
            }
        }
        catch(e: CancellationException) { throw e }
        catch(_: Exception) { /* A cached title still permits playback. */ }
    }
    LaunchedEffect(id, refresh) {
        if(id<0){loading=false;return@LaunchedEffect}
        if(refresh==0 && published.isNotEmpty() && s.library.freshDirectory(id)){
            loading=false
            return@LaunchedEffect
        }
        loading = published.isEmpty()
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
    val list=androidx.compose.foundation.lazy.rememberLazyListState()
    val threshold=with(androidx.compose.ui.platform.LocalDensity.current){188.dp.roundToPx()}
    val pinned by remember(threshold){derivedStateOf {list.firstVisibleItemIndex>0 || list.firstVisibleItemScrollOffset>threshold}}
    var related by remember(id){mutableStateOf(emptyList<Show>())}
    var desc by remember(id){mutableStateOf(false)}
    var grid by rememberSaveable {mutableStateOf(false)}
    var range by rememberSaveable(id){mutableIntStateOf(((n-1)/24).coerceAtLeast(0))}
    var pickRange by remember {mutableStateOf(false)}
    var menu by remember {mutableStateOf(false)}
    var reminder by remember(id){mutableStateOf(false)}
    if(reminder && id>0)EditAiring(s,show){reminder=false}
    var showLists by remember {mutableStateOf(false)}
    val context=LocalContext.current
    val lightBar=pinned && !Dark
    SideEffect{
        (context as? MainActivity)?.window?.let {window->
            androidx.core.view.WindowCompat.getInsetsController(window,window.decorView).isAppearanceLightStatusBars=lightBar
        }
    }
    LaunchedEffect(id){
        if(id>0)try{related=s.catalog.related(id)}
        catch(e:CancellationException){throw e}
        catch(_:Exception){}
    }
    val subset=remember(episodes,range,desc){
        val parts=episodes.chunked(24)
        val group=parts.getOrNull(range) ?: parts.lastOrNull().orEmpty()
        if(desc)group.reversed() else group
    }
    val index=range.coerceAtMost((episodes.size-1).coerceAtLeast(0)/24)
    if(showLists) ListMembership(s.library,show){showLists=false}
    Box(Modifier.fillMaxSize()){
    LazyColumn(Modifier.fillMaxSize().navigationBarsPadding(),state=list,contentPadding=PaddingValues(bottom=114.dp)) {
        item {
            Box(Modifier.fillMaxWidth()){
                Artwork(show,Modifier.matchParentSize(),wide=true)
                Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                    0f to Color.Black.copy(.34f),.38f to Color.Black.copy(.08f),.90f to Color.Black.copy(.83f),
                    1f to Color.Black.copy(.92f))))
                Row(Modifier.fillMaxWidth().statusBarsPadding().padding(start=17.dp,end=17.dp,top=138.dp,bottom=22.dp),
                    verticalAlignment=Alignment.Bottom,horizontalArrangement=Arrangement.spacedBy(14.dp)) {
                    Surface(shape=RoundedCornerShape(14.dp),shadowElevation=5.dp) {
                        Artwork(show,Modifier.width(82.dp).aspectRatio(.70f))
                    }
                    Column(Modifier.weight(1f)) {
                        Text(show.title,fontWeight=FontWeight.Bold,fontSize=20.sp,lineHeight=27.sp,color=Color.White,
                            maxLines=3,overflow=TextOverflow.Ellipsis)
                        if(show.original.isNotBlank() && show.original != show.title) Text(show.original,color=Color.White.copy(.9f),fontSize=13.sp,
                            maxLines=2,overflow=TextOverflow.Ellipsis)
                        Spacer(Modifier.height(6.dp))
                        Meta(show)
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal=17.dp,vertical=13.dp),verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(8.dp)){
                Button({s.play(n)},Modifier.weight(1f).heightIn(min=48.dp),contentPadding=PaddingValues(horizontal=8.dp),
                    colors=ButtonDefaults.buttonColors(if(Dark)Color.White else Color.Black,Paper)){
                    Icon(Icons.Default.PlayArrow,null,Modifier.size(20.dp))
                    Text((if ((mark?.resume ?: 0L)>0)"续播" else "播放")+"第 $n 集",fontWeight=FontWeight.Bold,maxLines=1)
                }
                FollowButton(s.library.book,show)
            }
            if(id<0 && s.library.shows.any {it.id==id}) PrivateInfo(s,show)
            if (show.summary.isNotBlank()) {
                Text(show.summary,Modifier.padding(horizontal=18.dp).clickable {expanded=!expanded},
                    maxLines=if(expanded) Int.MAX_VALUE else 3,overflow=TextOverflow.Ellipsis,fontSize=14.sp,lineHeight=22.sp)
                if(show.summary.length>54)TextButton({expanded=!expanded},Modifier.padding(start=6.dp)){Text(if(expanded)"收起简介" else "展开简介")}
            }
            if((expanded || show.summary.length<=54) && (show.votes>0 || show.rank>0)){
                Text(listOfNotNull(if(show.votes>0)"${show.votes} 人评分" else null,if(show.rank>0)"排名 #${show.rank}" else null).joinToString("   ·   "),
                    Modifier.padding(horizontal=18.dp),fontSize=13.sp,color=Muted)
            }
            if(failed) Notice("暂时无法更新剧集，可以按集号选源。"){refresh++}
            if(loading) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal=18.dp))
            Row(Modifier.padding(horizontal=17.dp).fillMaxWidth().heightIn(min=54.dp),verticalAlignment=Alignment.CenterVertically){
                Text("剧集",fontWeight=FontWeight.Bold,fontSize=20.sp)
                Text("   "+episodes.size,color=Muted,fontSize=14.sp)
                Spacer(Modifier.weight(1f))
                TextButton({s.edit(n)}){Text("选择视频源  ›")}
            }
        }
        item{
            Row(Modifier.fillMaxWidth().padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically){
                Box{
                    val label=episodes.chunked(24).getOrNull(index)
                    TextButton({pickRange=true},enabled=episodes.size>24){
                        Text(if(label.isNullOrEmpty())"全部" else "${label.first().number} – ${label.last().number}"+if(episodes.size>24)"  ▾" else "",color=Teal)
                    }
                    DropdownMenu(pickRange,{pickRange=false}){
                        episodes.chunked(24).forEachIndexed {k,batch->
                            DropdownMenuItem({Text("${batch.first().number} – ${batch.last().number}")},{range=k;pickRange=false})
                        }
                    }
                }
                Spacer(Modifier.weight(1f))
                TextButton({desc=!desc}){Text(if(desc)"↑ 正序" else "↓ 倒序")}
                TextButton({grid=!grid}){Text(if(grid)"列表" else "网格")}
            }
        }
        if(grid) {
            items(subset.chunked(5)){row->
                Row(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=5.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                    repeat(5){ i->
                        val ep=row.getOrNull(i)
                        if(ep==null)Spacer(Modifier.weight(1f)) else {
                            val active=n==ep.number
                            val progress=s.library.mark(id,ep.number)
                            Box(Modifier.weight(1f).heightIn(min=52.dp).clip(RoundedCornerShape(13.dp))
                                .background(if(active)Teal else Mist).clickable{s.play(ep.number)},contentAlignment=Alignment.Center){
                                Text(ep.label,color=if(active)OnAccent else Ink,fontWeight=FontWeight.SemiBold)
                                if(progress!=null)ProgressRail(progress.fraction,Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(horizontal=6.dp,vertical=4.dp),
                                    if(active)OnAccent else Teal,Color.Transparent)
                            }
                        }
                    }
                }
            }
        } else items(subset,key={it.number}) { ep ->
            val number = ep.number
            val source = s.library.source(id,number)
            val saved = s.library.mark(id,number)
            Row(Modifier.fillMaxWidth().clickable {s.play(number)}.padding(start=16.dp,end=6.dp,top=10.dp,bottom=10.dp),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(48.dp).background(if(number==n) Teal else Mist,RoundedCornerShape(14.dp)),
                    contentAlignment=Alignment.Center) {
                    Text(ep.label,fontWeight=FontWeight.Bold,color=if(number==n) OnAccent else Ink,fontSize=15.sp)
                }
                Column(Modifier.weight(1f)) {
                    Text(ep.title.ifBlank {"第 "+ep.label+" 集"},fontWeight=FontWeight.SemiBold,maxLines=2,overflow=TextOverflow.Ellipsis)
                    if(ep.description.isNotBlank())Text(ep.description,maxLines=2,overflow=TextOverflow.Ellipsis,
                        color=Muted,fontSize=12.sp,lineHeight=17.sp)
                    val info = listOfNotNull(if(ep.label != number.toString()) "本季 $number" else null,
                        saved?.let { if(it.completed) "已看完" else stamp(it.time) },
                        source?.name ?: ep.date.ifBlank { "选择来源" })
                    Text(info.joinToString("  ·  "),color=Muted,fontSize=12.sp,lineHeight=18.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    saved?.let { ProgressRail(it.fraction,Modifier.fillMaxWidth().padding(top=4.dp)) }
                }
                IconButton({s.edit(number)}) { Icon(Icons.Default.MoreVert,"第 $number 集来源",tint=Teal) }
            }
            HorizontalDivider(Modifier.padding(start=76.dp,end=18.dp),color=Mist)
        }
        if(related.isNotEmpty())item {
            Section("关联作品")
            Posters(s,related)
        }
    }
    Row(Modifier.fillMaxWidth().background(if(pinned) Paper.copy(.98f) else Color.Transparent)
        .statusBarsPadding().padding(14.dp,7.dp),verticalAlignment=Alignment.CenterVertically) {
        Frosted {RoundAction(Icons.AutoMirrored.Filled.ArrowBack,"返回",Ink){s.popDetail()}}
        if(pinned)Text(show.title,Modifier.weight(1f).padding(horizontal=12.dp),fontWeight=FontWeight.Bold,maxLines=1,
            overflow=TextOverflow.Ellipsis,color=Ink)
        else Spacer(Modifier.weight(1f))
        Frosted{
            val liked=id.toString() in s.library.favorites
            RoundAction(if(liked)Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                if(liked)"取消收藏" else "收藏",if(liked) (if(Dark)Color(0xFFFF7390) else Color(0xFFDA3A5B)) else Ink){s.library.toggle(show)}
            Box {
                RoundAction(Icons.Default.MoreVert,"更多操作",Ink){menu=true}
                DropdownMenu(menu,{menu=false}){
                    if(id>0)DropdownMenuItem({Text("放送提醒")},{menu=false;reminder=true})
                    DropdownMenuItem({Text("加入片单")},{menu=false;showLists=true})
                    DropdownMenuItem({Text(if(mark?.completed==true)"取消第 $n 集看完" else "标记第 $n 集看完")},{
                        s.library.setFinished(show,n,mark?.completed!=true)
                        menu=false
                    })
                    if(id>0) DropdownMenuItem({Text("打开 Bangumi 条目")},{
                        menu=false
                        runCatching {context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW,
                            android.net.Uri.parse("https://bgm.tv/subject/$id")))}
                            .onFailure {android.widget.Toast.makeText(context,"没有可用的浏览器",android.widget.Toast.LENGTH_SHORT).show()}
                    })
                }
            }
        }
    }
    }
}

@Composable
fun About(close: () -> Unit) {
    val context = LocalContext.current
    var license by remember { mutableStateOf(false) }
    val content = if(license) remember { listOf("NOTICE.txt","LICENSE","Apache-2.0.txt").joinToString("\n\n") { name -> context.assets.open(name).bufferedReader().use { it.readText() } } }
        else "Android ${context.packageManager.getPackageInfo(context.packageName,0).versionName}\n\n基于 Kazumi Native 的独立 Android 实现，与 Kazumi 官方团队无隶属关系。设计与暖霞琥珀图标 © 2026 Kazumi Native 贡献者。\n\nBangumi 提供公开目录与封面。搜索会发送关键词。仅播放你有权使用的文件或 HTTPS 直链。浏览记录、来源和收藏保存在本机。\n\n本软件按 GNU GPL v3 分发，不提供担保。"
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
