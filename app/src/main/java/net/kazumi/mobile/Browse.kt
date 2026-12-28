package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import coil.request.ImageRequest
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.CancellationException
import java.time.LocalDate

@Composable
fun Heading(title: String, action: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(start=18.dp,end=10.dp,top=10.dp,bottom=10.dp).heightIn(min=48.dp),
        verticalAlignment=Alignment.CenterVertically) {
        Text(title,Modifier.weight(1f),fontSize=30.sp,fontWeight=FontWeight.Bold)
        action()
    }
}

@Composable
fun Notice(message: String, label: String = "重试", click: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(16.dp,6.dp).clip(RoundedCornerShape(16.dp))
        .background(Mist).padding(start=14.dp,end=4.dp,top=4.dp,bottom=4.dp),verticalAlignment=Alignment.CenterVertically) {
        Text(message,Modifier.weight(1f),fontSize=14.sp,lineHeight=20.sp,color=Muted)
        TextButton(click,Modifier.heightIn(min=48.dp)) { Text(label) }
    }
}

internal val LocalArtworkRetry=compositionLocalOf {0}

private val tones=listOf(
    Color(0xFF387C91) to Color(0xFFF0C699),Color(0xFF895365) to Color(0xFFFFB788),
    Color(0xFF575989) to Color(0xFFEDB6AD),Color(0xFF27645B) to Color(0xFFC3D39B),
    Color(0xFF574765) to Color(0xFFFFAE91),Color(0xFF3F6586) to Color(0xFF87C9D2)
)

// Draw a quiet landscape while the poster loads, including when offline or no image is supplied.
private fun Modifier.dusk(id:Int)=drawWithCache {
    val (tone,light)=tones[Math.floorMod(id,tones.size)]
    val width=size.width
    val height=size.height
    val direction=if(id%2==0)1f else -1f
    val drift=(Math.floorMod(id/6,11)-5)*.018f
    fun ridge(y:Float,variation:Float)=Path().apply{
        moveTo(0f,height*(y-.07f*direction))
        cubicTo(width*.30f,height*(y-.27f*variation),width*.40f,height*(y+.30f*variation),
            width,height*(y-.08f*variation))
        lineTo(width,height)
        lineTo(0f,height)
        close()
    }
    val back=ridge(.52f,direction)
    val middle=ridge(.65f+drift*.38f,-direction+drift*2)
    val foreground=ridge(.87f-drift*.24f,direction*.85f)
    val sky=Brush.verticalGradient(0f to tone,.65f to light,1f to tone)
    val center=Offset(width*(.5f+.18f*direction+drift),height*(.34f+drift*.63f))
    val radius=size.minDimension*.125f
    val haze=Brush.radialGradient(listOf(light.copy(.7f),Color.Transparent),center,radius=(radius*2.8f).coerceAtLeast(1f))
    val low=Brush.verticalGradient(listOf(tone,NightInk))
    onDrawBehind {
        drawRect(sky)
        drawRect(haze)
        drawCircle(Color(0xFFFFF2D4).copy(.92f),radius,center)
        drawPath(back,tone.copy(.45f))
        drawPath(middle,tone.copy(.85f))
        drawPath(foreground,low,alpha=.72f)
    }
}

@Composable
fun Artwork(show: Show, modifier: Modifier,wide:Boolean=false) {
    Box(modifier.dusk(show.id),contentAlignment=Alignment.Center) {
        if(show.image.isBlank() && show.id<0)PrivatePreview(show)
        if(show.image.isNotBlank())key(show.image,wide,LocalArtworkRetry.current) {
            val context=LocalContext.current
            val choices=remember { artworkChoices(show.image,wide,artworkRoute.preferMirror()) }
            var winner by remember { mutableIntStateOf(-1) }
            var backup by remember {mutableStateOf(false)}
            val lanes=if(choices.size>1 && show.id>0 && choices.any {it.startsWith("https://wsrv.nl/")})2 else 1
            if(lanes==2 && winner<0)LaunchedEffect(Unit){
                kotlinx.coroutines.delay(450)
                backup=true
            }
            for(lane in 0 until lanes)if((winner<0 || winner==lane) && (lane==0 || backup))key(lane){
                var index by remember {mutableIntStateOf(lane)}
                val attempt=index
                val request=remember(attempt) {
                    ImageRequest.Builder(context).data(choices[attempt]).apply {
                        if(show.id>0 && show.image.startsWith("https://")){
                            memoryCacheKey("cover:${show.id}:${if(wide)600 else 400}")
                            diskCacheKey("cover-v2:${choices[attempt]}")
                        }
                    }.crossfade(100).build()
                }
                AsyncImage(request,null,Modifier.matchParentSize(),contentScale=ContentScale.Crop,
                    onSuccess={
                        if(winner<0)winner=lane
                        if(choices.size>1 && winner==lane && it.result.dataSource==coil.decode.DataSource.NETWORK)
                            posterHealth.success(posterGroup(show.image),choices[attempt])
                    },
                    onError={
                        if(choices.size>1)posterHealth.failure(choices[attempt],it.result.throwable)
                        if(lanes==2)backup=true
                        if(index==attempt && attempt+lanes<choices.size)index+=lanes
                    })
            }
        }
    }
}

