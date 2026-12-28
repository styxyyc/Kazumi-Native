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
private val failedImages=java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
internal fun resetArtworkLines()=failedImages.clear()
internal fun imageFailed(url:String) {
    val host=url.toHttpUrl().host
    failedImages.add(if(url.endsWith("#encrypted"))"encrypted" else host)
}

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
    val mirrors=(listOf(proxy)+community.map {source.newBuilder().host(source.host.replace("bgm.tv",it)).build().toString()})
        .sortedBy {it.toHttpUrl().host in failedImages}
    if(preferMirror)return mirrors
    return buildList {
        if(source.host !in failedImages)add(source.toString())
        val root=if(source.host=="api.bgm.tv")customApi else customArtwork
        if(root.isNotEmpty() && root.toHttpUrl().host !in failedImages)
            add(root+source.toString().substringAfter(source.host+"/"))
        if("encrypted" !in failedImages)add("$source#encrypted")
        addAll(mirrors)
    }.distinct()
}
