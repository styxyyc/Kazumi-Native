package net.kazumi.mobile

import org.json.JSONArray
import org.json.JSONObject
import java.text.Normalizer
import java.util.Locale
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

data class Show(
    val id: Int, val title: String, val original: String, val image: String,
    val count: Int, val year: String, val score: String, val summary: String, val votes:Int=0, val rank:Int=0, val tags:List<String> = emptyList(),
    val premiere:String=""
) {
    fun matches(word: String) = listOf(title, original).any { key(it).contains(key(word)) } || id.toString() == word
    fun json(): JSONObject = JSONObject().put("id", id).put("name_cn", title).put("name", original)
        .put("images", JSONObject().put("common", image)).put("eps", count).put("date", premiere.ifBlank {year})
        .put("rating", JSONObject().put("score", score).put("total",votes).put("rank",rank)).put("summary", summary)
        .put("tags",JSONArray(tags.map {JSONObject().put("name",it)}))

    companion object {
        fun read(o: JSONObject): Show {
            val images = o.optJSONObject("images")
            val poster = listOf("common","large","medium").firstNotNullOfOrNull {
                images?.text(it)?.takeIf(String::isNotEmpty)
            }.orEmpty().replaceFirst("http://", "https://")
            val title = o.text("name_cn").ifBlank { o.text("name") }
            val score = o.optJSONObject("rating")?.optDouble("score", 0.0) ?: 0.0
            return Show(o.getInt("id"), title, o.text("name"), canonicalPoster(poster),
                o.optInt("eps").coerceIn(0, 5000),
                o.text("date").ifBlank { o.text("air_date") }.take(4),
                if (score in 0.1..10.0) String.format(Locale.US, "%.1f", score) else "",
                o.text("summary").take(4500),o.optJSONObject("rating")?.optInt("total") ?:0,
                o.optJSONObject("rating")?.optInt("rank",o.optInt("rank")) ?: o.optInt("rank"),
                o.optJSONArray("tags")?.rows()?.map {it.text("name")}?.take(40).orEmpty(),
                o.text("date").ifBlank {o.text("air_date")}.take(10).takeIf {it.length==10}.orEmpty())
        }
    }
}

private val entity=Regex("&(?:[a-zA-Z][a-zA-Z0-9]{1,30}|#[0-9]{1,7}|#[xX][a-fA-F0-9]{1,6});")
private fun String.plainText()=if('&' !in this)this else entity.replace(this) {
    org.jsoup.parser.Parser.unescapeEntities(it.value,false)
}

// Decode text only when reading the public API, leaving file names and media URLs untouched.
internal fun Show.forDisplay()=copy(title=title.plainText(),original=original.plainText(),summary=summary.plainText(),
    tags=tags.map {it.plainText()})

fun JSONObject.text(field: String) = if (isNull(field)) "" else optString(field).trim()
fun JSONArray.rows() = (0 until length()).mapNotNull { optJSONObject(it) }
fun JSONArray.shows(publicApi:Boolean=false) = rows().filter { it.optInt("type", 2) == 2 && !it.optBoolean("nsfw") }
    .mapNotNull { runCatching { Show.read(it) }.getOrNull() }
    .map {if(publicApi)it.forDisplay() else it}
    .filter { it.id > 0 && it.title.isNotBlank() }.distinctBy { it.id }

data class Episode(val number: Int, val label: String, val title: String, val date: String, val description:String="") {
    fun json() = JSONObject().put("n", number).put("label", label).put("title", title).put("date", date).put("desc",description)
    companion object {
        fun read(o: JSONObject) = Episode(o.getInt("n"), o.getString("label"), o.text("title"), o.text("date"),o.text("desc"))
    }
}

// Public ordinal and local episode number can differ for split seasons.
fun published(rows: List<JSONObject>, subject: Int): List<Episode> {
    val items = rows.filter {
        it.optInt("id") > 0 && it.optInt("type", -1) == 0 && it.optInt("subject_id",subject) == subject
    }.distinctBy { it.optInt("id") }.sortedBy { it.optDouble("sort", Double.MAX_VALUE) }
    return items.mapIndexed { index, o ->
        // Never use the provider's cumulative ep field as a progress key.
        val n = index + 1
        Episode(n, o.text("sort").removeSuffix(".0").ifBlank { n.toString() },
            o.text("name_cn").ifBlank { o.text("name") }.plainText(), o.text("airdate"),o.text("desc").ifBlank {o.text("description")}.take(1200).plainText())
    }
}