@Composable
fun Meta(show: Show) {
    Row(verticalAlignment=Alignment.CenterVertically) {
        if (show.score.isNotEmpty()) {
            Icon(Icons.Default.Star,null,Modifier.size(17.dp),tint=Color(0xFFFFD550))
            Text(" "+show.score+"   ",color=Color.White,fontSize=13.sp,fontWeight=FontWeight.Bold)
        }
        val count = if (show.count > 0) "共 " + show.count + " 集" else ""
        Text(listOf(show.year,count).filter { it.isNotEmpty() }.joinToString("   ·   "),
            color=Color.White,fontSize=13.sp)
    }
}

@Composable
internal fun Tile(show: Show, s: Session, modifier: Modifier = Modifier) {
    Column(modifier.clip(RoundedCornerShape(13.dp)).clickable { s.open(show) }) {
        Box {
            Artwork(show,Modifier.fillMaxWidth().aspectRatio(.7f).clip(RoundedCornerShape(13.dp)))
            if (show.score.isNotEmpty()) Row(Modifier.align(Alignment.TopEnd).padding(6.dp)
                .background(Color.Black.copy(alpha=.72f),CircleShape).padding(6.dp,1.dp),
                verticalAlignment=Alignment.CenterVertically) {
                Icon(Icons.Default.Star,null,Modifier.size(12.dp),tint=Color(0xFFFFDA6A))
                Text(" "+show.score,color=Color.White,fontSize=12.sp,lineHeight=17.sp)
            }
        }
        Text(show.title,Modifier.padding(top=6.dp),fontWeight=FontWeight.Medium,fontSize=14.sp,
            lineHeight=19.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
    }
}

@Composable
fun Favorite(s: Session, show: Show, dark: Boolean = false) {
    val added = show.id.toString() in s.library.favorites
    FilledTonalIconButton({ s.library.toggle(show) },Modifier.size(48.dp),
        colors=IconButtonDefaults.filledTonalIconButtonColors(
            containerColor=if(dark) Color.White.copy(.24f) else Mist,
            contentColor=if(dark) Color.White else Teal)) {
        Icon(if(added) Icons.Default.Favorite else Icons.Default.FavoriteBorder,if(added)"取消收藏" else "收藏")
    }
}

@Composable
internal fun FollowButton(book:CollectionBook,show:Show,overlay:Boolean=false){
    val info=book.info(show.id)
    var choose by remember {mutableStateOf(false)}
    Box {
        if(overlay)IconButton({choose=true},Modifier.size(48.dp).background(Color.White.copy(.25f),CircleShape)){
            Icon(if(info.status==0)Icons.Default.Add else Icons.Default.Check,"追番状态",tint=Color.White)
        }
        else FilledTonalButton({choose=true},contentPadding=PaddingValues(horizontal=12.dp),modifier=Modifier.heightIn(min=48.dp),
            colors=ButtonDefaults.filledTonalButtonColors(containerColor=Mist,contentColor=Ink)){
            Icon(if(info.status==0)Icons.Default.Add else Icons.Default.Check,null,Modifier.size(18.dp))
            Text(if(info.status==0)"追番" else watchLabels.getValue(info.status),fontWeight=FontWeight.SemiBold)
        }
        DropdownMenu(choose,{choose=false}){
            watchLabels.forEach { (id,label) ->
                DropdownMenuItem({Text(if(id==0)"取消追番" else label)},{
                    book.set(show,id,info.lists)
                    choose=false
                },enabled=id!=info.status)
            }
        }
    }
}

@Composable
private fun Hero(s:Session,shows:List<Show>){
    val pages=shows.take(5)
    if(pages.isEmpty())return
    val pager=rememberPagerState(pageCount={pages.size})
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(pages[pager.settledPage.coerceIn(pages.indices)].id) {
        kotlinx.coroutines.delay(600)
        val current=pages[pager.settledPage.coerceIn(pages.indices)]
        if(current.id>0 && lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)){
            try {s.catalog.info(current.id)}
            catch(e:CancellationException){throw e}
            catch(_:Exception){}
        }
    }
    var paused by rememberSaveable {mutableStateOf(false)}
    val accessible=androidx.compose.ui.platform.LocalAccessibilityManager.current
    // Don't cancel our own animation when the pager starts scrolling.
    val dragging by pager.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(paused,dragging,pages,accessible){
        if(!paused && !dragging && pages.size>1){
            val delayMs=accessible?.calculateRecommendedTimeoutMillis(7500L,true,true,true) ?:7500L
            while(true){
                kotlinx.coroutines.delay(delayMs)
                if(lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED) && !pager.isScrollInProgress){
                    pager.animateScrollToPage((pager.currentPage+1)%pages.size)
                }
            }
        }
    }
    Box(Modifier.padding(horizontal=19.dp).fillMaxWidth().clip(RoundedCornerShape(25.dp))){
        HorizontalPager(pager,Modifier.fillMaxWidth(),beyondViewportPageCount=1,key={pages[it].id}) { i->
            val show=pages[i]
            Box(Modifier.fillMaxWidth().heightIn(min=316.dp).clickable {s.open(show)}){
                Artwork(show,Modifier.matchParentSize(),wide=true)
                Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                    0f to Color.Transparent,.19f to Color.Black.copy(.03f),.43f to Color.Black.copy(.32f),.85f to Color.Black.copy(.79f),1f to Color.Black.copy(.87f))))
                Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(start=19.dp,end=20.dp,bottom=31.dp)){
                    Spacer(Modifier.height(108.dp))
                    Text(show.title,fontSize=23.sp,lineHeight=29.sp,fontWeight=FontWeight.Bold,color=Color.White,
                        maxLines=2,overflow=TextOverflow.Ellipsis)
                    Spacer(Modifier.height(4.dp))
                    Meta(show)
                    Row(Modifier.padding(top=13.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
                        Button({s.open(show,true)},Modifier.heightIn(min=48.dp),colors=ButtonDefaults.buttonColors(Color.White,NightInk)){
                            Icon(Icons.Default.PlayArrow,null,Modifier.size(21.dp))
                            Text("播放",fontWeight=FontWeight.Bold,fontSize=16.sp)
                        }
                        FollowButton(s.library.book,show,true)
                    }
                }
            }
        }
        if(pages.size>1){
            Row(Modifier.align(Alignment.BottomCenter).padding(bottom=13.dp),horizontalArrangement=Arrangement.spacedBy(5.dp)){
                repeat(pages.size){index->
                    Box(Modifier.size(if(index==pager.currentPage)15.dp else 5.dp,5.dp)
                        .background(if(index==pager.currentPage)Color.White else Color.White.copy(.45f),CircleShape))
                }
            }
            IconButton({paused=!paused},Modifier.align(Alignment.BottomEnd).padding(end=8.dp,bottom=6.dp)){
                if(paused)Icon(Icons.Default.PlayArrow,"继续轮播",Modifier.size(19.dp),tint=Color.White)
                else Canvas(Modifier.size(13.dp).semantics{contentDescription="暂停轮播"}){
                    for(x in listOf(.15f,.62f))drawRoundRect(Color.White.copy(.85f),
                        androidx.compose.ui.geometry.Offset(size.width*x,0f),androidx.compose.ui.geometry.Size(size.width*.22f,size.height),
                        androidx.compose.ui.geometry.CornerRadius(3f,3f))
                }
            }
        }
    }
}

