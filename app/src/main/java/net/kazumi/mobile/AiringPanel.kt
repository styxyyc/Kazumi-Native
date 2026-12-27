package net.kazumi.mobile

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.LifecycleResumeEffect
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.util.Locale

@Composable
private fun NumberWheel(label:String,count:Int,value:Int,change:(Int)->Unit) {
    val wheel=rememberLazyListState(initialFirstVisibleItemIndex=value)
    val scope=rememberCoroutineScope()
    val height=42.dp
    val currentChange by rememberUpdatedState(change)
    LaunchedEffect(wheel) {
        snapshotFlow { if(wheel.isScrollInProgress)null else wheel.firstVisibleItemIndex }
            .collect { n-> if(n!=null)currentChange(n) }
    }
    LazyColumn(Modifier.width(90.dp).height(height*3).semantics {
        contentDescription=label
        stateDescription=value.toString()
        setProgress { to->
            scope.launch {wheel.scrollToItem(to.toInt().coerceIn(0,count-1))}
            true
        }
        progressBarRangeInfo=ProgressBarRangeInfo(value.toFloat(),0f..(count-1).toFloat(),count-2)
    },state=wheel,flingBehavior=rememberSnapFlingBehavior(wheel),
        contentPadding=PaddingValues(vertical=height),horizontalAlignment=Alignment.CenterHorizontally) {
        items(count) { number->
            val selected=number==value
            Box(Modifier.fillMaxWidth().height(height).clickable {
                scope.launch {wheel.animateScrollToItem(number)}
            },contentAlignment=Alignment.Center){
                Text(String.format(Locale.ROOT,"%02d",number),fontSize=if(selected)25.sp else 20.sp,
                    color=if(selected)Ink else Muted.copy(.75f),fontWeight=if(selected)FontWeight.Bold else FontWeight.Normal)
            }
        }
    }
}

@Composable
internal fun EditAiring(s:Session,show:Show,close:()->Unit) {
    val book=s.library.reminders
    val context=LocalContext.current
    val prior=remember(show.id) {book.find(show.id)}
    val suggested=s.week?.entries?.firstOrNull { day->day.value.any {it.id==show.id} }?.key
    var day by rememberSaveable(show.id){mutableIntStateOf(prior?.day ?: suggested ?: dayIndex(LocalDate.now()))}
    var hour by rememberSaveable(show.id){mutableIntStateOf(prior?.hour ?: 20)}
    var minute by rememberSaveable(show.id){mutableIntStateOf(prior?.minute ?: 0)}
    val item=Airing(show,day,hour,minute)
    var error by rememberSaveable {mutableStateOf("")}
    var settings by rememberSaveable {mutableStateOf(false)}
    var busy by remember {mutableStateOf(false)}
    LifecycleResumeEffect(book) {
        if(settings && book.enabled()){settings=false;error=""}
        onPauseOrDispose {}
    }
    fun save() {
        busy=false
        if(!book.enabled()){
            settings=true
            error="通知未开启，未保存这次更改。可以在系统设置中开启后重试。"
            return
        }
        runCatching {book.save(item)}.onSuccess {
            android.widget.Toast.makeText(context,"已设为"+item.label,android.widget.Toast.LENGTH_SHORT).show()
            close()
        }.onFailure {error="暂时无法安排提醒，请稍后重试。"}
    }
    val permission=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()){save()}
    MediaSheet(onDismissRequest=close,title={Text("放送提醒")},busy=busy,
        dismissButton={TextButton(close,enabled=!busy){Text("取消")}},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(15.dp)) {
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Mist).padding(12.dp),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(14.dp)){
                Artwork(show,Modifier.width(51.dp).aspectRatio(.72f).clip(RoundedCornerShape(11.dp)))
                Column(Modifier.weight(1f)){
                    Text(show.title,fontSize=17.sp,fontWeight=FontWeight.Bold,maxLines=2,overflow=TextOverflow.Ellipsis)
                    Text(item.label,color=Teal,fontSize=15.sp,fontWeight=FontWeight.SemiBold)
                }
                Icon(Icons.Default.Notifications,null,tint=Teal)
            }
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween) {
                for(i in 1..7) {
                    val active=day==i
                    Box(Modifier.weight(1f).heightIn(min=48.dp).clip(CircleShape)
                        .semantics { selected=active;contentDescription="周"+WEEKDAYS[i-1] }
                        .clickable {day=i},contentAlignment=Alignment.Center){
                        Box(Modifier.size(40.dp).background(if(active)Teal else Mist,CircleShape),contentAlignment=Alignment.Center) {
                            Text(WEEKDAYS[i-1].toString(),color=if(active)OnAccent else Ink,fontWeight=FontWeight.SemiBold)
                        }
                    }
                }
            }
            Box(Modifier.fillMaxWidth(),contentAlignment=Alignment.Center) {
                Box(Modifier.fillMaxWidth().height(42.dp).background(Mist,RoundedCornerShape(13.dp)))
                Row(verticalAlignment=Alignment.CenterVertically) {
                    NumberWheel("小时",24,hour){hour=it}
                    Text(":",fontSize=23.sp,fontWeight=FontWeight.Bold)
                    NumberWheel("分钟",60,minute){minute=it}
                }
            }
            Text("按手机当地时间每周提醒，不检查剧集是否已上线。省电模式下通知可能稍晚到达。",
                color=Muted,fontSize=13.sp,lineHeight=19.sp)
            if(error.isNotBlank()) Text(error,color=MaterialTheme.colorScheme.error,fontSize=14.sp)
            if(settings)TextButton({
                runCatching{context.startActivity(book.settings())}.onFailure{error="请在系统设置中允许 Kazumi 发送通知。"}
            }){Text("打开通知设置")}
        }
    },confirmButton={
        Row(Modifier.fillMaxWidth().padding(vertical=9.dp),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(12.dp)) {
            if(prior!=null)TextButton({book.remove(show.id);close()},enabled=!busy){
                Text("关闭提醒",color=MaterialTheme.colorScheme.error)
            }
            Button({
                if(context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)==PackageManager.PERMISSION_GRANTED)save()
                else {busy=true;permission.launch(Manifest.permission.POST_NOTIFICATIONS)}
            },Modifier.weight(1f).heightIn(min=49.dp),enabled=!busy){
                Text(if(prior==null)"开启提醒" else "保存提醒",fontWeight=FontWeight.SemiBold)
            }
        }
    })
}

