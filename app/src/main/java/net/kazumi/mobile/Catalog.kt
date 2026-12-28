package net.kazumi.mobile

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.awaitAll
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
import java.time.LocalDate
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
        proxy=value
        preferences.edit().putString("api",value).apply()
    }
    private val direct = OkHttpClient.Builder().dns(CatalogDns()).followRedirects(false).cache(Cache(context.cacheDir.resolve("catalog"), 16L*1024*1024))
        .connectTimeout(4,TimeUnit.SECONDS).callTimeout(16,TimeUnit.SECONDS).build()
    @Volatile private var http=direct
    init {
        val enabled=preferences.getBoolean("mirrorOnly",false)
        route.only=enabled
        artworkRoute.only=enabled
        runCatching {updateProxy(proxy)}
    }
    private val base = "https://api.bgm.tv/"

    private fun fetch(url: String, payload: JSONObject? = null,refresh:Boolean=false): String {
        if(mirrorOnly && !url.startsWith(mirrorBase))throw IOException("Mirror only")
        val request = Request.Builder().url(url)
            .header("User-Agent","Kazumi-Android/0.4 (https://github.com/styxyyc/Kazumi-Native)")
        if(refresh)request.cacheControl(okhttp3.CacheControl.FORCE_NETWORK)
        payload?.let { request.post(it.toString().toRequestBody("application/json".toMediaType())) }
        return http.newCall(request.build()).execute().use {
            if (!it.isSuccessful) throw IOException("HTTP " + it.code)
            it.body?.string() ?: throw IOException()
        }
    }

    suspend fun week()=withContext(Dispatchers.IO){
        route.load({ officialWeek() },{ mirrorDays(fetch(mirrorBase+"p1/calendar",refresh=true),true) })
    }

    private fun officialWeek():Map<Int,List<Show>> {
        val rows=JSONArray(fetch(base+"calendar",refresh=true)).rows()
        val week=rows.associate {day->
            day.getJSONObject("weekday").getInt("id") to day.getJSONArray("items").shows(publicApi=true)
                .sortedByDescending {it.votes}
        }
        require(week.keys==(1..7).toSet())
        return week
    }

    suspend fun search(word:String)=page(SearchSpec(word)).works

    internal suspend fun page(spec:SearchSpec,offset:Int=0)=withContext(Dispatchers.IO){
        require(offset in 0..10000)
        val data=try {
            JSONObject(fetch(base+"v0/search/subjects?offset=$offset&limit=24",spec.body()))
        }catch(e:IOException) {
            if(spec.word.isBlank() || spec.word in listOf(".","..") || spec.tag.isNotEmpty() || spec.year!=null || spec.sort!="match") throw e
            val url=(base+"search/subject/").toHttpUrl().newBuilder().addPathSegment(spec.word)
                .addQueryParameter("type","2").addQueryParameter("responseGroup","large")
                .addQueryParameter("start",offset.toString()).addQueryParameter("max_results","24").build()
            val legacy=JSONObject(fetch(url.toString()))
            JSONObject().put("data",legacy.optJSONArray("list") ?: JSONArray()).put("total",legacy.optInt("results"))
        }
        searchPage(data,offset)
    }

    internal suspend fun popular(offset:Int=0)=withContext(Dispatchers.IO) {
        route.load({searchPage(JSONObject(fetch(base+"v0/search/subjects?offset=$offset&limit=24",
            SearchSpec("",sort="heat").body())),offset).works},{
            val rows=JSONObject(fetch(mirrorBase+"kazumi/v1/popular/subjects?limit=24&offset=$offset",refresh=true)).getJSONArray("data")
            JSONArray(rows.rows().map(::mirrorSubject)).shows(publicApi=true)
        })
    }

    suspend fun ranked()=withContext(Dispatchers.IO){
        JSONObject(fetch(base+"v0/subjects?type=2&sort=rank&limit=24",refresh=true)).getJSONArray("data").shows(publicApi=true)
    }

    internal suspend fun seasonal(q:Quarter):List<Show> = kotlinx.coroutines.supervisorScope {
        try {
            withContext(Dispatchers.IO) {
                route.load({
                    val spec=SearchSpec("",sort="heat",quarter=q)
                    val titles=mutableListOf<Show>()
                    var offset=0
                    while(offset<240){
                        val page=searchPage(JSONObject(fetch(base+"v0/search/subjects?offset=$offset&limit=50",spec.body())),offset)
                        if(!titles.addAll(page.works))break
                        offset=page.next ?: break
                    }
                    titles.distinctBy {it.id}.ifEmpty {throw IOException()}
                },{
                    val path="kazumi/v1/calendar/season?start=${q.start}&end=${q.start.plusMonths(3).minusDays(1)}"
                    mirrorDays(fetch(mirrorBase+path),false).values.flatten().distinctBy {it.id}
                        .sortedByDescending {it.votes}
                })
            }
        } catch(e:IOException){
            if(route.preferMirror())throw e
            (0..2).map {i-> async(Dispatchers.IO){
                try {
                    val data=fetch(base+"v0/subjects?type=2&sort=rank&year=${q.year}&month=${q.month+i}&limit=24",refresh=true)
                    JSONObject(data).getJSONArray("data").shows(publicApi=true)
                }catch(e:kotlinx.coroutines.CancellationException){throw e}
                catch(_:Exception){emptyList<Show>()}
            }}.awaitAll().flatten().distinctBy {it.id}.sortedByDescending {it.votes}.ifEmpty {throw e}
        }
    }

    suspend fun related(id:Int)=withContext(Dispatchers.IO){
        require(id>0)
        val path="v0/subjects/$id/subjects"
        route.load({JSONArray(fetch(base+path))},{JSONArray(fetch(mirrorBase+path))})
            .shows(publicApi=true).filterNot {it.id==id}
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
        val result=route.load({readDetail(id,fetch(base+"v0/subjects/$id"))},{
            readDetail(id,mirrorSubject(JSONObject(fetch(mirrorBase+"p1/subjects/$id"))).toString())
        })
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
            val page=route.load({JSONObject(fetch(base+path))},{JSONObject(fetch(mirrorBase+path))})
            val rows = page.getJSONArray("data").rows()
            if (rows.none { it.optInt("id") !in ids }) break
            ids.addAll(rows.map { it.optInt("id") })
            all.addAll(rows)
        } while (rows.isNotEmpty() && all.size < page.optInt("total") && all.size < 5000)
        published(all,id)
    }
}
