package net.kazumi.mobile

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

internal val watchLabels=linkedMapOf(0 to "未追番",3 to "在看",1 to "想看",2 to "看完",4 to "搁置",5 to "抛弃")

internal data class Filing(val status:Int=0,val lists:Set<String> = emptySet(),val updated:Long=0L) {
    fun json()=JSONObject().put("shelf",status).put("groups",JSONArray(lists.toList())).put("updated",updated)
    companion object {
        fun read(item:JSONObject):Filing {
            val names=item.optJSONArray("groups") ?:JSONArray()
            return Filing(item.optInt("shelf"),(0 until names.length()).map {names.getString(it)}.toSet(),item.optLong("updated"))
        }
    }
}

internal data class Entry(
    val show:Show,val favorite:Boolean=false,val filing:Filing=Filing(),
    val marks:Map<Int,Mark> = emptyMap(),val intro:Int=0,val outro:Int=0,
    val portableId:Long=show.id.toLong()
) {
    val meaningful get()=favorite || filing.status!=0 || filing.lists.isNotEmpty() || marks.isNotEmpty() || intro!=0 || outro!=0
    fun merge(incoming:Entry):Entry {
        val combined=marks.toMutableMap()
        for((n,mark) in incoming.marks)if((combined[n]?.updated ?: -1L)<mark.updated)combined[n]=mark
        return copy(favorite=favorite || incoming.favorite,filing=Filing(
            filing.status.takeUnless {it==0} ?: incoming.filing.status,
            filing.lists+incoming.filing.lists,maxOf(filing.updated,incoming.filing.updated)),
            marks=combined,intro=intro.takeUnless {it==0} ?: incoming.intro,
            outro=outro.takeUnless {it==0} ?: incoming.outro)
    }
}

internal data class ImportPlan(val updates:List<Entry>,val groups:Set<String>,val added:Int,val skipped:Int,val marks:Int)

internal data class Archive(val entries:List<Entry>,val groups:Set<String>) {
    // Only the v1 catalog/collection fields are portable. Documents, rules and URLs are not.
    fun encode(includePrivate:Boolean):String {
        val items=JSONObject()
        for(e in entries){
            if(!e.meaningful || (!includePrivate && e.portableId<0))continue
            val s=e.show
            val show=JSONObject().put("id",e.portableId).put("title",s.title).put("original",s.original)
                .put("episodeCount",s.count).put("date",s.year).put("summary",s.summary)
                .put("format","").put("tags",JSONArray())
            s.score.toDoubleOrNull()?.takeIf { it in 0.1..10.0 }?.let {show.put("score",it)}
            val progress=JSONObject()
            for((n,m) in e.marks)progress.put(n.toString(),JSONObject().put("episode",n)
                .put("elapsed",m.time/1000.0).put("duration",m.duration/1000.0)
                .put("completed",m.completed).put("updated",m.updated))
            val entry=e.filing.json().put("show",show).put("favorite",e.favorite)
                .put("progress",progress).put("intro",e.intro).put("outro",e.outro)
                .put("links",JSONObject()).put("files",JSONObject())
            if(e.filing.status==0)entry.remove("shelf")
            items.put(e.portableId.toString(),entry)
        }
        return JSONObject().put("version",1).put("entries",items).put("groups",JSONArray(groups.toList()))
            .put("searches",JSONArray()).toString().also { require(it.toByteArray().size<=MAX_BYTES) }
    }

