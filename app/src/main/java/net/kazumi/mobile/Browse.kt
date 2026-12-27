package net.kazumi.mobile

import androidx.compose.foundation.*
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

@Composable
fun Artwork(show: Show, modifier: Modifier) {
    val palettes = listOf(0xFF216777,0xFF8D6256,0xFF545576,0xFF416957,0xFF995060)
    val tone = Color(palettes[Math.floorMod(show.id,palettes.size)])
    Box(modifier.background(Brush.linearGradient(listOf(tone,Ink))),contentAlignment=Alignment.Center) {
        Text(show.title.take(1),color=Color.White.copy(alpha=.23f),fontSize=46.sp,fontWeight=FontWeight.Bold)
        if (show.image.isNotBlank()) AsyncImage(show.image,null,Modifier.matchParentSize(),contentScale=ContentScale.Crop)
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
private fun Tile(show: Show, s: Session, modifier: Modifier = Modifier) {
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
        Text(show.title,Modifier.padding(top=6.dp),fontWeight=FontWeight.SemiBold,fontSize=14.sp,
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
private fun Hero(s: Session, show: Show, mark: Mark?) {
    Box(Modifier.fillMaxWidth().padding(horizontal=16.dp).heightIn(min=242.dp)
        .clip(RoundedCornerShape(24.dp)).clickable { s.open(show) }) {
        Artwork(show,Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Transparent,Color.Black.copy(.86f)))))
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(18.dp)) {
            Spacer(Modifier.height(55.dp))
            if (mark != null) Text("继续观看   ·   第 "+mark.episode+" 集",color=Color.White,fontSize=13.sp)
            Text(show.title,fontSize=23.sp,lineHeight=29.sp,fontWeight=FontWeight.Bold,color=Color.White,
                maxLines=2,overflow=TextOverflow.Ellipsis)
            if (mark != null) {
                Text(if(mark.completed) "已看完" else stamp(mark.time)+"  /  "+stamp(mark.duration),
                    fontSize=14.sp,color=Color.White)
                LinearProgressIndicator({mark.fraction},Modifier.fillMaxWidth().padding(top=6.dp),color=Color.White,trackColor=Color.White.copy(.3f))
            } else Meta(show)
            Row(Modifier.padding(top=12.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                Button({s.open(show,true)}, Modifier.heightIn(min=48.dp),colors=ButtonDefaults.buttonColors(Color.White,Ink)) {
                    Icon(Icons.Default.PlayArrow,null)
                    Text(if(mark == null) "播放" else if(mark.completed) "重新播放" else "续播",fontWeight=FontWeight.Bold)
                }
                Favorite(s,show,true)
            }
        }
    }
}

@Composable
fun Home(s: Session) {
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(retry) {
        if(s.today == null) {
            s.dayError = false
            try { s.today = s.catalog.today() }
            catch(e: CancellationException) { throw e }
            catch(_: Exception) { s.dayError = true }
        }
    }
    val ongoing=s.library.history().filterNot { it.second.completed }
    val recent=ongoing.firstOrNull()
    val featured = recent?.first ?: s.catalog.selection.first()
    var about by remember { mutableStateOf(false) }
    if (about) About { about=false }
    LazyColumn(contentPadding=PaddingValues(bottom=16.dp)) {
        item { Heading("Kazumi") {
            IconButton({s.rulePage="manage"}) { Icon(Icons.Default.Settings,"视频源规则",tint=Teal) }
            IconButton({ about=true }) { Icon(Icons.Default.Info,"关于与许可",tint=Teal) }
            IconButton({s.tab=3}) { Icon(Icons.Default.Search,"搜索番剧",tint=Teal) }
        } }
        item { OutlinedButton({s.privateShow()},Modifier.fillMaxWidth().padding(horizontal=16.dp)){
            Text("打开视频、文件夹或 HTTPS 直链")
        } }
        item { Hero(s,featured,recent?.second) }
        if(ongoing.size>1) item {
            Column(Modifier.padding(horizontal=16.dp)){
                Heading("继续观看")
                androidx.compose.foundation.lazy.LazyRow(horizontalArrangement=Arrangement.spacedBy(12.dp)){
                    items(ongoing.size){ i ->
                        val (work,m)=ongoing[i]
                        Column(Modifier.width(145.dp).clickable{s.open(work,true)}.padding(vertical=10.dp)){
                            Text(work.title,maxLines=1,overflow=TextOverflow.Ellipsis)
                            Text("第 ${m.episode} 集 · "+stamp(m.time),color=Muted,fontSize=13.sp)
                            LinearProgressIndicator({m.fraction},Modifier.fillMaxWidth())
                        }
                    }
                }
            }
        }
        item {
            Section("今日放送")
            val list = s.today
            when {
                list != null -> Posters(s,list)
                s.dayError -> Notice("放送表暂时无法连接，可浏览下方精选。") {retry++}
                else -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(18.dp,10.dp))
            }
        }
        item { Section("动画精选"); Posters(s,s.catalog.selection.filter { it.id != featured.id }) }
    }
}

