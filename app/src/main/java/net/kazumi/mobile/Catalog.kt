package net.kazumi.mobile

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.Cache
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

class Catalog(context: Context) {
    internal val snapshots=DiscoveryCache(context.cacheDir.resolve("discovery"))
    val selection = context.assets.open("selection.json").bufferedReader().use { JSONArray(it.readText()).shows(publicApi=true) }
    private val preferences=context.getSharedPreferences("network",Context.MODE_PRIVATE)
    var proxy=preferences.getString("api","").orEmpty()
        private set
    private val route=catalogRoute
    val mirrorOnly get()=route.only
    fun setMirrorOnly(enabled:Boolean) {
        route.only=enabled
        artworkRoute.only=enabled
        preferences.edit().putBoolean("mirrorOnly",enabled).apply()
    }
    fun updateProxy(address:String) {
        val value=address.trim()
        val configured=if(value.isBlank()) null else {
            val url=("http://"+value).toHttpUrl()
            require(value.matches(Regex("[A-Za-z0-9.-]+:[0-9]+")) && url.port>0)
            java.net.Proxy(java.net.Proxy.Type.HTTP,java.net.InetSocketAddress.createUnresolved(url.host,url.port))
        }
        http=direct.newBuilder().proxy(configured).build()
        if(proxy!=value)catalogLines.reset()
        proxy=value
        preferences.edit().putString("api",value).apply()
    }
    private val direct = OkHttpClient.Builder().dns(CatalogDns()).followRedirects(false).cache(Cache(context.cacheDir.resolve("catalog"), 16L*1024*1024))
        .connectTimeout(4,TimeUnit.SECONDS).readTimeout(15,TimeUnit.SECONDS).callTimeout(16,TimeUnit.SECONDS).build()
    @Volatile private var http=direct
    init {
        customApi=preferences.getString("customRoot","").orEmpty()
        customArtwork=preferences.getString("customArtwork","").orEmpty()
        val enabled=preferences.getBoolean("mirrorOnly",false)
        route.only=enabled
        artworkRoute.only=enabled
        runCatching {updateProxy(proxy)}
    }
    private val fast by lazy {direct.newBuilder().callTimeout(6,TimeUnit.SECONDS).build()}
    private val secure by lazy {direct.encryptedClient()}
    @Volatile var custom=preferences.getString("customRoot","").orEmpty()
        private set
    @Volatile var shareSearch=preferences.getBoolean("shareSearch",false)
        private set
    fun configureLines(address:String,images:String,share:Boolean) {
        val api=customRoot(address)
        val art=customRoot(images)
        custom=api
        customApi=api
        customArtwork=art
        shareSearch=share
        preferences.edit().putString("customRoot",api).putString("customArtwork",art)
            .putBoolean("shareSearch",share).apply()
        catalogLines.reset()
        resetArtworkLines()
    }

    private fun fetch(line:String,path:String,payload:JSONObject?=null,refresh:Boolean=false):String {
        val root=if(line==encryptedApi)officialApi else line
        val request=Request.Builder().url(root+path)
            .header("User-Agent","Kazumi-Android/0.4 (https://github.com/styxyyc/Kazumi-Native)")
        if(refresh)request.cacheControl(okhttp3.CacheControl.FORCE_NETWORK)
        payload?.let {request.post(it.toString().toRequestBody("application/json".toMediaType()))}
        val client=when {
            line==encryptedApi -> secure
            proxy.isEmpty() && (line==officialApi || line==custom) -> fast
            else -> http
        }
        return client.newCall(request.build()).execute().use {
            if(!it.isSuccessful)throw CatalogStatus(it.code)
            val source=it.body?.source() ?: throw IOException()
            if(source.request(8L*1024*1024+1))throw IOException("Catalog response too large")
            source.readUtf8()
        }
    }

    private fun <T> via(kind:String,special:Boolean=true,share:Boolean=true,attempt:(String)->T)=
        catalogLines.run(kind,mirrorOnly,custom,special,share,attempt)

    suspend fun week()=withContext(Dispatchers.IO){
        via("week"){line->
            if(line==mirrorBase)mirrorDays(fetch(line,"p1/calendar",refresh=true),true)
            else JSONArray(fetch(line,"calendar",refresh=true)).rows().associate {day->
                day.getJSONObject("weekday").getInt("id") to day.getJSONArray("items").shows(publicApi=true)
                    .sortedByDescending {it.votes}
            }.also {require(it.keys==(1..7).toSet() && it.values.any {row->row.isNotEmpty()})}
        }
    }

    suspend fun search(word:String)=page(SearchSpec(word)).works

    internal suspend fun page(spec:SearchSpec,offset:Int=0)=withContext(Dispatchers.IO){
        require(offset in 0..10000)
        via("search",special=false,share=shareSearch){line->
            val data=try {
                JSONObject(fetch(line,"v0/search/subjects?offset=$offset&limit=24",spec.body()))
            }catch(e:CatalogStatus){
                if(spec.word.isBlank() || spec.word in listOf(".","..") || spec.tag.isNotEmpty() || spec.year!=null || spec.sort!="match")throw e
                val url=officialApi.toHttpUrl().newBuilder().addPathSegments("search/subject")
                    .addPathSegment(spec.word).addQueryParameter("type","2").addQueryParameter("responseGroup","large")
                    .addQueryParameter("start",offset.toString()).addQueryParameter("max_results","24").build()
                val legacy=JSONObject(fetch(line,url.toString().removePrefix(officialApi)))
                JSONObject().put("data",legacy.getJSONArray("list")).put("total",legacy.optInt("results"))
            }
            searchPage(data,offset)
        }
    }

