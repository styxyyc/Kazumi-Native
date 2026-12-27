package net.kazumi.mobile

import android.content.Context
import androidx.compose.runtime.*
import org.json.JSONObject

internal class CollectionBook(context:Context,private val library:Library) {
    private val prefs=context.getSharedPreferences("kazumi",0)
    private val viewer=context.getSharedPreferences("viewer",0)
    private fun readAll()=prefs.all.filterKeys {it.startsWith("filing:")}.map { (k,v)->
        k.substringAfter(':').toInt() to Filing.read(JSONObject(v as String))
    }.toMap()
    var filings by mutableStateOf(readAll())
        private set
    var groups by mutableStateOf(prefs.getStringSet("groups",emptySet()).orEmpty().toSortedSet().toSet())
        private set
    fun info(id:Int)=filings[id] ?: Filing()
    fun set(show:Show,status:Int,lists:Set<String>){
        require(status in watchLabels)
        library.remember(show)
        val filing=Filing(status,lists,System.currentTimeMillis())
        groups=(groups+lists).toSortedSet()
        filings=filings+(show.id to filing)
        prefs.edit().putString("filing:${show.id}",filing.json().toString()).putStringSet("groups",groups).apply()
    }
    fun group(old:String?,value:String?){
        val edit=prefs.edit()
        val updated=filings.toMutableMap()
        if(old!=null){
            groups=groups-old
            for((id,filing) in filings)if(old in filing.lists){
                val item=filing.copy(lists=(filing.lists-old)+listOfNotNull(value),updated=System.currentTimeMillis())
                edit.putString("filing:$id",item.json().toString())
                updated[id]=item
            }
        }
        if(value!=null)groups=(groups+value).toSortedSet()
        edit.putStringSet("groups",groups).apply()
        filings=updated
    }
    fun snapshot():Archive {
        val raw=prefs.all
        val styles=viewer.all
        val favorites=raw["favorites"] as? Set<*> ?: emptySet<Any>()
        val marks=mutableMapOf<Int,MutableMap<Int,Mark>>()
        for((key,v) in raw){
            if(!key.startsWith("mark:"))continue
            val (_,id,ep)=key.split(':')
            marks.getOrPut(id.toInt()){mutableMapOf()}[ep.toInt()]=Mark.read(JSONObject(v as String))
        }
        val entries=raw.filterKeys {it.startsWith("show:")}.values.map {
            val show=Show.read(JSONObject(it as String))
            val id=show.id
            Entry(show,id.toString() in favorites,
                (raw["filing:$id"] as? String)?.let {s->Filing.read(JSONObject(s))} ?: Filing(),
                marks[id].orEmpty(),styles["intro$id"] as? Int ?:0,styles["outro$id"] as? Int ?:0,
                raw["portable:$id"] as? Long ?: id.toLong())
        }
        return Archive(entries,(raw["groups"] as? Set<*>)?.filterIsInstance<String>()?.toSet().orEmpty())
    }
    fun apply(plan:ImportPlan){
        val edit=prefs.edit()
        val styles=viewer.edit()
        val likes=library.favorites.toMutableSet()
        val allLists=groups+plan.groups
        for(entry in plan.updates){
            val id=entry.show.id
            if(entry.favorite)likes.add(id.toString())
            edit.putString("show:$id",entry.show.json().toString())
                .putLong("portable:$id",entry.portableId)
                .putString("filing:$id",entry.filing.json().toString())
            for((ep,mark) in entry.marks)edit.putString("mark:$id:$ep",mark.json().toString())
            entry.marks.values.maxByOrNull {it.updated}?.let {edit.putString("last:$id",it.json().toString())}
            styles.putInt("intro$id",entry.intro).putInt("outro$id",entry.outro)
        }
        styles.apply()
        edit.putStringSet("favorites",likes).putStringSet("groups",allLists).apply()
        groups=allLists.toSortedSet()
        filings=readAll()
        library.reload()
    }
}

internal data class FileRow(val show:Show,val episode:Int,val source:Source)