@Composable
private fun Section(name: String) {
    Text(name,Modifier.padding(start=18.dp,top=21.dp,bottom=10.dp),fontWeight=FontWeight.Bold,fontSize=20.sp)
}

@Composable
private fun Posters(s: Session, shows: List<Show>) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val width = ((maxWidth-56.dp)/3).coerceIn(96.dp,142.dp)
        LazyRow(contentPadding=PaddingValues(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
            items(shows,key={it.id}) { Tile(it,s,Modifier.width(width)) }
        }
    }
}

@Composable
private fun Grid(s: Session, shows: List<Show>) {
    LazyVerticalGrid(GridCells.Adaptive(99.dp),contentPadding=PaddingValues(16.dp,6.dp,16.dp,24.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
        items(shows,key={it.id}) { Tile(it,s) }
    }
}

@Composable
fun Shelf(s: Session) {
    var local by rememberSaveable { mutableStateOf(false) }
    var privateOnly by rememberSaveable {mutableStateOf(false)}
    val shows = s.library.shows.filter {
        if(privateOnly) it.id<0 else if(local) s.library.bound(it.id).isNotEmpty() else it.id.toString() in s.library.favorites
    }
    Column {
        Heading("片库")
        Row(Modifier.padding(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(10.dp)) {
            FilterChip(!local && !privateOnly,{local=false;privateOnly=false},{ Text("我的收藏") })
            FilterChip(local && !privateOnly,{local=true;privateOnly=false},{ Text("已配来源") })
            FilterChip(privateOnly,{privateOnly=true},{Text("私人")})
        }
        if(shows.isEmpty()) Notice(if(local) "在详情页选择视频源后，作品就会出现在这里。" else "轻点作品旁的爱心，将它加入片库。","去搜索") {s.tab=3}
        else Grid(s,shows)
    }
}

@Composable
fun History(s: Session) {
    val history = s.library.history()
    LazyColumn {
        item { Heading("观看历史") }
        if (history.isEmpty()) item { Notice("播放后可在这里找回每部作品的进度。","去首页"){s.tab=0} }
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
            }
        }
    }
}

@Composable
fun SearchPage(s: Session) {
    val focus = LocalFocusManager.current
    var input by rememberSaveable { mutableStateOf(s.query) }
    var retry by remember {mutableIntStateOf(0)}
    val query = s.query
    fun submit() {
        focus.clearFocus()
        s.query = input.trim()
        s.results = null
        s.searchError = false
        retry++
    }
    LaunchedEffect(query,retry) {
        if (query.isNotEmpty() && s.results == null) {
            try { s.results = s.catalog.search(query) }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { s.searchError = true; s.results = emptyList() }
        }
    }
    Column {
        Heading("搜索")
        OutlinedTextField(input,{input=it.take(100)},Modifier.fillMaxWidth().padding(horizontal=16.dp),
            placeholder={Text("输入番剧名称")},singleLine=true,shape=RoundedCornerShape(18.dp),
            keyboardOptions=KeyboardOptions(imeAction=ImeAction.Search),keyboardActions=KeyboardActions(onSearch={submit()}),
            trailingIcon={ IconButton({submit()}){Icon(Icons.Default.Search,"提交搜索")} })
        Spacer(Modifier.height(10.dp))
        val local = (s.library.shows + s.catalog.selection + s.today.orEmpty()).distinctBy { it.id }.filter { it.matches(query) }
        if (query.isBlank()) Section("浏览作品")
        else if (s.searchError) Notice("在线搜索失败，当前仅显示本机匹配。"){submit()}
        else if (s.results == null) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal=18.dp))
        val items = (s.results.orEmpty()+local).distinctBy {it.id}
        if (items.isEmpty() && s.results != null) Notice("没有找到作品，试试其他片名。","清空") {input="";submit()}
        else Grid(s,items)
    }
}