    internal suspend fun popular(offset:Int=0)=withContext(Dispatchers.IO) {
        via("popular"){line->
            val results=if(line==mirrorBase){
                val rows=JSONObject(fetch(line,"kazumi/v1/popular/subjects?limit=24&offset=$offset",refresh=true)).getJSONArray("data")
                JSONArray(rows.rows().map(::mirrorSubject)).shows(publicApi=true)
            }else searchPage(JSONObject(fetch(line,"v0/search/subjects?offset=$offset&limit=24",
                SearchSpec("",sort="heat").body())),offset).works
            results.also {require(offset>0 || it.isNotEmpty())}
        }
    }

    suspend fun ranked()=withContext(Dispatchers.IO){
        via("ranked",special=false){line->
            JSONObject(fetch(line,"v0/subjects?type=2&sort=rank&limit=24",refresh=true))
                .getJSONArray("data").shows(publicApi=true).also {require(it.isNotEmpty())}
        }
    }

    internal suspend fun seasonal(q:Quarter):List<Show> = withContext(Dispatchers.IO){
        try {
            via("season"){line->
                if(line==mirrorBase){
                    val path="kazumi/v1/calendar/season?start=${q.start}&end=${q.start.plusMonths(3).minusDays(1)}"
                    mirrorDays(fetch(line,path),false).values.flatten().distinctBy {it.id}.sortedByDescending {it.votes}
                }else{
                    val spec=SearchSpec("",sort="heat",quarter=q)
                    val titles=mutableListOf<Show>()
                    var offset=0
                    while(offset<240){
                        val page=searchPage(JSONObject(fetch(line,"v0/search/subjects?offset=$offset&limit=50",spec.body())),offset)
                        if(!titles.addAll(page.works))break
                        offset=page.next ?: break
                    }
                    titles.distinctBy {it.id}.also {require(it.isNotEmpty())}
                }
            }
        }catch(e:IOException){
            if(mirrorOnly)throw e
            via("seasonRank",special=false,share=false){line->
                (0..2).flatMap {i->
                    JSONObject(fetch(line,"v0/subjects?type=2&sort=rank&year=${q.year}&month=${q.month+i}&limit=24",refresh=true))
                        .getJSONArray("data").shows(publicApi=true)
                }.distinctBy {it.id}.sortedByDescending {it.votes}.ifEmpty {throw e}
            }
        }
    }

    suspend fun related(id:Int)=withContext(Dispatchers.IO){
        require(id>0)
        via("related"){line->
            JSONArray(fetch(line,"v0/subjects/$id/subjects")).shows(publicApi=true).filterNot {it.id==id}
        }
    }

    private val details=context.cacheDir.resolve("details")
    internal suspend fun cachedInfo(id:Int)=withContext(Dispatchers.IO) {
        runCatching {
            val file=details.resolve("$id.json")
            if(System.currentTimeMillis()-file.lastModified() !in 0L..604800000L)return@runCatching null
            Show.read(JSONObject(file.readText())).takeIf { it.id==id && it.title.isNotBlank() }
        }.getOrNull()
    }

    private val detailLocks=Array(16){kotlinx.coroutines.sync.Mutex()}
    suspend fun info(id: Int,force:Boolean=false) = withContext(Dispatchers.IO) {
        require(id>0)
        detailLocks[id%16].withLock {
            if(!force && recentlyLoaded(details.resolve("$id.json").lastModified(),System.currentTimeMillis(),60))
                cachedInfo(id)?.let {return@withLock it}
            downloadInfo(id)
        }
    }

    private fun downloadInfo(id:Int):Show {
        require(id>0)
        val result=via("detail"){line->
            if(line==mirrorBase)readDetail(id,mirrorSubject(JSONObject(fetch(line,"p1/subjects/$id"))).toString())
            else readDetail(id,fetch(line,"v0/subjects/$id"))
        }
        runCatching {
            details.mkdirs()
            val temp=java.io.File.createTempFile("detail",".tmp",details)
            try {
                temp.writeText(result.json().toString())
                temp.renameTo(details.resolve("$id.json"))
            } finally { temp.delete() }
            details.listFiles()?.filter {it.extension=="json"}?.sortedByDescending {it.lastModified()}
                ?.drop(100)?.forEach {it.delete()}
        }
        return result
    }

    private fun readDetail(id:Int,data:String)=Show.read(JSONObject(data)).forDisplay()
        .also { require(it.id==id && it.title.isNotBlank()) }

    suspend fun episodes(id: Int) = withContext(Dispatchers.IO) {
        val all = mutableListOf<JSONObject>()
        val ids = mutableSetOf<Int>()
        do {
            val offset = all.size
            require(id>0)
            val path="v0/episodes?subject_id=$id&type=0&limit=100&offset=$offset"
            val page=via("episodes"){line->JSONObject(fetch(line,path)).also {it.getJSONArray("data")}}
            val rows = page.getJSONArray("data").rows()
            if (rows.none { it.optInt("id") !in ids }) break
            ids.addAll(rows.map { it.optInt("id") })
            all.addAll(rows)
        } while (rows.isNotEmpty() && all.size < page.optInt("total") && all.size < 5000)
        published(all,id)
    }
}
