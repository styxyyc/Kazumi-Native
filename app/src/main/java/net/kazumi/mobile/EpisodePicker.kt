package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*

@Composable
internal fun EpisodePicker(
    s:Session,show:Show,n:Int,count:Int,directory:Map<Int,Episode>,close:()->Unit
) {
    var query by remember {mutableStateOf("")}
    val episodes=remember(query,directory,count){
        val term=query.trim()
        val number=term.toIntOrNull()
        (1..count).filter {if(number!=null)it==number else term.isEmpty() || directory[it]?.title?.contains(term,true)==true}
    }
    MediaSheet(onDismissRequest=close,title={Text("选集")},dismissButton={TextButton(close){Text("完成")}},
        confirmButton={},text={
            Column(Modifier.fillMaxWidth()){
                OutlinedTextField(query,{query=it.take(100)},singleLine=true,modifier=Modifier.fillMaxWidth(),
                    shape=RoundedCornerShape(18.dp),placeholder={Text("集号或标题")},
                    leadingIcon={Icon(Icons.Default.Search,null)},
                    trailingIcon={if(query.isNotEmpty())IconButton({query=""}){Icon(Icons.Default.Close,"清除")}})
                Spacer(Modifier.height(10.dp))
                if(episodes.isEmpty())Text("没有对应的集号或标题",Modifier.padding(16.dp),color=Muted)
                else key(query) {
                    val state=rememberLazyListState(if(query.isBlank())(n-3).coerceAtLeast(0) else 0)
                    LazyColumn(Modifier.fillMaxWidth().heightIn(max=470.dp),state=state){
                        items(episodes,key={it}){ep->
                            val available=remember(ep){s.library.source(show.id,ep)!=null}
                            val mark=s.library.mark(show.id,ep)
                            val selected=ep==n
                            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
                                .background(if(selected)Teal.copy(.12f) else androidx.compose.ui.graphics.Color.Transparent)
                                .clickable {close();if(!selected)s.play(ep)}.padding(horizontal=12.dp,vertical=10.dp),
                                verticalAlignment=Alignment.CenterVertically){
                                Column(Modifier.weight(1f)){
                                    val label=directory[ep]?.title.orEmpty()
                                    Text("第 $ep 集  "+label,maxLines=1,overflow=TextOverflow.Ellipsis,
                                        color=if(selected)Teal else Ink,fontWeight=FontWeight.SemiBold)
                                    val status=when {mark?.completed==true->"已看完";mark==null->"未观看";else->stamp(mark.time)}
                                    Text((if(selected)"正在观看 · " else "")+(if(available)"" else "未配源 · ")+status,
                                        fontSize=13.sp,color=Muted,lineHeight=20.sp)
                                    if(mark!=null)ProgressRail(mark.fraction,Modifier.fillMaxWidth().padding(top=5.dp))
                                }
                                if(selected)Icon(Icons.Default.PlayArrow,"当前集",Modifier.padding(start=10.dp),tint=Teal)
                            }
                        }
                    }
                }
            }
        })
}

@Composable
internal fun SpeedControl(speed:Float,choose:(Float)->Unit){
    val options=listOf(.75f,1f,1.25f,1.5f,2f)
    Column(Modifier.padding(top=5.dp,bottom=9.dp)){
        Text("默认倍速",fontWeight=FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Segments(options.map {it.toString().removeSuffix(".0")+"×"},options.indexOf(speed)){choose(options[it])}
        Text("长按画面临时加速至 3×",color=Muted,fontSize=13.sp,modifier=Modifier.padding(top=6.dp))
    }
}
