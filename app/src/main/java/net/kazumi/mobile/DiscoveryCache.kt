package net.kazumi.mobile

import android.util.AtomicFile
import java.io.File
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

internal enum class Feed(val section:String) {
    WEEK("今日放送"), SEASON("当季新番"), POPULAR("热门动画"), RANKED("高分作品")
}

private const val VALID_FOR=7L*24*60*60*1000
private const val MAX_BYTES=768*1024

// Only public, curated rows enter the discovery cache. Never serialize a Session or a Library.
internal data class FeedPage(val feed:Feed,val updated:Long,val rows:Map<Int,List<Show>>) {
    private val days get()=if(feed==Feed.WEEK)1..7 else 0..0

    fun freshEnough(now:Long,zone:ZoneId=ZoneId.systemDefault()):Boolean {
        if(updated !in (now-VALID_FOR)..now)return false
        fun season(time:Long)=Quarter.from(Instant.ofEpochMilli(time).atZone(zone).toLocalDate())
        return feed!=Feed.SEASON || season(updated)==season(now)
    }

    fun encode():String {
        val data=JSONObject().put("updated",updated)
        for(day in days){
            val works=rows.getValue(day).filter {it.id>0 && it.title.isNotBlank()}.distinctBy{it.id}.take(240)
            data.put(day.toString(),JSONArray(works.map {
                it.copy(summary="",tags=emptyList(),title=it.title.take(180),original=it.original.take(180),
                    image=it.image.take(640)).json()
            }))
        }
        return data.toString()
    }

    companion object {
        fun decode(feed:Feed,input:String,now:Long):FeedPage?=runCatching {
            val data=JSONObject(input)
            val keys=if(feed==Feed.WEEK) 1..7 else 0..0
            val rows=keys.associateWith {data.getJSONArray(it.toString()).shows().take(240)}
            FeedPage(feed,data.getLong("updated"),rows).takeIf {
                it.freshEnough(now) && it.rows.values.any {works->works.isNotEmpty()}
            }
        }.getOrNull()
    }
}

internal class DiscoveryCache(private val root:File) {
    private fun archiveFile(q:Quarter)=root.resolve("archive-v2-${q.year}-${q.number}.json")
    suspend fun archive(q:Quarter)=withContext(Dispatchers.IO) {
        runCatching {
            val f=archiveFile(q)
            if(f.length() !in 1L..MAX_BYTES.toLong())return@runCatching null
            FeedPage.decode(Feed.POPULAR,f.readText(),System.currentTimeMillis())?.rows?.get(0)
        }.getOrNull()
    }
    suspend fun saveArchive(q:Quarter,titles:List<Show>)=withContext(Dispatchers.IO){
        runCatching {
            root.mkdirs()
            val data=FeedPage(Feed.POPULAR,System.currentTimeMillis(),mapOf(0 to titles)).encode()
            if(data.toByteArray().size<=MAX_BYTES)archiveFile(q).writeText(data)
        }
        Unit
    }
    private fun file(feed:Feed)=AtomicFile(root.resolve((if(feed==Feed.SEASON)"v2-" else "v1-")+feed.name+".json"))
    suspend fun read(feed:Feed)=withContext(Dispatchers.IO) {
        runCatching {
            val entry=file(feed)
            if(entry.baseFile.length() !in 1L..MAX_BYTES.toLong())return@runCatching null
            FeedPage.decode(feed,entry.readFully().toString(Charsets.UTF_8),System.currentTimeMillis())
        }.getOrNull()
    }
    suspend fun save(page:FeedPage)=withContext(Dispatchers.IO) {
        runCatching {
            val bytes=page.encode().toByteArray()
            if(bytes.size>MAX_BYTES)return@runCatching
            val entry=file(page.feed)
            val stream=entry.startWrite()
            try {
                stream.write(bytes)
                entry.finishWrite(stream)
            } catch(error:Exception) {
                entry.failWrite(stream)
            }
        }
        Unit
    }
}
