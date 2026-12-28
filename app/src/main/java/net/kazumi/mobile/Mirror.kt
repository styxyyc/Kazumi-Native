package net.kazumi.mobile

import java.io.IOException
import org.json.JSONArray
import org.json.JSONObject
import okhttp3.HttpUrl.Companion.toHttpUrl

internal const val mirrorBase="https://api.kazumi.fyi/"

// Process lifetime: activity recreation and manual refresh must not retry a failed origin.
internal val catalogRoute=MirrorRoute()
internal class MirrorRoute {
    @Volatile var only=false
    @Volatile private var switched=false
    fun preferMirror()=only || switched
    fun failed(){switched=true}
    fun <T> load(primary:()->T,mirror:()->T):T {
        if(preferMirror())return mirror()
        try { return primary() }
        catch(e:IOException){failed()}
        catch(_:org.json.JSONException){failed()}
        return mirror()
    }
}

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
internal fun artworkChoices(image:String,wide:Boolean,preferMirror:Boolean):List<String> {
    val direct=posters(image,wide)
    if(!publicPoster.matches(image) || ".." in image)return direct
    val proxy="https://wsrv.nl/".toHttpUrl().newBuilder()
        .addQueryParameter("url",image.removePrefix("https://")).apply {
            if(!wide) {
                addQueryParameter("w","320")
                addQueryParameter("output","webp")
                addQueryParameter("q","82")
            }
        }.build().toString()
    return if(preferMirror)listOf(proxy) else listOf(direct.first(),proxy)
}