@Composable
internal fun ProgressRail(value:Float,modifier:Modifier=Modifier,fill:Color=Teal,track:Color=Mist){
    Box(modifier.height(4.dp).clip(CircleShape).background(track)){
        Box(Modifier.fillMaxHeight().fillMaxWidth(value.coerceIn(0f,1f)).background(fill,CircleShape))
    }
}

@Composable
internal fun Home(s:Session,style:Appearance){
    val columns=LocalPosterColumns.current
    var checkingUpdate by rememberSaveable {mutableStateOf(false)}
    if(checkingUpdate)UpdateDialog {checkingUpdate=false}
    var customizing by rememberSaveable {mutableStateOf(false)}
    if(customizing)StylePanel(style){customizing=false}
    val ongoing=remember(s.library.shows,s.library.revision){s.library.continuations()}
    var batch by rememberSaveable { mutableIntStateOf(0) }
    fun rotated(list:List<Show>):List<Show>{
        if(list.size<=1)return list
        val offset=(batch * 5) % list.size
        return list.drop(offset)+list.take(offset)
    }
    val featured=rotated(s.recommendations)
    var about by remember {mutableStateOf(false)}
    var settings by remember {mutableStateOf(false)}
    var wall by rememberSaveable {mutableStateOf("")}
    if(about) About {about=false}
    val shelves=linkedMapOf("今日放送" to s.today.orEmpty(),"当季新番" to rotated(s.season.orEmpty()),
        "热门动画" to rotated(s.popular.orEmpty()),"高分作品" to rotated(s.ranked.orEmpty()),
        "正在追番" to s.library.shows.filter {s.library.book.info(it.id).status==1},
        "我的喜爱" to s.library.shows.filter {it.id.toString() in s.library.favorites},
        "本地视频" to s.library.shows.filter {it.id<0})
    shelves["最新上架"]=premieres(s.season.orEmpty(),s.date)
    val seen=featured.take(5).mapTo(mutableSetOf()){it.id}
    listOf("今日放送","当季新番","热门动画","高分作品").forEach {key->
        if(key !in style.hidden){
            val sorted=shelves[key].orEmpty().sortedBy {it.id in seen}
            shelves[key]=sorted
            sorted.take(4).forEach {seen.add(it.id)}
        }
    }
    val upcoming=upcomingRows(s.date,s.week.orEmpty(),seen)
    shelves.putAll(upcoming)
    shelves["口碑回顾"]=s.ranked.orEmpty().filterNot {it.id in seen}.take(columns*3)
    val quarters=(1..4).map {Quarter.from(s.date).move(-it)}
    for(q in quarters)shelves[q.archiveTitle]=s.archives[q].orEmpty()
    val visibleRows=style.order.filterNot {it in style.hidden}.flatMap {key->
        if(key=="接下来放送")upcoming.keys.toList() else listOf(key)
    }.filter {shelves[it]?.isNotEmpty()==true}
    @Composable fun warmNext(label:String){
        val i=visibleRows.indexOf(label)
        if(i>=0)visibleRows.getOrNull(i+1)?.let {WarmPosters(shelves[it].orEmpty())}
    }
    val homeScroll=androidx.compose.foundation.lazy.rememberLazyListState()
    if(wall.isNotEmpty()){
        androidx.activity.compose.BackHandler {wall=""}
        Column {
            Heading(wall){TextButton({wall=""}){Text("返回首页")}}
            if(wall in listOf("最新上架","当季新番","热门动画")){
                key(wall){ExploreGrid(s,wall)}
            }else Grid(s,shelves[wall].orEmpty())
        }
        return
    }
    LazyColumn(state=homeScroll,contentPadding=PaddingValues(bottom=96.dp)){
        item {
            Row(Modifier.fillMaxWidth().padding(top=5.dp,end=17.dp),horizontalArrangement=Arrangement.End){
                Frosted {
                    ShuffleButton {batch++}
                    RoundAction(Icons.Default.Add,"打开视频、文件夹或 HTTPS 直链"){s.privateShow()}
                    Box{
                        RoundAction(Icons.Default.Settings,"设置"){settings=true}
                        DropdownMenu(settings,{settings=false}){
                            DropdownMenuItem({Text("规则仓库")},{settings=false;s.rulePage="catalog"})
                            DropdownMenuItem({Text("视频源与网络设置")},{settings=false;s.rulePage="manage"})
                            DropdownMenuItem({Text("外观与首页")},{settings=false;customizing=true})
                            DropdownMenuItem({Text("片库备份")},{settings=false;s.switchTo(1,false);s.libraryPanel="备份"})
                            DropdownMenuItem({Text("检查更新")},{settings=false;checkingUpdate=true})
                            DropdownMenuItem({Text("关于与许可")},{settings=false;about=true})
                        }
                    }
                }
            }
            Text("Kazumi",Modifier.padding(start=17.dp,top=6.dp,bottom=9.dp),fontSize=32.sp,lineHeight=39.sp,
                fontWeight=FontWeight.Bold,letterSpacing=(-.9).sp)
        }
        if(featured.isEmpty() && s.library.shows.isEmpty()){
            item {
                Box(Modifier.fillMaxWidth().padding(vertical=40.dp),contentAlignment=Alignment.Center){
                    if(s.failedFeeds.size==Feed.entries.size)
                        TextButton({s.refresh++}){Text("重新加载番剧目录")}
                    else CircularProgressIndicator(Modifier.size(28.dp),strokeWidth=2.dp)
                }
            }
        }
        style.order.filterNot {it in style.hidden}.forEach {name->
            val list=shelves[name].orEmpty()
            when {
                name=="继续观看" && ongoing.isNotEmpty()->item(key=name){
                    Section(name){s.libraryTab="历史";s.switchTo(1,false)}
                    if(ongoing.size==1){
                        val (show,m)=ongoing.first()
                        Row(Modifier.fillMaxWidth().clickable{s.open(show)}.padding(start=19.dp,end=14.dp),
                            verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(13.dp)){
                            ResumeImage(show,Modifier.width(128.dp).height(79.dp)){s.open(show,true)}
                            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)){
                                Text(show.title,fontSize=17.sp,fontWeight=FontWeight.Bold,maxLines=2,overflow=TextOverflow.Ellipsis)
                                Text("第 ${m.episode} 集"+if(m.duration>0)" · 还剩 "+stamp(m.duration-m.time) else "",
                                    color=Muted,fontSize=12.sp,lineHeight=16.sp)
                                if(m.fraction>0)ProgressRail(m.fraction)
                            }
                            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,"详情",tint=Muted)
                        }
                    }else LazyRow(contentPadding=PaddingValues(horizontal=19.dp),horizontalArrangement=Arrangement.spacedBy(14.dp)){
                        items(ongoing.take(20),key={it.first.id}){(show,m)->
                            Column(Modifier.width(210.dp).clickable{s.open(show)}){
                                ResumeImage(show,Modifier.fillMaxWidth().height(126.dp)){s.open(show,true)}
                                if(m.duration>0)ProgressRail(m.fraction,Modifier.padding(top=4.dp))
                                Text(show.title,Modifier.padding(top=5.dp),maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.SemiBold)
                                Text("第 ${m.episode} 集"+if(m.duration>0)" · 还剩 "+stamp(m.duration-m.time) else "",color=Muted,fontSize=12.sp)
                            }
                        }
                    }
                    Spacer(Modifier.height(22.dp))
                }
                name=="精选推荐" && featured.isNotEmpty()->item(key=name){key(batch){Hero(s,featured)}}
                name=="接下来放送" -> upcoming.forEach {(label,shows)->
                    item(key=label){
                        Section(label){wall=label}
                        Posters(s,shows)
                        warmNext(label)
                    }
                }
                name=="口碑回顾" && list.isNotEmpty()->{
                    item(key=name){Section(name){wall=name}}
                    posterRows(s,name,list,columns)
                }
                name=="往季精选" && featured.isNotEmpty() -> {
                    val excluded=shelves.filterKeys {key->quarters.none {it.archiveTitle==key}}
                        .values.flatten().mapTo(mutableSetOf()){it.id}
                    for(q in quarters){
                        val saved=s.archives[q]
                        if(saved==null){
                            item(key="load-$q"){ArchiveLoader(s,q)}
                            break
                        }
                        val titles=saved.filter {excluded.add(it.id)}
                        if(titles.isNotEmpty()){
                            item(key=q.archiveTitle){Section(q.archiveTitle){wall=q.archiveTitle}}
                            posterRows(s,q.archiveTitle,titles.take(columns*2),columns)
                        }
                    }
                }
                list.isNotEmpty()->item(key=name){
                    Section(name){if(name=="今日放送")s.switchTo(2,false) else wall=name}
                    Posters(s,if(name=="当季新番" || name=="最新上架")list.take(24) else list,name=="最新上架")
                    warmNext(name)
                }
            }
        }
        item {
            Box(Modifier.fillMaxWidth().padding(vertical=22.dp),contentAlignment=Alignment.Center){
                FilledTonalButton({customizing=true}){Text("自定义首页")}
            }
        }
    }
}

