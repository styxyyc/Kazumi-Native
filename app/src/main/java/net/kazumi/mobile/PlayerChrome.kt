package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*

private fun Modifier.glass(radius:Int)=clip(RoundedCornerShape(radius.dp)).background(
    Brush.verticalGradient(listOf(Color(0xC635424C),Color(0xCE202833))))
    .border(1.dp,Color.White.copy(.18f),RoundedCornerShape(radius.dp))

@Composable
private fun JumpButton(delta:Int,click:()->Unit){
    val label=(if(delta<0)"快退" else "快进")+kotlin.math.abs(delta)+" 秒"
    Box(Modifier.size(48.dp).clip(CircleShape).clickable(onClick=click).semantics {contentDescription=label},
        contentAlignment=Alignment.Center){
        Canvas(Modifier.size(24.dp).graphicsLayer {scaleX=if(delta<0)-1f else 1f}){
            val d=size.width
            drawArc(Color.White,-58f,329f,false,Offset(d*.08f,d*.1f),Size(d*.84f,d*.84f),
                style=Stroke(1.8.dp.toPx(),cap=StrokeCap.Round))
            drawPath(Path().apply{
                moveTo(d*.45f,-d*.04f)
                lineTo(d*.68f,d*.11f)
                lineTo(d*.44f,d*.23f)
                close()
            },Color.White)
        }
        Text(kotlin.math.abs(delta).toString(),color=Color.White,fontSize=10.sp,fontWeight=FontWeight.Bold)
    }
}

