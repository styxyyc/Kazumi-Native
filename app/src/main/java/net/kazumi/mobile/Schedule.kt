package net.kazumi.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import java.time.LocalDate

@Composable
internal fun Discovery(s:Session){
    androidx.lifecycle.compose.LifecycleResumeEffect(s) {
        val today=LocalDate.now()
        if(today!=s.date)s.date=today
        onPauseOrDispose {}
    }
    LaunchedEffect(s.date) {
        val now=java.time.ZonedDateTime.now()
        val tomorrow=now.toLocalDate().plusDays(1).atStartOfDay(now.zone)
        delay(java.time.Duration.between(now,tomorrow).toMillis().coerceAtLeast(1_000L))
        s.date=LocalDate.now()
    }
    LaunchedEffect(s.refresh,s.date){
        val now=System.currentTimeMillis()
        val quarter=Quarter.from(s.date)
        s.failedFeeds=emptySet()
        if(s.refresh>0)s.refreshing=true
        coroutineScope {
            for(feed in Feed.entries)launch {
                val cached=s.feeds[feed]?.takeIf {it.freshEnough(now)} ?: s.catalog.snapshots.read(feed)
                if(cached!=null)s.feeds[feed]=cached else s.feeds.remove(feed)
                val data=try {
                    when(feed){
                        Feed.WEEK -> s.catalog.week()
                        Feed.SEASON -> mapOf(0 to s.catalog.seasonal(quarter))
                        Feed.POPULAR -> mapOf(0 to s.catalog.page(SearchSpec("",sort="heat")).works)
                        Feed.RANKED -> mapOf(0 to s.catalog.ranked())
                    }.also {rows->require(rows.values.any {it.isNotEmpty()})}
                }catch(e:CancellationException){throw e}
                catch(_:Exception){s.failedFeeds=s.failedFeeds+feed;return@launch}
                val page=FeedPage(feed,System.currentTimeMillis(),data)
                s.feeds[feed]=page
                s.catalog.snapshots.save(page)
            }
        }
        s.refreshing=false
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun RefreshSurface(s:Session,content:@Composable ()->Unit) {
    androidx.compose.material3.pulltorefresh.PullToRefreshBox(
        isRefreshing=s.refreshing,onRefresh={s.refresh++},modifier=Modifier.fillMaxSize()
    ){content()}
}

@Composable
internal fun FeedNotice(s:Session,failed:Set<Feed>){
    if(failed.isEmpty())return
    val saved=failed.mapNotNull {s.feeds[it]?.updated}
    val label=when {
        failed.size>1 -> "部分栏目"
        failed.first()==Feed.WEEK -> "放送表"
        else -> failed.first().section
    }
    if(saved.isEmpty()){
        Notice(label+"暂时无法刷新，可继续观看本地视频。"){s.refresh++}
    }else{
        val time=java.time.Instant.ofEpochMilli(saved.min()).atZone(java.time.ZoneId.systemDefault())
        val shown=time.format(java.time.format.DateTimeFormatter.ofPattern("M 月 d 日 HH:mm"))
        Notice(label+"显示缓存 · "+shown){s.refresh++}
    }
}

@Composable
internal fun Schedule(s:Session){
    var reminders by remember {mutableStateOf(false)}
    if(reminders)AiringList(s){reminders=false}
    var mode by rememberSaveable {mutableIntStateOf(0)}
    val today=s.date
    var day by rememberSaveable(today) {mutableIntStateOf(dayIndex(today))}
    var tracked by rememberSaveable {mutableStateOf(false)}
    var offset by rememberSaveable {mutableIntStateOf(0)}
    val quarter=Quarter.from(today).move(offset)
    var other by remember(quarter){mutableStateOf<List<Show>?>(null)}
    LaunchedEffect(mode,quarter,s.refresh){
        if(mode==1 && offset!=0){
            try {other=s.catalog.seasonal(quarter)}
            catch(e:CancellationException){throw e}
            catch(_:Exception){other=emptyList()}
        }
    }
    Column {
        Heading("时间表"){
            RoundAction(Icons.Default.Notifications,"放送提醒"){reminders=true}
            FilterChip(tracked,{tracked=!tracked},{Text(if(tracked)"✓ 只看追番" else "只看追番")},shape=CircleShape)
        }
        Segments(listOf("每周放送","季度浏览"),mode,Modifier.padding(horizontal=17.dp,vertical=7.dp)){mode=it}
        if(mode==0) {
            Row(Modifier.fillMaxWidth().padding(horizontal=14.dp,vertical=12.dp)){
                for(i in 1..7) {
                    val current=dayIndex(today)==i
                    Column(Modifier.weight(1f).clip(CircleShape)
                        .background(if(day==i)Teal else Color.Transparent).clickable{day=i}.padding(vertical=9.dp),
                        horizontalAlignment=Alignment.CenterHorizontally){
                        Text(if(current)"今天" else "周"+"一二三四五六日"[i-1],fontSize=12.sp,color=if(day==i)OnAccent else Muted)
                        Text(today.plusDays((i-dayIndex(today)).toLong()).dayOfMonth.toString(),fontWeight=FontWeight.Bold,
                            color=if(day==i)OnAccent else if(current)Teal else Ink)
                    }
                }
            }
        }else Row(Modifier.fillMaxWidth().padding(vertical=6.dp),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.SpaceEvenly){
            TextButton({offset--},enabled=quarter.year>1901){Text("上一季")}
            TextButton({offset=0}){Text(quarter.label,fontWeight=FontWeight.Bold)}
            TextButton({offset++},enabled=offset<4){Text("下一季")}
        }
        val all=if(mode==0)s.week?.get(day) else if(offset==0)s.season else other
        val feed=if(mode==0)Feed.WEEK else if(offset==0)Feed.SEASON else null
        if(feed!=null && feed in s.failedFeeds)FeedNotice(s,setOf(feed))
        val results=all?.filter { !tracked || s.library.book.info(it.id).status in listOf(1,3) }
        when {
            all==null && feed!=null && feed in s.failedFeeds -> Unit
            all==null -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp))
            all.isEmpty()->Notice("暂无放送数据。"){s.refresh++}
            results.isNullOrEmpty()->Notice("没有在看或想看的作品。","看全部"){tracked=false}
            else->key(mode,day,offset,tracked){Grid(s,results)}
        }
    }
}
