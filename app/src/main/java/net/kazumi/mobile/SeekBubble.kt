package net.kazumi.mobile

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.*
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged

// Limit a full-width swipe on long episodes. The seek bar still covers the entire video.
internal fun scrubPosition(start:Long,duration:Long,dx:Float,width:Int):Long {
    if(duration<=0 || width<=0 || !dx.isFinite())return start.coerceIn(0L,duration.coerceAtLeast(0L))
    val offset=(dx/width).coerceIn(-1f,1f)*minOf(duration,180_000L)
    return (start+offset.toLong()).coerceIn(0L,duration)
}

@Composable
internal fun SeekBubble(source:Source,start:Long,target:Long,total:Long,full:Boolean,modifier:Modifier){
    val context=LocalContext.current.applicationContext
    val position by rememberUpdatedState(target)
    var frame by remember(source.uri){mutableStateOf<Bitmap?>(null)}
    // Use only local read permissions already granted to this item. No extra media requests.
    LaunchedEffect(source.uri) {
        if(!source.uri.startsWith("content:") && !source.uri.startsWith("file:"))return@LaunchedEffect
        withContext(Dispatchers.IO){
            try {
                MediaMetadataRetriever().use { reader ->
                    reader.setDataSource(context,Uri.parse(source.uri))
                    snapshotFlow { position/500L }.distinctUntilChanged().conflate().collect { halfSecond->
                        val at=halfSecond*500000L
                        val bitmap=reader.getScaledFrameAtTime(at,MediaMetadataRetriever.OPTION_CLOSEST_SYNC,400,225)
                        if(bitmap!=null)withContext(Dispatchers.Main.immediate){frame=bitmap}
                        delay(110)
                    }
                }
            } catch (e:CancellationException){throw e}
            catch (_:Exception){ /* The timestamp remains usable with non-seekable files. */ }
        }
    }
    val shape=RoundedCornerShape(18.dp)
    Column(modifier.clip(shape).background(Color(0xD0141920)).border(1.dp,Color.White.copy(.19f),shape)
        .padding(9.dp),horizontalAlignment=Alignment.CenterHorizontally) {
        frame?.let {image->
            Image(image.asImageBitmap(),null,Modifier.width(if(full)190.dp else 132.dp)
                .aspectRatio(16f/9f).clip(RoundedCornerShape(11.dp)),contentScale=ContentScale.Fit)
            Spacer(Modifier.height(6.dp))
        }
        Text(stamp(target)+" / "+stamp(total),color=Color.White,fontFamily=FontFamily.Monospace,
            fontWeight=FontWeight.SemiBold,fontSize=14.sp,lineHeight=18.sp)
        Text((if(target>=start)"+" else "−")+stamp(kotlin.math.abs(target-start)),color=Color(0xFF9BE6EA),
            fontFamily=FontFamily.Monospace,fontSize=12.sp,lineHeight=17.sp)
    }
}

@Composable
internal fun SpeedBubble(modifier:Modifier) {
    Text("3×  加速中",modifier.statusBarsPadding().padding(top=10.dp)
        .background(Color(0xBD141C21),CircleShape).border(1.dp,Color.White.copy(.17f),CircleShape)
        .padding(horizontal=14.dp,vertical=6.dp),color=Color.White,fontSize=14.sp,fontWeight=FontWeight.SemiBold)
}
