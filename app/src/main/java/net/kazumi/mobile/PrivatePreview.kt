package net.kazumi.mobile

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

internal val LocalLibrary=staticCompositionLocalOf<Library?>{null}
private val frames=object:LruCache<String,Bitmap>(10*1024*1024){
    override fun sizeOf(key:String,value:Bitmap)=value.allocationByteCount
}
private val frameDecoders=Semaphore(2)

// Read at most one frame per local media URI. Never request a remote stream for a thumbnail.
@Composable
internal fun PrivatePreview(show:Show){
    val context=LocalContext.current.applicationContext
    val library=LocalLibrary.current ?:return
    val file=remember(show.id,library.revision){
        val ep=library.latest(show.id)?.episode
        (listOfNotNull(ep)+library.bound(show.id)).asSequence().distinct()
            .flatMap { library.all(show.id,it) }
            .firstOrNull { it.uri.startsWith("file:") || it.uri.startsWith("content:") }?.uri
    } ?:return
    key(file){
        var bitmap by remember(file){mutableStateOf(frames.get(file))}
        LaunchedEffect(file){
            if(bitmap!=null)return@LaunchedEffect
            bitmap=withContext(Dispatchers.IO){
                frameDecoders.withPermit {
                    frames.get(file) ?: runCatching {
                        MediaMetadataRetriever().use { r ->
                            r.setDataSource(context,Uri.parse(file))
                            val duration=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?:0L
                            val at=minOf(12000000L,duration*200L)
                            r.getScaledFrameAtTime(at,MediaMetadataRetriever.OPTION_CLOSEST_SYNC,720,480)
                                ?.also {frames.put(file,it)}
                        }
                    }.getOrNull()
                }
            }
        }
        bitmap?.let {Image(it.asImageBitmap(),null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)}
    }
}
