package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*

private val accent = Color(0xFF9BE6EA)
private val dim = Color(0xFFB0BAC3)
private val tint = Color.White.copy(.095f)

@Composable
internal fun PlayerQueue(
    modifier: Modifier, s: Session, show: Show, n: Int, count: Int, episode: Episode?,
    source: Source, position: Long, duration: Long, backup: Boolean,
    choose: () -> Unit, tracks: () -> Unit, diagnostic: () -> Unit
) {
    val title = listOf("第 $n 集", episode?.title.orEmpty()).filter { it.isNotEmpty() }.joinToString("   ")
    val heading = Brush.verticalGradient(listOf(Color(0xFF1D2A32),Color(0xFF101317),Color(0xFF101317)))
    Column(modifier.background(heading).verticalScroll(rememberScrollState()).padding(top=20.dp,bottom=30.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal=18.dp).clip(RoundedCornerShape(13.dp))
            .clickable(onClickLabel="返回详情") { s.playing=false },verticalAlignment=Alignment.CenterVertically) {
            Artwork(show,Modifier.width(55.dp).aspectRatio(.7f).clip(RoundedCornerShape(11.dp)))
            Column(Modifier.weight(1f).padding(horizontal=14.dp)) {
                Text(show.title,color=Color.White,fontWeight=FontWeight.Bold,fontSize=21.sp,lineHeight=27.sp,
                    maxLines=2,overflow=TextOverflow.Ellipsis)
                Spacer(Modifier.height(5.dp))
                Text(title,color=Color.White.copy(.8f),fontSize=14.sp,lineHeight=20.sp,
                    maxLines=2,overflow=TextOverflow.Ellipsis)
            }
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,null,tint=dim)
        }
        Row(Modifier.padding(horizontal=18.dp,vertical=18.dp).fillMaxWidth(),
            horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically) {
            val previous = n > 1
            val next = n < count
            IconButton({s.play(n-1)},Modifier.background(tint,CircleShape),enabled=previous) {
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft,"上一集",tint=if(previous)Color.White else dim.copy(.45f))
            }
            Button({s.play(n+1)},Modifier.weight(1f).heightIn(min=48.dp),enabled=next,
                contentPadding=PaddingValues(horizontal=10.dp),
                colors=ButtonDefaults.buttonColors(containerColor=Color.White,contentColor=NightInk,
                    disabledContentColor=dim,disabledContainerColor=tint)) {
                if(next)Icon(Icons.Default.PlayArrow,null,Modifier.size(21.dp))
                Text(if(next)"下一集" else "已是最后一集",fontWeight=FontWeight.Bold,fontSize=15.sp,maxLines=1)
            }
            TextButton(tracks,Modifier.heightIn(min=48.dp).background(tint,CircleShape),
                contentPadding=PaddingValues(horizontal=16.dp)) {
                Text("音轨与字幕",fontWeight=FontWeight.SemiBold,color=Color.White)
            }
        }
        Row(Modifier.padding(horizontal=18.dp).fillMaxWidth().heightIn(min=48.dp)
            .clickable(onClick=choose),verticalAlignment=Alignment.CenterVertically) {
            Text("选集",color=Color.White,fontWeight=FontWeight.Bold,fontSize=19.sp)
            Text("   $n / $count",color=dim,fontSize=14.sp,modifier=Modifier.weight(1f))
            Icon(Icons.AutoMirrored.Filled.List,null,Modifier.size(20.dp),tint=accent)
            Text(" 全部剧集",color=accent,fontSize=14.sp,fontWeight=FontWeight.Medium)
        }
        LazyRow(state=rememberLazyListState((n-3).coerceAtLeast(0)),horizontalArrangement=Arrangement.spacedBy(9.dp),
            contentPadding=PaddingValues(horizontal=18.dp,vertical=5.dp)) {
            items(count) { i ->
                val ep=i+1
                val selected=n==ep
                val mark=remember(ep,n){s.library.mark(show.id,ep)}
                val available=remember(ep,n){selected || s.library.source(show.id,ep)!=null}
                val fraction=if(selected && duration>0) position.toFloat()/duration else mark?.fraction ?: 0f
                val color=when {selected->NightInk; available->Color.White; else->dim}
                val shape=RoundedCornerShape(15.dp)
                Box(Modifier.size(54.dp).clip(shape).background(if(selected)accent else tint)
                    .semantics { this.selected=selected
                        stateDescription=if(!available)"未配源" else if(fraction>=1f)"已看完" else "进度 "+(fraction*100).toInt()+"%" }
                    .clickable { if(!selected) s.play(ep) },contentAlignment=Alignment.Center) {
                    Text(ep.toString(),color=color,fontSize=16.sp,fontWeight=FontWeight.SemiBold)
                    if(fraction>0f)ProgressRail(fraction,Modifier.align(Alignment.BottomCenter).padding(bottom=6.dp)
                        .width(34.dp).height(3.dp),if(selected)Color(0xFF007487) else accent,color.copy(.17f))
                }
            }
        }
        Column(Modifier.padding(horizontal=18.dp)) {
            Spacer(Modifier.height(19.dp))
            HorizontalDivider(color=tint)
            Row(Modifier.fillMaxWidth().heightIn(min=55.dp),verticalAlignment=Alignment.CenterVertically){
                Column(Modifier.weight(1f).clickable { s.edit(n) }.padding(vertical=11.dp)) {
                    Text(if(backup)"已切至备选来源" else "当前来源",fontSize=12.sp,color=dim,lineHeight=18.sp)
                    Text(source.name,fontSize=14.sp,color=Color.White,lineHeight=21.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
                TextButton({s.edit(n)}){Text("换源",color=accent)}
                IconButton(diagnostic){Icon(Icons.Default.Info,"播放诊断",tint=dim,modifier=Modifier.size(20.dp))}
            }
            val summary=episode?.description?.trim().orEmpty()
            if(summary.isNotEmpty()){
                var expanded by remember {mutableStateOf(false)}
                HorizontalDivider(color=tint)
                Spacer(Modifier.height(14.dp))
                Text("本集简介",color=Color.White,fontWeight=FontWeight.SemiBold)
                Text(summary,Modifier.padding(top=8.dp).clickable {expanded=!expanded},color=dim,
                    fontSize=14.sp,lineHeight=22.sp,maxLines=if(expanded)Int.MAX_VALUE else 4,overflow=TextOverflow.Ellipsis)
            }
        }
    }
}
