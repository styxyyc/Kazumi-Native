package net.kazumi.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.foundation.shape.RoundedCornerShape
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
    LaunchedEffect(s.date,s.season==null){
        if(s.season==null)s.recentIndex=withContext(Dispatchers.Default){s.catalog.titles.recent(s.date)}
    }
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
        if(s.refresh>0){s.refreshing=true;s.archives.clear();s.morePopular.clear()}
        coroutineScope {
            for(feed in Feed.entries)launch {
                val cached=s.feeds[feed]?.takeIf {it.freshEnough(now)} ?: s.catalog.snapshots.read(feed)
                if(cached!=null)s.feeds[feed]=cached else s.feeds.remove(feed)
                if(cached!=null && s.refresh==0 && recentlyLoaded(cached.updated,now,15))return@launch
                val data=try {
                    when(feed){
                        Feed.WEEK -> s.catalog.week()
                        Feed.SEASON -> mapOf(0 to s.catalog.seasonal(quarter))
                        Feed.POPULAR -> mapOf(0 to s.catalog.popular())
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
        var menu by remember {mutableStateOf(false)}
        Row(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=6.dp),verticalAlignment=Alignment.CenterVertically){
            Frosted {RoundAction(Icons.Default.Notifications,"放送提醒",Ink){reminders=true}}
            Spacer(Modifier.weight(1f))
            Box {
                Frosted {
                    TextButton({menu=true},Modifier.heightIn(min=48.dp)){
                        Icon(Icons.Default.DateRange,"日历",Modifier.size(22.dp),tint=Ink)
                        Text("  "+if(mode==0)"本周" else quarter.label,color=Ink,fontWeight=FontWeight.SemiBold)
                    }
                }
                DropdownMenu(menu,{menu=false}){
                    DropdownMenuItem({Text("本周放送")},{mode=0;day=dayIndex(today);offset=0;menu=false})
                    for(i in 1 downTo -10){
                        DropdownMenuItem({Text(Quarter.from(today).move(i).label)},{offset=i;mode=1;menu=false})
                    }
                }
            }
        }
        Text("时间表",Modifier.padding(start=19.dp,top=6.dp,bottom=14.dp),fontWeight=FontWeight.Bold,fontSize=33.sp)
        if(mode==0){
            Row(Modifier.fillMaxWidth().padding(horizontal=17.dp).background(Mist,RoundedCornerShape(23.dp)).padding(5.dp)){
                for(i in 1..7){
                    val active=i==day
                    val color=if(active)Paper else Ink
                    Column(Modifier.weight(1f).heightIn(min=68.dp).clip(RoundedCornerShape(19.dp))
                        .background(if(active)Ink else Color.Transparent).clickable{day=i},
                        horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center){
                        Text(if(i==dayIndex(today))"今天" else WEEKDAYS[i-1].toString(),fontSize=13.sp,color=color)
                        Text(today.plusDays((i-dayIndex(today)).toLong()).dayOfMonth.toString(),
                            fontSize=20.sp,fontWeight=FontWeight.SemiBold,color=color)
                    }
                }
            }
        }
        val all=if(mode==0)s.week?.get(day) else if(offset==0)s.season else other
        val feed=if(mode==0)Feed.WEEK else if(offset==0)Feed.SEASON else null
        if(feed!=null && feed in s.failedFeeds)FeedNotice(s,setOf(feed))
        val results=all?.filter { !tracked || s.library.book.info(it.id).status in listOf(1,3) }
        Row(Modifier.fillMaxWidth().padding(start=19.dp,end=12.dp,top=10.dp,bottom=4.dp),verticalAlignment=Alignment.CenterVertically){
            Text(if(mode!=0)quarter.label else if(day==dayIndex(today))"今日放送" else "周"+WEEKDAYS[day-1]+"放送",
                fontSize=19.sp,fontWeight=FontWeight.Bold)
            Text("  "+results.orEmpty().size+" 部",fontSize=13.sp,color=Muted,modifier=Modifier.weight(1f))
            TextButton({tracked=!tracked}){
                if(tracked)Icon(Icons.Default.CheckCircle,null,Modifier.size(18.dp),tint=Teal)
                else Box(Modifier.size(16.dp).border(1.4.dp,Muted,CircleShape))
                Text(" 只看追番",color=if(tracked)Teal else Muted)
            }
        }
        when {
            all==null && feed!=null && feed in s.failedFeeds -> Unit
            all==null -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp))
            all.isEmpty()->Notice("暂无放送数据。"){s.refresh++}
            results.isNullOrEmpty()->Notice("没有在看或想看的作品。","看全部"){tracked=false}
            else->key(mode,day,offset,tracked){Grid(s,results)}
        }
    }
}
