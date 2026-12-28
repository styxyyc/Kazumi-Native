package net.kazumi.mobile

import org.json.JSONObject
import org.json.JSONArray
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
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
// Only the first numbered arc starts at episode 1 in a continuous series.
internal fun Show.firstArcSeries():String? {
    val arc=Regex("""^(.+?[^0-9])1\s+(.+篇)$""").matchEntire(title) ?:return null
    val base=arc.groupValues[1].trim()
    return base.takeIf {it.length>=2 && exactTitle(original)==exactTitle(it+arc.groupValues[2])}
}
fun uniqueHit(show:Show,hits:List<Hit>):Hit?{
    if(show.id<=0)return null
    val names=setOf(exactTitle(show.title),exactTitle(show.original))-""
    val entries=hits.distinctBy {it.rule to it.token}
    val exact=entries.filter {exactTitle(it.title) in names}
    if(exact.isNotEmpty())return exact.singleOrNull()
    show.firstArcSeries()?.let {base->return entries.singleOrNull {exactTitle(it.title)==exactTitle(base)}}
    if(names.any {it.endsWith("季") || it.last().isDigit()})return null
    return entries.singleOrNull {exactTitle(it.title) in names.map {name->name+"第一季"}}
}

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

internal class BlockedRuleAddress:java.net.UnknownHostException("Non-public rule address")
internal fun checkRuleAddresses(addresses:List<InetAddress>):List<InetAddress> {
    if(addresses.any { it.isAnyLocalAddress || it.isLoopbackAddress || it.isSiteLocalAddress ||
        it.isLinkLocalAddress || it.isMulticastAddress ||
        (it.address.size==16 && (it.address[0].toInt() and 254)==252) })throw BlockedRuleAddress()
    return addresses
}

