package net.kazumi.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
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
    LaunchedEffect(s.refresh){
        if(s.week==null || s.refresh>0){
            s.dayError=false
            launch{
                try{
                    val days=s.catalog.week()
                    s.week=days
                    s.today=days[dayIndex(LocalDate.now())]
                }catch(e:CancellationException){throw e}
                catch(_:Exception){s.dayError=true}
            }
        }
        if(s.popular==null || s.refresh>0)launch{
            try{s.popular=s.catalog.page(SearchSpec("",sort="heat")).works}
            catch(e:CancellationException){throw e}
            catch(_:Exception){s.popular=s.week?.values?.flatten()?.distinctBy {it.id}?.sortedByDescending{it.votes}?.take(18)}
        }
        if(s.season==null || s.refresh>0)launch{
            try{s.season=s.catalog.seasonal(Quarter.from())}
            catch(e:CancellationException){throw e}
            catch(_:Exception){s.season=emptyList()}
        }
        if(s.ranked==null || s.refresh>0)launch{
            try{s.ranked=s.catalog.ranked()}
            catch(e:CancellationException){throw e}
            catch(_:Exception){}
        }
    }
}

@Composable
internal fun Schedule(s:Session){
    var mode by rememberSaveable {mutableIntStateOf(0)}
    val today=LocalDate.now()
    var day by rememberSaveable {mutableIntStateOf(dayIndex(today))}
    var tracked by rememberSaveable {mutableStateOf(false)}
    var offset by rememberSaveable {mutableIntStateOf(0)}
    val quarter=Quarter.from(today).move(offset)
    var other by remember(quarter){mutableStateOf<List<Show>?>(null)}
    LaunchedEffect(mode,offset,s.refresh){
        if(mode==1 && offset!=0){
            try {other=s.catalog.seasonal(quarter)}
            catch(e:CancellationException){throw e}
            catch(_:Exception){other=emptyList()}
        }
    }
    Column {
        Heading("时间表"){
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
        val results=all?.filter { !tracked || s.library.book.info(it.id).status in listOf(1,3) }
        when {
            all==null && mode==0 && s.dayError->Notice("暂时无法刷新时间表。"){s.refresh++}
            all==null -> LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp))
            all.isEmpty()->Notice("暂无放送数据。"){s.refresh++}
            results.isNullOrEmpty()->Notice("没有在看或想看的作品。","看全部"){tracked=false}
            else->key(mode,day,offset,tracked){Grid(s,results)}
        }
    }
}