data class Source(val uri: String, val name: String) {
    fun json() = JSONObject().put("uri",uri).put("name",name)
    companion object {
        fun read(o: JSONObject) = Source(o.getString("uri"),o.getString("name"))
        fun fromUrl(input: String): Source? {
            val url = input.trim().toHttpUrlOrNull() ?: return null
            if (!url.isHttps || url.username.isNotEmpty() || url.password.isNotEmpty()) return null
            return Source(url.toString(), url.host + " · " + url.pathSegments.last().ifBlank { "在线视频" })
        }
    }
}

data class Mark(val episode: Int, val time: Long, val duration: Long, val updated: Long, val completed: Boolean) {
    val resume get() = if (completed) 0L else time
    val fraction get() = if (completed) 1f else if (duration > 0) (time.toFloat()/duration).coerceIn(0f,1f) else 0f
    fun json() = JSONObject().put("episode",episode).put("time",time).put("duration",duration)
        .put("updated",updated).put("completed",completed)
    companion object {
        fun read(o: JSONObject) = Mark(o.getInt("episode"),o.getLong("time"),o.getLong("duration"),
            o.getLong("updated"),o.optBoolean("completed"))
    }
}

fun stamp(ms: Long): String {
    val s = ms.coerceAtLeast(0) / 1000
    return if (s < 3600) String.format(Locale.US,"%02d:%02d",s/60,s%60)
        else String.format(Locale.US,"%d:%02d:%02d",s/3600,s/60%60,s%60)
}

fun key(s: String) = Normalizer.normalize(s, Normalizer.Form.NFKC).lowercase(Locale.ROOT)
    .filter { it.isLetterOrDigit() }

object Matching {
    private val mark = Regex("""(?i)(?<![a-z0-9])(?:s\d{1,3}[ ._-]*)?e(?:p(?:isode)?)?[ ._-]?(\d{1,4})(?![a-z0-9])|第\s*(\d{1,4})\s*[集话話回]|[\[【](\d{1,3})[]】]""")
    private val loose = Regex("""(?:^|[ ._-])(\d{1,3})(?=$|[\s_]*[·|－–—-]\s*[^\s0-9])""")
    private val special = Regex("""(?i)(?:^|[ ._-])(?:pv|ova|oad|sp|op|ed|trailer)\d*|预告|特典|番外|\d\s*[-~&+–—至]\s*\d""")
    private fun stem(name: String) = Normalizer.normalize(name.substringBeforeLast('.'), Normalizer.Form.NFKC)
    fun number(name: String): Int? {
        val text = stem(name)
        if (special.containsMatchIn(text)) return null
        val matches = mark.findAll(text).toList().ifEmpty { loose.findAll(text).toList() }
        val match = matches.singleOrNull() ?: return null
        val n = match.groupValues.drop(1).firstOrNull { it.isNotEmpty() }?.toIntOrNull() ?: return null
        val suffix = text.drop(match.range.last + 1)
        if (Regex("""^\.\d""").containsMatchIn(suffix) &&
            !Regex("""(?i)^\.(360|480|540|576|720|1080|1440|2160|4320)[pi]""").containsMatchIn(suffix)) return null
        val implicit = match.groupValues.size == 2 || match.groupValues.last().isNotEmpty()
        if (implicit && n in setOf(240,360,480,540,576,720,960)) return null
        return n.takeIf { it in 1..5000 }
    }

    fun importName(files:List<Source>):String{
        val fallback=files.firstOrNull()?.name?.substringBeforeLast('.')?.trim()?.take(100)
            ?.ifBlank{null} ?: "私人作品"
        if(files.size<2)return fallback
        val names=files.map {file->
            val text=stem(file.name)
            val token=mark.find(text) ?: loose.find(text) ?: return fallback
            text.take(token.range.first).trim().trimEnd('-','_','.',' ').take(100)
        }
        return names.first().takeIf {name->name.isNotBlank() && names.all{it.equals(name,true)}} ?:fallback
    }

    // Suggest only an exact normalized title. An alias or a loose file must be confirmed.
    fun suggests(show: Show, name: String): Boolean {
        val text = stem(name)
        val token = mark.find(text) ?: loose.find(text) ?: return false
        val prefix = key(text.take(token.range.first).replace(Regex("""^\[[^\]]+]\s*"""), ""))
        return prefix.isNotEmpty() && prefix in setOf(key(show.title), key(show.original))
    }
    fun targets(show: Show, files: List<Source>, selected: Int): List<Int?> {
        val nums = files.map { number(it.name) }
        val counts=nums.groupingBy {it}.eachCount()
        return files.mapIndexed { i, f ->
            val n = nums[i]
            when {
                files.size == 1 -> selected
                n == null || !suggests(show, f.name) || counts[n] != 1 -> null
                else -> n
            }
        }
    }
}
