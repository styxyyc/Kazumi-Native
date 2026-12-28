package net.kazumi.mobile

import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.util.Util
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.cache.*
import androidx.media3.exoplayer.hls.HlsDataSourceFactory
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal object VideoCache {
    private var store:SimpleCache?=null

    @Synchronized private fun store(context:Context):SimpleCache {
        return store ?: SimpleCache(context.cacheDir.resolve("video_segments"),
            LeastRecentlyUsedCacheEvictor(256L*1024*1024),StandaloneDatabaseProvider(context))
            .also {store=it}
    }

    suspend fun source(context:Context,item:MediaItem):MediaSource?=withContext(Dispatchers.IO) {
        val uri=item.localConfiguration?.uri ?: return@withContext null
        if(uri.scheme!="https")return@withContext null
        val app=context.applicationContext
        val upstream=DefaultDataSource.Factory(app)
        val cached=CacheDataSource.Factory().setCache(store(app))
            .setUpstreamDataSourceFactory(upstream)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        when(Util.inferContentType(uri)){
            C.CONTENT_TYPE_HLS -> HlsMediaSource.Factory(HlsDataSourceFactory {type->
                if(type==C.DATA_TYPE_MEDIA)cached.createDataSource() else upstream.createDataSource()
            }).createMediaSource(item)
            C.CONTENT_TYPE_OTHER -> ProgressiveMediaSource.Factory(cached).createMediaSource(item)
            else -> null
        }
    }
}
