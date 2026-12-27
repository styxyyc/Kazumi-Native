package net.kazumi.mobile

import org.json.JSONObject
import org.json.JSONArray
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.util.concurrent.TimeUnit
import java.net.InetAddress
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

data class Hit(val rule: Rule, val title: String, val token: String)
data class Clip(val road:String,val label:String,val url:String) {
    val number = Regex("""(?i)^(?:第\s*|ep?\s*)?(\d{1,4})(?:\s*[集话話])?$""")
        .matchEntire(label.trim())?.groupValues?.get(1)?.toIntOrNull()?.takeIf { it>0 }
}
fun uniqueHit(show: Show, hits:List<Hit>) = hits.filter {
    val title=key(it.title)
    title.isNotBlank() && title in listOf(key(show.title),key(show.original))
}.singleOrNull()

fun publicUrl(raw:String):HttpUrl {
    val u=raw.toHttpUrl()
    require(u.isHttps && u.username.isEmpty() && u.password.isEmpty() &&
        '.' in u.host && !u.host.endsWith(".local") && !u.host.endsWith(".localhost") &&
        u.host.any { it in 'a'..'z' } && ':' !in u.host)
    return u
}

fun staticMedia(html:String,page:String):String {
    val base=publicUrl(page)
    val tags=org.jsoup.Jsoup.parse(html).select("video[src], video source[src]")
    return tags.mapNotNull { element ->
        val address=base.resolve(element.attr("src").trim()) ?: return@mapNotNull null
        runCatching {publicUrl(address.toString()).toString()}.getOrNull()
    }.distinct().firstOrNull() ?: error("media")
}

internal val ruleClient=OkHttpClient.Builder().callTimeout(10,TimeUnit.SECONDS)
    .followRedirects(false).followSslRedirects(false)
    .dns(object:Dns {
        override fun lookup(hostname:String):List<InetAddress> = Dns.SYSTEM.lookup(hostname).also { addresses ->
            require(addresses.none { it.isAnyLocalAddress || it.isLoopbackAddress || it.isSiteLocalAddress ||
                it.isLinkLocalAddress || it.isMulticastAddress || (it.address.size==16 && (it.address[0].toInt() and 254)==252) })
        }
    }).build()