    fun plan(other:Archive):ImportPlan {
        val byId=entries.associateBy {it.portableId}
        val ids=entries.mapTo(mutableSetOf()){it.show.id}
        var id=-1
        var added=0
        var skipped=0
        var changes=0
        val updates=mutableListOf<Entry>()
        for(incoming in other.entries){
            val local=byId[incoming.portableId]
            if(local!=null && incoming.portableId<0 && local.show.title!=incoming.show.title){
                skipped++ // Independent private libraries can reuse negative IDs.
                continue
            }
            val entry=if(local!=null)local.merge(incoming) else {
                added++
                val dest=if(incoming.portableId>0)incoming.show.id else if(incoming.portableId in -1000000L..-1L && incoming.portableId.toInt() !in ids) incoming.portableId.toInt() else {
                    while(id in ids)id--
                    id
                }
                ids+=dest
                incoming.copy(show=incoming.show.copy(id=dest))
            }
            if(entry!=local){
                changes+=entry.marks.count{ (n,m)->local?.marks?.get(n)!=m }
                updates+=entry
            }
        }
        return ImportPlan(updates,other.groups-groups,added,skipped,changes)
    }

    companion object {
        const val MAX_BYTES=8 shl 20
        private fun names(a:JSONArray):Set<String>{
            require(a.length()<=1000)
            return (0 until a.length()).map {
                (a.get(it) as String).trim().also { name->require(name.length in 1..180 && name.none(Char::isISOControl)) }
            }.toSet()
        }
        private fun date(item:JSONObject,max:Long)=item.getDouble("updated").also {require(it in 0.0..max.toDouble())}.toLong()
        private fun number(item:JSONObject,key:String,limit:Int):Int{
            val value=item.getDouble(key)
            require(value in 0.0..limit.toDouble() && value.toInt().toDouble()==value)
            return value.toInt()
        }
        private fun millis(item:JSONObject,key:String)=
            kotlin.math.round(item.getDouble(key).also {require(it in 0.0..999999999.0)}*1000).toLong()
        fun decode(text:String,now:Long=System.currentTimeMillis()):Archive{
            require(text.toByteArray().size<=MAX_BYTES)
            checkJsonBounds(text)
            val root=JSONObject(text)
            require(number(root,"version",100)==1)
            val groups=names(root.getJSONArray("groups")).toMutableSet()
            val rows=root.getJSONObject("entries")
            require(rows.length()<=5000)
            val entries=mutableListOf<Entry>()
            val newest=now+604800000
            for(key in rows.keys()){
                val id=key.toLong()
                require(id.toString()==key && id!=0L && id<=Int.MAX_VALUE)
                val row=rows.getJSONObject(key)
                val source=row.getJSONObject("show")
                require(source.get("id").toString()==key)
                val title=(source.get("title") as String).trim()
                require(title.length in 1..1000)
                val count=if(source.isNull("episodeCount"))0 else number(source,"episodeCount",100000).coerceAtMost(5000)
                val score=source.optDouble("score",0.0)
                val show=Show(if(id<0)-1 else id.toInt(),title,source.text("original").take(1000),"",count,
                    source.text("date").take(4),if(score in .1..10.0)String.format(Locale.US,"%.1f",score) else "",source.text("summary").take(4500))
                val shelf=if(row.isNull("shelf"))0 else number(row,"shelf",5)
                val lists=names(row.getJSONArray("groups"))
                groups+=lists
                require(groups.size<=1000)
                val filing=Filing(shelf,lists,date(row,newest))
                val progress=row.getJSONObject("progress")
                val marks=mutableMapOf<Int,Mark>()
                for(k in progress.keys()){
                    val m=progress.getJSONObject(k)
                    val n=number(m,"episode",5000)
                    require(n>0 && n.toString()==k)
                    val duration=millis(m,"duration")
                    val elapsed=millis(m,"elapsed")
                    marks[n]=Mark(n,if(duration>0)minOf(duration,elapsed) else elapsed,duration,
                        date(m,newest),m.get("completed") as Boolean)
                }
                val entry=Entry(show,row.get("favorite") as Boolean,filing,marks,
                    number(row,"intro",3600).coerceAtMost(180),number(row,"outro",3600).coerceAtMost(180),id)
                if(entry.meaningful)entries+=entry
            }
            return Archive(entries,groups)
        }
    }
}