@Composable
private fun ResumeImage(show:Show,modifier:Modifier,play:()->Unit){
    Box(modifier.clip(RoundedCornerShape(15.dp)).clickable(onClick=play),contentAlignment=Alignment.Center){
        Artwork(show,Modifier.matchParentSize(),wide=true)
        Box(Modifier.matchParentSize().background(Color.Black.copy(.18f)))
        Icon(Icons.Default.PlayArrow,"继续播放",Modifier.size(43.dp).background(Color.Black.copy(.4f),CircleShape).padding(7.dp),tint=Color.White)
    }
}

@Composable
private fun ShuffleButton(action:()->Unit){
    IconButton(action,Modifier.size(48.dp)){
        val tint=Teal
        Canvas(Modifier.size(23.dp).semantics {contentDescription="换一批"}){
            val u=size.width/24
            for(i in listOf(1f,-1f)){
                fun y(v:Float)=(12+(v-12)*i)*u
                val path=Path().apply {
                    moveTo(2*u,y(6f))
                    cubicTo(11*u,y(6f),11*u,y(18f),18*u,y(18f))
                    lineTo(22*u,y(18f))
                    moveTo(19*u,y(15f));lineTo(22*u,y(18f));lineTo(19*u,y(21f))
                }
                drawPath(path,tint,style=androidx.compose.ui.graphics.drawscope.Stroke(2*u,cap=StrokeCap.Round,join=StrokeJoin.Round))
            }
        }
    }
}

