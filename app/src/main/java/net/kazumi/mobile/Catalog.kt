package net.kazumi.mobile

import android.content.Context
import kotlinx.coroutines.Dispatchers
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
    val selection = context.assets.open("selection.json").bufferedReader().use { JSONArray(it.readText()).shows() }
    private val preferences=context.getSharedPreferences("network",Context.MODE_PRIVATE)
    var proxy=preferences.getString("api","").orEmpty()
        private set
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
    private val direct = OkHttpClient.Builder().cache(Cache(context.cacheDir.resolve("catalog"), 16L*1024*1024))
        .connectTimeout(5,TimeUnit.SECONDS).callTimeout(10,TimeUnit.SECONDS).build()
    @Volatile private var http=direct
    init { runCatching {updateProxy(proxy)} }
    private val base = "https://api.bgm.tv/"

    private fun fetch(url: String, payload: JSONObject? = null): String {
        val request = Request.Builder().url(url)
            .header("User-Agent","Kazumi-Android/0.2 (https://github.com/styxyyc/Kazumi-Native)")
        payload?.let { request.post(it.toString().toRequestBody("application/json".toMediaType())) }
        return http.newCall(request.build()).execute().use {
            if (!it.isSuccessful) throw IOException("HTTP " + it.code)
            it.body?.string() ?: throw IOException()
        }
    }

    suspend fun today() = withContext(Dispatchers.IO) {
        val day = LocalDate.now().dayOfWeek.value
        val items = JSONArray(fetch(base+"calendar")).rows().first { it.getJSONObject("weekday").getInt("id") == day }
            .getJSONArray("items").shows()
        items.ifEmpty { throw IOException() }
    }

    suspend fun search(word: String) = withContext(Dispatchers.IO) {
        val payload = JSONObject().put("keyword",word).put("sort","match")
            .put("filter",JSONObject().put("type", JSONArray().put(2)).put("nsfw",false))
        try {
            JSONObject(fetch(base+"v0/search/subjects?offset=0&limit=24",payload)).getJSONArray("data").shows()
        } catch (e: IOException) {
            if (word in listOf(".", "..")) throw e
            val url = (base+"search/subject/").toHttpUrl().newBuilder().addPathSegment(word)
                .addQueryParameter("type","2").addQueryParameter("responseGroup","large")
                .addQueryParameter("max_results","24").build()
            JSONObject(fetch(url.toString())).optJSONArray("list")?.shows().orEmpty()
        }
    }

    suspend fun info(id: Int) = withContext(Dispatchers.IO) {
        Show.read(JSONObject(fetch(base+"v0/subjects/$id"))).also { require(it.id == id) }
    }

    suspend fun episodes(id: Int) = withContext(Dispatchers.IO) {
        val all = mutableListOf<JSONObject>()
        val ids = mutableSetOf<Int>()
        do {
            val offset = all.size
            val page = JSONObject(fetch(base+"v0/episodes?subject_id=$id&type=0&limit=100&offset=$offset"))
            val rows = page.getJSONArray("data").rows()
            if (rows.none { it.optInt("id") !in ids }) break
            ids.addAll(rows.map { it.optInt("id") })
            all.addAll(rows)
        } while (rows.isNotEmpty() && all.size < page.optInt("total") && all.size < 5000)
        published(all,id)
    }
}
