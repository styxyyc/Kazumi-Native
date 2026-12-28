package net.kazumi.mobile

import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

internal const val defaultRepository="https://raw.githubusercontent.com/Predidit/KazumiRules/main/"
internal data class CatalogRule(val name:String,val version:String)

private fun validFileName(name:String)=name.length in 1..48 && name==name.trim() &&
    name !in setOf(".","..") && name.none { it in "/\\?#%:" || it.isISOControl() }

internal fun readIndex(text:String):List<CatalogRule>{
    require(text.length<=262144)
    checkJsonBounds(text)
    val rows=JSONArray(text.removePrefix("\uFEFF"))
    require(rows.length() in 1..2000)
    return rows.rows().mapNotNull {row->
        val name=row.opt("name") as? String ?: return@mapNotNull null
        val value=row.opt("version")
        if(value !is String && value !is Number)return@mapNotNull null
        val version=value.toString().trim()
        if(!validFileName(name) || version.length !in 1..48 || version.any {it.isISOControl()})null
        else CatalogRule(name,version)
    }.distinct().groupBy {it.name.lowercase(Locale.ROOT)}.values.mapNotNull {it.singleOrNull()}
        .also {require(it.isNotEmpty())}
}

internal fun checkedDownload(row:CatalogRule,text:String):Rule{
    require(text.length<=262144)
    checkJsonBounds(text)
    val obj=JSONObject(text.removePrefix("\uFEFF"))
    require(obj.text("name")==row.name){"name mismatch"}
    require(obj.text("version")==row.version){"version mismatch"}
    return Rule(obj)
}

internal fun mergeNewRules(current:List<StoredRule>,incoming:List<Rule>):List<StoredRule>{
    val names=current.mapTo(mutableSetOf()){it.rule.name.lowercase(Locale.ROOT)}
    return current+incoming.filter{names.add(it.name.lowercase(Locale.ROOT))}
        .map { StoredRule(java.util.UUID.randomUUID().toString(),it,true) }
}

internal class RuleRepository(address:String){
    private val root:HttpUrl
    init {
        val raw=address.trim().ifBlank{defaultRepository}
        require(raw.length<=2048)
        val url=publicUrl(raw)
        require(url.query==null && url.fragment==null)
        root=when(url.pathSegments.last()){
            ""->url
            "index.json"->url.resolve("./")!!
            else->url.newBuilder().addPathSegment("").build()
        }
    }
    val origin:String get()=root.host
    fun path(name:String):HttpUrl{
        require(validFileName(name))
        return root.newBuilder().addPathSegment("$name.json").build()
    }
    private fun request(url:HttpUrl):String {
        if(root.toString()!=defaultRepository)return readUrl(url)
        val github="https://api.github.com/repos/Predidit/KazumiRules/contents/".toHttpUrl()
            .newBuilder().addPathSegment(url.pathSegments.last()).addQueryParameter("ref","main").build()
        return try {readUrl(github)}catch(e:java.io.IOException){readUrl(url)}
    }
    private fun readUrl(url:HttpUrl):String {
        val call=ruleClient.newCall(Request.Builder().url(url).header("Accept",
            if(url.host=="api.github.com")"application/vnd.github.raw+json" else "application/json").build())
        return call.execute().use { response->
            if(!response.isSuccessful)throw java.io.IOException("HTTP ${response.code}")
            val source=requireNotNull(response.body).source()
            require(!source.request(262145L))
            source.readUtf8()
        }
    }
    suspend fun list()=withContext(Dispatchers.IO){readIndex(request(path("index")))}
    suspend fun read(item:CatalogRule)=withContext(Dispatchers.IO){checkedDownload(item,request(path(item.name)))}
}

internal val Rule.summary:String
    get()=when {
        local!=null->"本地索引"
        raw.optBoolean("useWebview")->"规则 "+raw.text("api")+" · 静态播放页"
        else->"API 10 · 分隔式分集"
    }

internal fun Rule.locations():List<String>{
    val rows=local?.rows() ?: return listOf(domain)
    return rows.flatMap {parse(it)}.map {publicUrl(it.url).host}.distinct().sorted()
}