@Composable
internal fun Section(name:String,open:(()->Unit)?=null) {
    Row(Modifier.padding(start=19.dp,top=17.dp,bottom=5.dp)
        .then(if(open==null)Modifier else Modifier.clickable(onClick=open)).heightIn(min=42.dp),
        verticalAlignment=Alignment.CenterVertically){
        Text(name,fontWeight=FontWeight.Bold,fontSize=19.sp)
        if(open!=null)Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,null,Modifier.size(22.dp),tint=Muted)
    }
}

@Composable
internal fun Posters(s: Session, shows: List<Show>,dates:Boolean=false) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val count=LocalPosterColumns.current
        val width=(maxWidth-32.dp-12.dp*(count-1))/count
        LazyRow(contentPadding=PaddingValues(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
            items(shows,key={it.id}) { show->
                Column(Modifier.width(width)){
                    Tile(show,s,Modifier.fillMaxWidth())
                    if(dates)PremiereDate(show)
                }
            }
        }
    }
}

@Composable
internal fun Grid(s: Session, shows: List<Show>) {
    LazyVerticalGrid(GridCells.Fixed(LocalPosterColumns.current),contentPadding=PaddingValues(16.dp,6.dp,16.dp,104.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
        items(shows,key={it.id}) { Tile(it,s) }
    }
}

@Composable
fun Shelf(s: Session) = CollectionShelf(s)

@Composable
fun History(s: Session) {
    val history = remember(s.library.revision,s.library.shows){ s.library.history() }
    LazyColumn(contentPadding=PaddingValues(bottom=100.dp)) {
        item { Heading("观看历史"){ if(history.isNotEmpty())HistoryControl(s.library) } }
        if (history.isEmpty()) item { Notice("播放后可在这里找回每部作品的进度。","去首页"){s.switchTo(0,false)} }
        items(history,key={it.first.id}) { (show,mark) ->
            Row(Modifier.fillMaxWidth().clickable {s.open(show)}.padding(16.dp,10.dp),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(14.dp)) {
                Artwork(show, Modifier.size(70.dp,98.dp).clip(RoundedCornerShape(12.dp)))
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(7.dp)) {
                    Text(show.title,fontWeight=FontWeight.Bold,maxLines=2,overflow=TextOverflow.Ellipsis)
                    Text("第 "+mark.episode+" 集   ·   "+if(mark.completed)"已看完" else stamp(mark.time),color=Muted,fontSize=14.sp)
                    LinearProgressIndicator({mark.fraction},Modifier.fillMaxWidth())
                }
                FilledIconButton({s.open(show,true)},Modifier.size(48.dp)) { Icon(Icons.Default.PlayArrow,"继续观看") }
                HistoryControl(s.library,show,mark)
            }
        }
    }
}
