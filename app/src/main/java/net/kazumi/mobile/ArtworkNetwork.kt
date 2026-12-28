package net.kazumi.mobile

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import okhttp3.Dns
import okhttp3.OkHttpClient
import java.net.Inet4Address
import java.util.concurrent.TimeUnit

internal class CatalogDns(private val system:Dns=Dns.SYSTEM):Dns {
    override fun lookup(hostname:String)=system.lookup(hostname).let { addresses ->
        if(hostname=="api.bgm.tv" || hostname=="lain.bgm.tv")
            addresses.sortedByDescending { it is Inet4Address }
        else addresses
    }
}

class KazumiApp:Application(),ImageLoaderFactory {
    override fun newImageLoader()=ImageLoader.Builder(this)
        .diskCache {
            coil.disk.DiskCache.Builder().directory(cacheDir.resolve("image_cache"))
                .maxSizeBytes(128L*1024*1024).build()
        }
        .callFactory {
            val normal=OkHttpClient.Builder().dns(CatalogDns()).followRedirects(false)
                .addInterceptor {chain->
                    val request=chain.request()
                    val response=chain.proceed(request)
                    val location=response.header("Location")?.let {request.url.resolve(it)}
                    if(response.isRedirect && location!=null && location.isHttps &&
                        location.username.isEmpty() && location.password.isEmpty() && location.port==443 &&
                        request.url.host.startsWith("api.") && location.host=="lain."+request.url.host.removePrefix("api.") &&
                        location.encodedPath.startsWith("/pic/cover/")){
                        response.close()
                        chain.proceed(request.newBuilder().url(location).build())
                    }else response
                }
                .connectTimeout(4,TimeUnit.SECONDS).callTimeout(12,TimeUnit.SECONDS).build()
            val encrypted=normal.encryptedClient()
            okhttp3.Call.Factory {request->
                val client=if(request.url.fragment=="encrypted")encrypted else normal
                client.newCall(request)
            }
        }
        .build()
}

private val cover=Regex("^https://lain[.]bgm[.]tv/(?:r/[0-9]+/)?pic/cover/[lcms]/(.+)$")
internal fun posters(image:String,wide:Boolean):List<String> {
    val file=cover.matchEntire(image)?.groupValues?.get(1) ?: return listOf(image)
    val root="https://lain.bgm.tv/"
    val preferred=if(wide)"r/600/pic/cover/l/" else "r/400/pic/cover/l/"
    return listOf(root+preferred+file,image,root+"pic/cover/m/"+file).distinct()
}