private fun pathParts(path:String):List<String> {
    require(path.startsWith("$.") && path.length<180)
    return path.drop(2).replace(Regex("""\[(\d+)]"""),".$1").split(".").onEach {
        require(it.matches(Regex("""[a-zA-Z0-9_-]+""")))
    }
}
private fun JSONObject.at(path:String):Any {
    var value:Any=this
    for(part in pathParts(path)) value=when(val v=value){
        is JSONObject -> v.get(part)
        is JSONArray -> v.get(part.toInt())
        else -> error("field")
    }
    require(value!=JSONObject.NULL)
    return value
}
class Rule(val raw:JSONObject) {
    val name=raw.getString("name").trim().also {require(it.length in 1..48)}
    val local=raw.optJSONArray("library")
    private val search=raw.optJSONObject("searchApiConfig")
    private val chapters=raw.optJSONObject("chapterApiConfig")
    val domain:String
    init {
        if(local!=null) {
            require(local.length() in 1..500)
            require(local.rows().size==local.length())
            local.rows().forEach { require(it.text("title").isNotEmpty());parse(it) }
            domain="本地索引"
        } else {
            require(raw.text("api")=="10" && raw.text("searchMode")=="api" && raw.text("chapterMode")=="api" &&
                chapters?.text("format")=="delimited")
            val a=request(requireNotNull(search),"@keyword","test")
            val b=request(requireNotNull(chapters),"@source","1")
            require(a.host==b.host)
            domain=a.host
            pathParts(search.getString("listPath").removeSuffix("[*]"))
            for(k in listOf("namePath","sourcePath")) pathParts(search.getString(k))
            for(k in listOf("roadNamesPath","roadEpisodesPath")) pathParts(chapters.getString(k))
        }
    }
    private fun request(config:JSONObject,token:String,value:String):HttpUrl {
        val r=config.getJSONObject("request")
        require(r.optString("method","GET")=="GET" && !r.has("body"))
        val headers=r.optJSONObject("headers")
        headers?.keys()?.forEach {
            require(it in setOf("Accept","Referer"))
            if(it=="Referer") publicUrl(headers.getString(it))
        }
        val base=publicUrl(r.getString("url"))
        require(!r.getString("url").contains('@'))
        val builder=base.newBuilder()
        val q=r.getJSONObject("query")
        var found=0
        for(k in q.keys()) {
            val v=q.getString(k)
            found+=v.split(token).size-1
            builder.addQueryParameter(k,v.replace(token,value))
        }
        require(found==1)
        return builder.build()
    }
    private suspend fun read(url:HttpUrl,config:JSONObject?):String {
        val builder=Request.Builder().url(url)
        val headers=config?.getJSONObject("request")?.optJSONObject("headers")
        headers?.keys()?.forEach {builder.header(it,headers.getString(it))}
        return kotlinx.coroutines.suspendCancellableCoroutine { continuation->
            val call=ruleClient.newCall(builder.build())
            continuation.invokeOnCancellation {call.cancel()}
            call.enqueue(object:okhttp3.Callback {
                override fun onFailure(call:okhttp3.Call,e:java.io.IOException) {
                    continuation.resumeWith(Result.failure(e))
                }
                override fun onResponse(call:okhttp3.Call,response:okhttp3.Response) {
                    continuation.resumeWith(runCatching {
                        response.use {
                            check(it.isSuccessful)
                            val src=requireNotNull(it.body).source()
                            require(!src.request(2097153))
                            src.readUtf8()
                        }
                    })
                }
            })
        }
    }
    suspend fun media(clip:Clip)=withContext(Dispatchers.IO) {
        if(raw.optBoolean("useWebview")) staticMedia(read(publicUrl(clip.url),null),clip.url) else clip.url
    }
    internal fun query(word:String)=request(search!!,"@keyword",word)
    fun results(data:JSONObject):List<Hit> {
        val config=search!!
        val list=data.at(config.getString("listPath").removeSuffix("[*]")) as JSONArray
        return list.rows().take(100).mapNotNull { row ->
            runCatching { Hit(this,row.at(config.getString("namePath")).toString().trim(),
                row.at(config.getString("sourcePath")).toString()) }.getOrNull()
        }.filter {it.title.isNotBlank() && it.token.isNotBlank()}
    }
    suspend fun find(word:String)=withContext(Dispatchers.IO) {
        if(local!=null) local.rows().mapIndexed { i,row -> Hit(this@Rule,row.getString("title"),i.toString()) }
            .filter {key(it.title).contains(key(word))}
        else results(JSONObject(read(query(word),search)))
    }
    suspend fun clips(token:String)=withContext(Dispatchers.IO) {
        parse(local?.getJSONObject(token.toInt()) ?: JSONObject(read(request(chapters!!,"@source",token),chapters)))
    }
    fun parse(data:JSONObject):List<Clip> {
        val config=if(local==null) chapters else null
        fun field(k:String,default:String)=data.at(if(local!=null) default else config!!.getString(k)).toString()
        fun sep(k:String,default:String)=config?.optString(k,default)?.takeIf {it.isNotEmpty()} ?: default
        val roads=sep("roadSeparator","$$$")
        val names=field("roadNamesPath","$.roads").split(roads).map {it.trim()}
        require(names.none {it.isEmpty()})
        val lines=field("roadEpisodesPath","$.episodes").split(roads)
        require(names.size==lines.size && names.distinct().size==names.size)
        return lines.flatMapIndexed { i,line ->
            line.split(sep("episodeSeparator","#")).mapNotNull { record ->
                val parts=record.split(sep("fieldSeparator","$"),limit=2)
                if(parts.size!=2 || parts[0].isBlank()) null else runCatching {
                    Clip(names[i],parts[0].trim(),publicUrl(parts[1]).toString())
                }.getOrNull()
            }
        }.also {require(it.isNotEmpty() && it.size<=5000)}
    }
}

data class RuleBackup(val id:String,val rule:Rule){
    fun json()=JSONObject().put("id",id).put("rule",rule.raw)
}
data class StoredRule(val id:String,val rule:Rule,val enabled:Boolean,val previous:RuleBackup?=null) {
    fun json()=JSONObject().put("id",id).put("rule",rule.raw).put("enabled",enabled).put("previous",previous?.json())

    // A local index uses row numbers as tokens. Do not reuse those tokens after a reorder.
    // A different server must never receive tokens that belong to the old one.
    fun replaceWith(next:Rule):StoredRule{
        require(next.name==rule.name)
        val stable=rule.local==null && next.local==null && rule.domain==next.domain
        return StoredRule(if(stable)id else java.util.UUID.randomUUID().toString(),next,false,RuleBackup(id,rule))
    }

    fun rollback():StoredRule{
        val old=requireNotNull(previous)
        return StoredRule(old.id,old.rule,false,RuleBackup(id,rule))
    }

    companion object {
        fun read(o:JSONObject):StoredRule {
            val backup=o.optJSONObject("previous")?.let {RuleBackup(it.getString("id"),Rule(it.getJSONObject("rule")))}
            return StoredRule(o.getString("id"),Rule(o.getJSONObject("rule")),o.getBoolean("enabled"),backup)
        }
    }
}
fun binding(entry:StoredRule,hit:Hit,clip:Clip):Source {
    val data=JSONObject().put("id",entry.id).put("token",hit.token).put("road",clip.road).put("label",clip.label)
    return Source("rule:"+data.toString(),entry.rule.name+" · "+clip.road+" · "+clip.label)
}
fun Source.ref()=if(uri.startsWith("rule:")) JSONObject(uri.drop(5)) else null
