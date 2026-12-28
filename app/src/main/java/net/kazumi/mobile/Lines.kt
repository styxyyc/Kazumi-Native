package net.kazumi.mobile

import java.io.IOException
import java.net.InetAddress
import java.net.Proxy
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import okhttp3.*
import org.json.JSONObject
import org.json.JSONException

internal const val officialApi="https://api.bgm.tv/"
internal const val encryptedApi="doh"
internal val community=listOf("agm.lat","chii.sarl")
internal fun customRoot(text:String):String {
    if(text.isBlank())return ""
    val url=publicUrl(text.trim())
    require(url.query==null && url.fragment==null && url.port==443)
    return url.toString().trimEnd('/')+"/"
}

private val lineWorkers=java.util.concurrent.Executors.newFixedThreadPool(14){job->
    Thread(job,"Catalog line").apply {isDaemon=true}
}
internal class LinePool {
    private val failed=ConcurrentHashMap.newKeySet<String>()
    private val rejected=ConcurrentHashMap.newKeySet<Pair<String,String>>()
    private val best=ConcurrentHashMap<String,String>()
    fun reset(){failed.clear();rejected.clear();best.clear()}
    fun order(kind:String,only:Boolean,custom:String,special:Boolean,share:Boolean=true):List<String>{
        val mirrors=buildList {
            if(share){
                if(special)add(mirrorBase)
                community.forEach {add("https://api.$it/")}
            }
        }.sortedBy {it!=best[kind]}
        val primary=if(only)emptyList() else listOf(officialApi,custom,encryptedApi)
            .filter {it.isNotBlank() && it !in failed && (kind to it) !in rejected}
        return (primary+mirrors).distinct()
    }
    fun <T> run(kind:String,only:Boolean,custom:String,special:Boolean,share:Boolean=true,attempt:(String)->T):T {
        val lines=order(kind,only,custom,special,share)
        val queue=java.util.concurrent.ExecutorCompletionService<Pair<String,T>>(lineWorkers)
        val jobs=mutableListOf<java.util.concurrent.Future<Pair<String,T>>>()
        var pending=0
        var last:Exception?=null
        try {
            while(jobs.size<lines.size || pending>0){
                if(pending==0){
                    val line=lines[jobs.size]
                    jobs+=queue.submit(java.util.concurrent.Callable {line to attempt(line)})
                    pending++
                }
                val done=if(jobs.size==lines.size)queue.take() else queue.poll(350,TimeUnit.MILLISECONDS)
                if(done==null){
                    val line=lines[jobs.size]
                    jobs+=queue.submit(java.util.concurrent.Callable {line to attempt(line)})
                    pending++
                    continue
                }
                pending--
                val line=lines[jobs.indexOf(done)]
                try {
                    val result=done.get().second
                    if(line!=officialApi && line!=custom && line!=encryptedApi)best[kind]=line
                    return result
                }catch(failure:java.util.concurrent.ExecutionException){
                    val e=failure.cause ?: throw failure
                    if(e !is IOException && e !is JSONException && e !is IllegalArgumentException)throw e
                    if(line in listOf(officialApi,custom,encryptedApi)){
                        if(e is IOException && e !is CatalogStatus)failed.add(line)
                        else rejected.add(kind to line)
                    }
                    last=e as Exception
                }
            }
        }finally{jobs.forEach {it.cancel(true)}}
        throw IOException("No usable catalog response",last)
    }
}

internal class CatalogStatus(code:Int):IOException("HTTP $code")

// Only resolve the two public Bangumi hosts. HTTPS still validates the original hostname.
internal object EncryptedDns:Dns {
    private val client=OkHttpClient.Builder().proxy(Proxy.NO_PROXY).followRedirects(false)
        .callTimeout(2500,TimeUnit.MILLISECONDS).build()
    private val records=ConcurrentHashMap<String,Pair<Long,List<InetAddress>>>()
    override fun lookup(hostname:String):List<InetAddress> {
        if(hostname !in listOf("api.bgm.tv","lain.bgm.tv"))throw UnknownHostException(hostname)
        val now=System.nanoTime()
        records[hostname]?.let {if(now-it.first in 0L..30_000_000_000L)return it.second}
        try {
            val request=Request.Builder().url("https://dns.alidns.com/resolve?name=$hostname&type=A").build()
            val data=client.newCall(request).execute().use {
                if(!it.isSuccessful)throw IOException()
                JSONObject(it.peekBody(65536).string())
            }
            val addresses=data.getJSONArray("Answer").rows().filter {it.optInt("type")==1}
                .map {it.text("data")}.filter {it.matches(Regex("""(?:\d{1,3}\.){3}\d{1,3}"""))}
                .map {ip->InetAddress.getByAddress(ip.split('.').map {it.toInt().also {n->require(n in 0..255)}.toByte()}.toByteArray())}
            if(addresses.isEmpty())throw UnknownHostException()
            checkRuleAddresses(addresses)
            records[hostname]=now to addresses
            return addresses
        }catch(e:Exception){throw UnknownHostException(hostname).apply {initCause(e)}}
    }
}

internal fun OkHttpClient.encryptedClient()=newBuilder().dns(EncryptedDns)
    .proxy(Proxy.NO_PROXY).connectionPool(ConnectionPool()).cache(null)
    .followRedirects(false).callTimeout(6,TimeUnit.SECONDS).build()

internal val catalogLines=LinePool()
@Volatile internal var customApi=""