internal val ruleClient=OkHttpClient.Builder().callTimeout(10,TimeUnit.SECONDS)
    .followRedirects(false).followSslRedirects(false)
    .dns(object:Dns {
        override fun lookup(hostname:String)=checkRuleAddresses(Dns.SYSTEM.lookup(hostname))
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
            require(raw.optInt("api") in 4..10 && !raw.optBoolean("usePost"))
            val base=raw.text("baseURL").takeIf {it.isNotEmpty()}?.let(::publicUrl)
            val endpoint=if(search!=null){
                pathParts(search.getString("listPath").removeSuffix("[*]"))
                for(k in listOf("namePath","sourcePath")) pathParts(search.getString(k))
                request(search,"@keyword","test")
            }else{
                require(raw.text("searchMode") in listOf("","xpath"))
                require(raw.text("searchURL").split("@keyword").size==2)
                validateSelectors("searchList","searchName","searchResult")
                publicUrl(raw.text("searchURL").replace("@keyword","test")).also {require(it.host==base?.host)}
            }
            domain=endpoint.host
            if(chapters==null){
                require(raw.text("chapterMode") in listOf("","xpath") && base!=null)
                validateSelectors("chapterRoads","chapterResult")
                if(search!=null)require(publicUrl(search.getString("sourceTemplate").replace("@source","1")).host==domain)
            }else{
                require(search!=null && request(chapters,"@source","1").host==domain)
                when(chapters.text("format")){
                    "delimited" -> for(k in listOf("roadNamesPath","roadEpisodesPath")) pathParts(chapters.getString(k))
                    "nested" -> {
                        pathParts(chapters.getString("episodesPath").removeSuffix("[*]"))
                        for(k in listOf("episodeNamePath","episodeUrlPath"))pathParts(chapters.getString(k))
                        require(chapters.has("episodePage"))
                    }
                    else -> error("format")
                }
                chapters.optJSONObject("episodePage")?.let {publicUrl(it.getString("url"))}
            }
        }
    }
    private fun validateSelectors(vararg keys:String){
        for(k in keys)require(raw.text(k).length in 1..1024)
    }
    private fun encoded(word:String)=java.net.URLEncoder.encode(word,"UTF-8").replace("+","%20")
    private fun sameSite(url:HttpUrl)=url.also {require(it.host==domain)}
    private fun org.jsoup.nodes.Element.selectWithin(expression:String):List<org.jsoup.nodes.Element>{
        if(expression==".")return listOf(this)
        val xpath=expression.split('|').joinToString(" | "){
            val part=it.trim().removeSuffix("/text()")
            if(part.startsWith("//"))"."+part else part
        }
        return selectXpath(xpath)
    }
    private fun siteLink(url:HttpUrl,href:String):HttpUrl? {
        val link=url.resolve(href) ?:return null
        return if(domain=="www.agedm.io" && link.host==domain && link.scheme=="http" &&
            link.port==80 && link.username.isEmpty() && link.password.isEmpty())
            link.newBuilder().scheme("https").port(443).build() else link
    }
    internal fun htmlHits(html:String,url:HttpUrl):List<Hit>{
        val doc=org.jsoup.Jsoup.parse(html,url.toString())
        return doc.selectXpath(raw.text("searchList")).take(100).mapNotNull { row->
            val link=row.selectWithin(raw.text("searchResult")).firstOrNull() ?: return@mapNotNull null
            val title=row.selectWithin(raw.text("searchName")).firstOrNull()?.text().orEmpty().ifBlank {link.attr("title")}
            val target=siteLink(url,link.attr("href")) ?:return@mapNotNull null
            if(title.isBlank() || target.host!=domain || !target.isHttps || link.attr("href").isBlank())null
            else Hit(this,title,publicUrl(target.toString()).toString())
        }.distinctBy {it.token}
    }
    internal fun htmlClips(html:String,url:HttpUrl):List<Clip>{
        val doc=org.jsoup.Jsoup.parse(html,url.toString())
        return doc.selectXpath(raw.text("chapterRoads")).take(100).flatMapIndexed {i,road->
            road.selectWithin(raw.text("chapterResult")).mapNotNull {link->
                val label=link.text().ifBlank {link.attr("title")}
                val href=link.attr("href")
                if(label.isBlank() || href.isBlank() || href.startsWith("#"))return@mapNotNull null
                val target=siteLink(url,href) ?:return@mapNotNull null
                if(target.host!=domain || !target.isHttps)return@mapNotNull null
                Clip("线路 "+(i+1),label,publicUrl(target.toString()).toString())
            }.distinctBy {it.url}
        }.also {require(it.size in 1..5000)}
    }
    private fun request(config:JSONObject,token:String,value:String):HttpUrl {
        val r=config.getJSONObject("request")
        val post=r.optString("method","GET")=="POST"
        if(post){
            require(token=="@keyword" && r.text("bodyType")=="json" && r.getJSONObject("body").text("keyword")==token)
        }else require(r.optString("method","GET")=="GET" && !r.has("body"))
        val headers=r.optJSONObject("headers")
        headers?.keys()?.forEach {
            require(it in setOf("Accept","Referer","Content-Type"))
            if(it=="Referer") publicUrl(headers.getString(it))
        }
        val base=publicUrl(r.getString("url"))
        require(!r.getString("url").contains('@'))
        val builder=base.newBuilder()
        val q=r.getJSONObject("query")
        var found=if(post)1 else 0
        for(k in q.keys()) {
            val v=q.get(k).also {require(it is String || it is Number)}.toString()
            found+=v.split(token).size-1
            builder.addQueryParameter(k,v.replace(token,value))
        }
        require(found==1)
        return builder.build()
    }
    private suspend fun read(url:HttpUrl,config:JSONObject?,word:String="",client:OkHttpClient=ruleClient):String {
        val builder=Request.Builder().url(url)
        val spec=config?.optJSONObject("request")
        if(spec?.text("method")=="POST"){
            val body=JSONObject(spec.getJSONObject("body").toString()).put("keyword",word)
            builder.post(body.toString().toRequestBody("application/json".toMediaType()))
        }
        val headers=config?.getJSONObject("request")?.optJSONObject("headers")
        headers?.keys()?.forEach {builder.header(it,headers.getString(it))}
        return kotlinx.coroutines.suspendCancellableCoroutine { continuation->
            val call=client.newCall(builder.build())
            continuation.invokeOnCancellation {call.cancel()}
            call.enqueue(object:okhttp3.Callback {
                override fun onFailure(call:okhttp3.Call,e:java.io.IOException) {
                    continuation.resumeWith(Result.failure(e))
                }
                override fun onResponse(call:okhttp3.Call,response:okhttp3.Response) {
                    continuation.resumeWith(runCatching {
                        response.use {
                            if(!it.isSuccessful)throw RuleHttpError(it.code)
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
    suspend fun find(word:String)=findUsing(word,ruleClient)
    internal suspend fun findUsing(word:String,client:OkHttpClient)=withContext(Dispatchers.IO) {
        if(local!=null) local.rows().mapIndexed { i,row -> Hit(this@Rule,row.getString("title"),i.toString()) }
            .filter {key(it.title).contains(key(word))}
        else if(search==null){
            val url=sameSite(publicUrl(raw.text("searchURL").replace("@keyword",encoded(word))))
            val page=read(url,null,client=client)
            if(client!==ruleClient && page.contains("<title>搜索验证"))throw SearchChallenge()
            htmlHits(page,url)
        }else results(JSONObject(read(query(word),search,word,client)))
    }
    private val recentClips=RecentValue<String,List<Clip>>()
    suspend fun clips(token:String)=recentClips.get(token){loadClips(token)}
    private suspend fun loadClips(token:String)=withContext(Dispatchers.IO) {
        when {
            local!=null -> parse(local.getJSONObject(token.toInt()))
            chapters==null -> {
                val address=search?.getString("sourceTemplate")?.replace("@source",encoded(token)) ?: token
                val url=sameSite(publicUrl(address))
                htmlClips(read(url,null),url)
            }
            else -> parse(JSONObject(read(request(chapters,"@source",token),chapters)),token)
        }
    }
    private fun page(source:String,value:String,road:Int,episode:Int):String{
        val page=chapters?.optJSONObject("episodePage") ?:return publicUrl(value).toString()
        fun fill(s:String,escape:Boolean):String{
            fun part(v:String)=if(escape)encoded(v) else v
            return s.replace("@roadNumber",road.toString()).replace("@episodeNumber",episode.toString())
                .replace("@source",part(source)).replace("@episodeUrl",part(value))
        }
        val template=page.getString("url")
        val url=publicUrl(fill(template,true))
        require(url.host==publicUrl(template).host)
        val builder=url.newBuilder()
        page.optJSONObject("query")?.let {q->for(k in q.keys())builder.addQueryParameter(k,fill(q.getString(k),false))}
        return builder.build().toString()
    }
    fun parse(data:JSONObject,source:String=""):List<Clip> {
        if(chapters?.text("format")=="nested"){
            val rows=data.at(chapters.getString("episodesPath").removeSuffix("[*]")) as JSONArray
            return rows.rows().mapIndexed {i,row->
                val value=row.at(chapters.getString("episodeUrlPath")).toString()
                Clip("线路 1",row.at(chapters.getString("episodeNamePath")).toString(),page(source,value,1,i+1))
            }.also{require(it.size in 1..5000)}
        }
        val config=if(local==null) chapters else null
        fun field(k:String,default:String)=data.at(if(local!=null) default else config!!.getString(k)).toString()
        fun sep(k:String,default:String)=config?.optString(k,default)?.takeIf {it.isNotEmpty()} ?: default
        val roads=sep("roadSeparator","$$$")
        val names=field("roadNamesPath","$.roads").split(roads).map {it.trim()}
        require(names.none {it.isEmpty()})
        val lines=field("roadEpisodesPath","$.episodes").split(roads)
        require(names.size==lines.size && names.distinct().size==names.size)
        return lines.flatMapIndexed { i,line ->
            line.split(sep("episodeSeparator","#")).mapIndexedNotNull { episode,record ->
                val parts=record.split(sep("fieldSeparator","$"),limit=2)
                if(parts.size!=2 || parts[0].isBlank()) null else runCatching {
                    Clip(names[i],parts[0].trim(),page(source,parts[1],i+1,episode+1))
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