@Composable
private fun RotateButton(full:Boolean,click:()->Unit){
    IconButton(click,Modifier.size(48.dp)){
        Canvas(Modifier.size(21.dp).semantics {contentDescription=if(full)"退出全屏" else "全屏"}){
            val d=size.width
            val a=if(full).32f else .07f
            val b=if(full).07f else .32f
            val w=2.dp.toPx()
            for(side in listOf(0,1))for(edge in listOf(0,1)){
                fun point(x:Float,y:Float)=Offset(if(side==0)x*d else (1-x)*d,if(edge==0)y*d else (1-y)*d)
                drawLine(Color.White,point(a,a),point(a,b),w,StrokeCap.Round)
                drawLine(Color.White,point(a,a),point(b,a),w,StrokeCap.Round)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PlayerChrome(
    full:Boolean,failed:Boolean,title:String,secondary:String,speed:Float,step:Int,
    running:Boolean,time:Long,total:Long,prev:Boolean,next:Boolean,
    back:()->Unit,options:()->Unit,layers:()->Unit,episodes:()->Unit,lock:()->Unit,
    rotate:()->Unit,zoomed:Boolean,toggleZoom:()->Unit,playPause:()->Unit,change:(Int)->Unit,skip:(Int)->Unit,
    drag:(Long)->Unit,finish:()->Unit
){
    val white=Color.White
    Column(Modifier.fillMaxSize().background(Brush.verticalGradient(
        listOf(Color.Black.copy(.50f),Color.Transparent,Color.Transparent,Color.Black.copy(.42f))))
        .then(if(full)Modifier.displayCutoutPadding().padding(horizontal=24.dp,vertical=12.dp) else Modifier.padding(6.dp))){
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
            IconButton(back,Modifier.size(48.dp).glass(24)){
                Icon(Icons.Default.KeyboardArrowDown,if(full)"收起全屏" else "返回详情",tint=white)
            }
            Column(Modifier.padding(horizontal=10.dp).weight(1f)){
                Text(title,color=white,fontSize=if(full)19.sp else 15.sp,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                Text(secondary,color=white.copy(.90f),fontSize=12.sp,lineHeight=16.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
            }
            Row(Modifier.glass(24),verticalAlignment=Alignment.CenterVertically){
                if(full)IconButton(lock,Modifier.size(48.dp)){Icon(Icons.Default.Lock,"锁定",tint=white,modifier=Modifier.size(19.dp))}
                IconButton(episodes,Modifier.size(48.dp)){Icon(Icons.AutoMirrored.Filled.List,"选集",tint=white)}
                IconButton(options,Modifier.size(48.dp)){Icon(Icons.Default.MoreVert,"播放设置",tint=white,modifier=Modifier.rotate(90f))}
            }
        }
        Spacer(Modifier.weight(1f))
        if(!failed){
            Column(Modifier.align(Alignment.CenterHorizontally).widthIn(max=740.dp).fillMaxWidth().glass(if(full)28 else 22)
                .padding(horizontal=if(full)17.dp else 5.dp,vertical=if(full)5.dp else 1.dp)){
                Row(Modifier.fillMaxWidth().height(if(full)48.dp else 38.dp).padding(horizontal=8.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(stamp(time),color=white,fontSize=11.sp,fontFamily=FontFamily.Monospace)
                    Slider(value=time.coerceIn(0,total.coerceAtLeast(1)).toFloat(),onValueChange={drag(it.toLong())},
                        modifier=Modifier.weight(1f).padding(horizontal=8.dp).semantics {contentDescription="播放进度"},
                        valueRange=0f..total.coerceAtLeast(1L).toFloat(),enabled=total>0,
                        onValueChangeFinished=finish,
                        thumb={Box(Modifier.size(26.dp,13.dp).background(Color.White,CircleShape))},
                        track={ProgressRail(if(total>0)time.toFloat()/total else 0f,Modifier.fillMaxWidth(),white,white.copy(.34f))})
                    Text(if(total>0)"−"+stamp(total-time) else "--:--",color=white,fontSize=11.sp,fontFamily=FontFamily.Monospace)
                }
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.SpaceBetween){
                    Box(Modifier.size(48.dp).clickable(onClick=options),contentAlignment=Alignment.Center){
                        Text(speed.toString().removeSuffix(".0")+"×",color=white,fontSize=14.sp,fontWeight=FontWeight.SemiBold)
                    }
                    Box(Modifier.size(48.dp).clip(CircleShape).clickable(onClick=layers)
                        .semantics {contentDescription="音轨字幕"},contentAlignment=Alignment.Center){
                        Text("字",Modifier.border(1.5.dp,white,RoundedCornerShape(4.dp)).padding(horizontal=4.dp),
                            color=white,fontWeight=FontWeight.Bold,fontSize=13.sp,lineHeight=19.sp)
                    }
                    if(full)Spacer(Modifier.weight(1f))
                    if(full)IconButton({change(-1)},enabled=prev){
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft,"上一集",tint=if(prev)white else Color.Gray)
                    }
                    JumpButton(-step){skip(-step)}
                    IconButton(playPause,Modifier.size(48.dp)){
                        if(running) Canvas(Modifier.size(22.dp).semantics{contentDescription="暂停"}){
                            for(x in listOf(.14f,.6f))drawRoundRect(white,Offset(size.width*x,0f),
                                Size(size.width*.26f,size.height),CornerRadius(3f,3f))
                        } else Icon(Icons.Default.PlayArrow,"播放",tint=white,modifier=Modifier.size(34.dp))
                    }
                    JumpButton(step){skip(step)}
                    if(full) IconButton({change(1)},enabled=next){
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,"下一集",tint=if(next)white else Color.Gray)
                    }
                    if(full)Spacer(Modifier.weight(1f))
                    IconButton(toggleZoom,Modifier.size(48.dp)){
                        Canvas(Modifier.size(23.dp).semantics {contentDescription=if(zoomed)"适应画面" else "铺满画面"}){
                            val w=size.width
                            drawRoundRect(Color.White,Offset(w*.04f,w*.16f),Size(w*.92f,w*.68f),
                                CornerRadius(w*.09f),style=Stroke(1.6.dp.toPx()))
                            if(zoomed)drawRect(Color.White,Offset(w*.16f,w*.29f),Size(w*.68f,w*.42f))
                            else drawRect(Color.White,Offset(w*.32f,w*.29f),Size(w*.36f,w*.42f))
                        }
                    }
                    RotateButton(full,rotate)
                }
            }
        }
    }
}