@Composable
internal fun AiringList(s:Session,close:()->Unit) {
    val book=s.library.reminders
    var edit by remember {mutableStateOf<Show?>(null)}
    val work=edit
    if(work!=null){EditAiring(s,work){edit=null};return}
    val list=remember {book.all().sortedBy {it.next()}}
    MediaSheet(onDismissRequest=close,title={Text("放送提醒")},dismissButton={TextButton(close){Text("完成")}},
        confirmButton={},text={
            LazyColumn(Modifier.fillMaxWidth(),contentPadding=PaddingValues(bottom=16.dp),
                verticalArrangement=Arrangement.spacedBy(10.dp)) {
                if(list.isEmpty())item {
                    Column(Modifier.fillMaxWidth().padding(vertical=28.dp),horizontalAlignment=Alignment.CenterHorizontally){
                        Icon(Icons.Default.Notifications,null,Modifier.size(46.dp),tint=Teal)
                        Text("还没有提醒",fontWeight=FontWeight.SemiBold,modifier=Modifier.padding(vertical=9.dp))
                        Text("在作品详情右上角的「更多操作」中添加",color=Muted,fontSize=14.sp)
                    }
                } else if(!book.enabled())item {
                    Text("系统通知已关闭。点选作品可重新开启。",color=Muted)
                }
                items(list,key={it.show.id}) { item->
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(Mist)
                        .clickable{edit=item.show}.padding(12.dp),verticalAlignment=Alignment.CenterVertically,
                        horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                        Artwork(item.show,Modifier.width(42.dp).aspectRatio(.72f).clip(RoundedCornerShape(9.dp)))
                        Column(Modifier.weight(1f)){
                            Text(item.show.title,maxLines=2,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.SemiBold)
                            Text(item.label,color=Teal,fontSize=14.sp)
                        }
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,null,tint=Muted)
                    }
                }
            }
        })
}
