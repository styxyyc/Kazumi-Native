package net.kazumi.mobile

import java.io.IOException
import org.json.JSONArray
import org.json.JSONObject
import okhttp3.HttpUrl.Companion.toHttpUrl

internal const val mirrorBase="https://api.kazumi.fyi/"

internal class MirrorRoute {
    @Volatile var only=false
    fun preferMirror()=only
}
internal val catalogRoute=MirrorRoute()

internal fun mirrorSubject(o:JSONObject):JSONObject {
    if(o.text("name_cn").isEmpty())o.put("name_cn",o.text("nameCN"))
    if(!o.has("eps"))Regex("""(?m)^\|话数=\s*(\d+)""").find(o.text("info"))
        ?.groupValues?.get(1)?.toIntOrNull()?.let {o.put("eps",it)}
    return o
}

internal fun mirrorDays(raw:String,weekly:Boolean):Map<Int,List<Show>> {
    val data=JSONObject(raw)
    val days=(1..7).associateWith {day->
        val rows=data.optJSONArray(day.toString()) ?: if(weekly)throw IOException("calendar") else JSONArray()
        JSONArray(rows.rows().mapNotNull {it.optJSONObject("subject")?.let(::mirrorSubject)})
            .shows(publicApi=true).sortedByDescending {it.votes}
    }
    if(days.values.all {it.isEmpty()})throw IOException("empty calendar")
    return days
}

internal val artworkRoute=MirrorRoute()
private val publicPoster=Regex("""https://(?:lain\.bgm\.tv/(?:r/\d+(?:x\d+)?/)?pic/cover/[lcms]/[a-zA-Z0-9_/.-]+|api\.bgm\.tv/v0/subjects/\d+/image\?type=(?:large|common|medium|small|grid))""")
@Volatile internal var customArtwork=""
internal class PosterHealth {
    private val unavailable=java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    private val preferred=java.util.concurrent.ConcurrentHashMap<String,String>()
    private fun route(url:String)=url.toHttpUrl().let {it.host+if(it.fragment=="encrypted")"#encrypted" else ""}
    fun reset(){unavailable.clear();preferred.clear()}
    fun success(group:String,url:String){
        preferred[group]=route(url)
        unavailable.remove(route(url))
    }
    fun failure(url:String,error:Throwable){
        if(error is java.net.UnknownHostException || error is java.net.ConnectException ||
            error is java.net.SocketTimeoutException || error is javax.net.ssl.SSLException)
            unavailable.add(route(url))
    }
    fun order(group:String,urls:List<String>):List<String>{
        val best=preferred[group]
        val ranked=urls.sortedBy {when(route(it)){
            in unavailable->2
            best->0
            else->1
        }}
        return ranked.filter {route(it) !in unavailable || it.toHttpUrl().host !in listOf("api.bgm.tv","lain.bgm.tv")}.ifEmpty {ranked}
    }
}
internal val posterHealth=PosterHealth()
internal fun resetArtworkLines()=posterHealth.reset()
internal fun posterGroup(image:String)=if(canonicalPoster(image).startsWith("https://api."))"subject" else "cover"
internal fun canonicalPoster(value:String):String {
    for(site in community)for(prefix in listOf("lain","api")){
        val root="https://$prefix.$site/"
        if(value.startsWith(root))return "https://$prefix.bgm.tv/"+value.removePrefix(root)
    }
    return value
}

internal fun artworkChoices(image:String,wide:Boolean,preferMirror:Boolean):List<String> {
    val original=canonicalPoster(image)
    val direct=posters(original,wide)
    if(!publicPoster.matches(original) || ".." in original)return direct
    val source=direct.first().toHttpUrl()
    val proxy="https://wsrv.nl/".toHttpUrl().newBuilder()
        .addQueryParameter("url",original.removePrefix("https://")).apply {
            if(!wide){
                addQueryParameter("w","320")
                addQueryParameter("output","webp")
                addQueryParameter("q","82")
            }
        }.build().toString()
    val mirrors=(listOf(proxy)+community.map {original.toHttpUrl().newBuilder().host(source.host.replace("bgm.tv",it)).build().toString()}+proxy.replace("https://wsrv.nl/","https://images.weserv.nl/"))
    val group=posterGroup(image)
    if(preferMirror)return posterHealth.order(group,mirrors)
    return posterHealth.order(group,buildList {
        if(customArtwork.isEmpty())addAll(listOf(mirrors[1],proxy,mirrors[2]))
        add(source.toString())
        val root=if(group=="cover")customArtwork else ""
        if(root.isNotEmpty())
            add(root+source.toString().substringAfter(source.host+"/"))
        add("$source#encrypted")
        addAll(mirrors)
        addAll(direct.drop(1))
    }.distinct())
}
