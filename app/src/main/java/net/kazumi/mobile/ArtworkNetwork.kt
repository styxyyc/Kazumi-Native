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

internal fun coverRedirect(from:okhttp3.HttpUrl,to:okhttp3.HttpUrl):Boolean =
    from.host in listOf("api.bgm.tv","api.agm.lat","api.chii.sarl") &&
    to.isHttps && to.port==443 && to.username.isEmpty() && to.password.isEmpty() &&
    to.host=="lain."+from.host.removePrefix("api.") &&
    to.encodedPath.matches(Regex("""/(?:r/\d+(?:x\d+)?/)?pic/cover/[lcms]/[a-zA-Z0-9_/.-]+"""))

class KazumiApp:Application(),ImageLoaderFactory {
    override fun newImageLoader()=ImageLoader.Builder(this)
        .diskCache {
            coil.disk.DiskCache.Builder().directory(cacheDir.resolve("image_cache"))
                .maxSizeBytes(128L*1024*1024).build()
        }
        .callFactory {
            val normal=OkHttpClient.Builder().dns(CatalogDns()).followRedirects(false)
                .dispatcher(okhttp3.Dispatcher().apply {maxRequestsPerHost=8})
                .addInterceptor {chain->
                    val request=chain.request()
                    val response=chain.proceed(request)
                    val location=response.header("Location")?.let {request.url.resolve(it)}
                    if(response.isRedirect && location!=null && coverRedirect(request.url,location)){
                        response.close()
                        chain.proceed(request.newBuilder().url(location).build())
                    }else response
                }
                .connectTimeout(4,TimeUnit.SECONDS).callTimeout(12,TimeUnit.SECONDS).build()
            val encrypted=normal.encryptedClient()
            okhttp3.Call.Factory {request->
                val client=if(request.url.fragment=="encrypted")encrypted else normal
                client.newCall(request).apply {
                    val host=request.url.host
                    if(host=="api.bgm.tv" || host=="lain.bgm.tv")timeout().timeout(2200,TimeUnit.MILLISECONDS)
                    else if(host in listOf("wsrv.nl","images.weserv.nl") || community.any {host=="api.$it" || host=="lain.$it"})
                        timeout().timeout(5,TimeUnit.SECONDS)
                }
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
