package net.kazumi.mobile

import android.content.Context
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.ensureActive
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject

class Library(context: Context) {
    internal val reminders=ReminderBook(context.applicationContext)
    private val prefs = context.getSharedPreferences("kazumi", Context.MODE_PRIVATE)
    private val catalogCache = context.getSharedPreferences("directories", Context.MODE_PRIVATE)
    private val resolver = context.contentResolver
    private val media = context.filesDir.resolve("imports")

    // Some providers grant temporary access only. Never copy without consent.
    suspend fun importCopies(show: Show, changes: Map<Int,Source?>):Map<Int,Source> {
        val created = mutableListOf<File>()
        try {
            val copies = withContext(Dispatchers.IO) {
                media.mkdirs()
                changes.mapValues { (_, entry) ->
                    val original = requireNotNull(entry)
                    val uri = Uri.parse(original.uri)
                    require(uri.scheme == "content")
                    val target = File.createTempFile("video-", ".media", media)
                    created.add(target)
                    requireNotNull(resolver.openInputStream(uri)).use { input ->
                        target.outputStream().use { output ->
                            val buffer = ByteArray(128*1024)
                            while (true) {
                                ensureActive()
                                val size = input.read(buffer)
                                if (size < 0) break
                                output.write(buffer,0,size)
                            }
                        }
                    }
                    check(target.length() > 0)
                    Source(Uri.fromFile(target).toString(),original.name)
                }
            }
            bind(show,copies)
            return copies
        } catch (e: Exception) {
            created.forEach { it.delete() }
            throw e
        }
    }
    private fun item(key: String) = prefs.getString(key,null)?.let { JSONObject(it) }
    private fun list() = prefs.all.filterKeys { it.startsWith("show:") }.values
        .map { Show.read(JSONObject(it as String)) }
    var shows by mutableStateOf(list())
        private set
    var favorites by mutableStateOf(prefs.getStringSet("favorites",emptySet()).orEmpty().toSet())
        private set
    var revision by mutableStateOf(0)
        private set
    fun latest(id: Int) = item("last:$id")?.let(Mark::read)
    fun mark(id: Int, n: Int) = item("mark:$id:$n")?.let(Mark::read)
    var rules by mutableStateOf(JSONArray(prefs.getString("rules","[]")).rows().map {
        StoredRule.read(it)
    })
        private set
    var auto by mutableStateOf(prefs.getBoolean("auto",true))
        private set
    internal fun autoLookup(show:Show,n:Int,tried:Set<String> = emptySet())=AutoLookup(show,n,enabledInOrder(rules,prefs.getString("lastRule",null)),tried)
    internal fun rememberRule(source:Source){
        source.ref()?.text("id")?.let { prefs.edit().putString("lastRule",it).apply() }
    }
    fun automatic(value:Boolean) {
        auto=value
        prefs.edit().putBoolean("auto",value).apply()
    }
    internal val directRules by lazy {
        listOf("mdzy","guangsu").map {file->
            Rule(JSONObject(context.assets.open("$file.json").bufferedReader().use {it.readText()}))
        }
    }
    internal fun hasNewDirect()=directRules.any {r->rules.none {it.rule.name.equals(r.name,true)}}
    internal fun installNew(batch:List<Rule>):Int {
        val next=mergeNewRules(rules,batch)
        val count=next.size-rules.size
        if(count>0)configure(next)
        return count
    }
    fun configure(entries:List<StoredRule>) {
        val array=JSONArray()
        entries.forEach { array.put(it.json()) }
        rules=entries
        val edit=prefs.edit().putString("rules",array.toString())
        prefs.all.keys.filter { it.startsWith("source:") }.forEach { k ->
            val (_,i,n)=k.split(":")
            val keep=all(i.toInt(),n.toInt()).filter { candidate ->
                val ref=candidate.ref()
                ref==null || entries.any { it.id==ref.text("id") || it.previous?.id==ref.text("id") }
            }
            write(edit,k,keep)
        }
        edit.apply()
        revision++
    }
    fun all(id:Int,n:Int):List<Source> {
        val k="source:$id:$n"
        return listOfNotNull(item(k)?.let(Source::read))+
            JSONArray(prefs.getString("extra:$k","[]")).rows().map(Source::read)
    }
    fun active(id:Int,n:Int)=all(id,n).filter { source ->
        val ref=source.ref()
        ref==null || rules.any { it.enabled && it.id==ref.text("id") }
    }
    fun source(id:Int,n:Int)=active(id,n).firstOrNull()
    private fun write(edit:android.content.SharedPreferences.Editor,k:String,entries:List<Source>) {
        edit.putString(k,entries.firstOrNull()?.json()?.toString())
        val array=JSONArray()
        entries.drop(1).forEach {array.put(it.json())}
        edit.putString("extra:$k",if(array.length()>0) array.toString() else null)
    }
    fun prefer(id:Int,n:Int,entry:Source) {
        val list=all(id,n)
        if(entry !in list || list.firstOrNull()==entry) return
        val edit=prefs.edit()
        write(edit,"source:$id:$n",listOf(entry)+(list-entry))
        edit.apply()
        revision++
    }
    suspend fun resolve(source:Source):String {
        val ref=source.ref() ?: return source.uri
        val rule=rules.single {it.enabled && it.id==ref.text("id")}.rule
        val clip=rule.clips(ref.text("token")).single {
            it.road==ref.text("road") && it.label==ref.text("label")
        }
        return rule.media(clip)
    }
    internal fun localFiles():List<FileRow>{
        val index=shows.associateBy {it.id}
        return prefs.all.keys.asSequence().filter { it.startsWith("source:") }.flatMap {key->
            val (_,id,n)=key.split(":")
            val show=index[id.toInt()] ?: return@flatMap emptySequence()
            val episode=n.toInt()
            all(show.id,episode).asSequence()
                .filter {it.uri.startsWith("content:") || it.uri.startsWith("file:")}
                .map {FileRow(show,episode,it)}
        }.sortedWith(compareBy<FileRow>{it.show.title}.thenBy{it.episode}).toList()
    }

    internal fun boundShows()=prefs.all.keys.asSequence().filter {it.startsWith("source:")}
        .mapNotNull {it.substringAfter(':').substringBefore(':').toIntOrNull()}.toHashSet()

    fun bound(id: Int) = prefs.all.keys.filter { it.startsWith("source:$id:") }
        .mapNotNull { it.substringAfterLast(':').toIntOrNull() }.sorted()
    fun continueAt(show:Show,m:Mark):Mark? {
        if(!m.completed)return m
        val next=m.episode+1
        if(next>5000 || source(show.id,next)==null)return null
        val saved=mark(show.id,next)
        return if(saved?.completed==true)null else saved ?:Mark(next,0L,0L,m.updated,false)
    }
    fun continuations()=history().mapNotNull{(work,last)->continueAt(work,last)?.let{work to it}}
    fun history() = shows.mapNotNull { s -> latest(s.id)?.let { s to it } }.sortedByDescending { it.second.updated }

    fun updatePrivate(show:Show) {
        require(show.id<0 && shows.any { it.id==show.id })
        remember(show)
    }
    internal val book=CollectionBook(context, this)
    internal fun reload(){
        favorites=prefs.getStringSet("favorites",emptySet()).orEmpty().toSet()
        shows=list()
        revision++
    }
    internal fun clearHistory(id:Int?=null){
        val edit=prefs.edit()
        for(k in prefs.all.keys)if(k.startsWith("mark:") || k.startsWith("last:")){
            if(id==null || k.split(':')[1]==id.toString())edit.remove(k)
        }
        edit.apply()
        revision++
    }
    internal fun setFinished(show:Show,n:Int,finished:Boolean){
        val m=mark(show.id,n)
        save(show,n,m?.time ?: 0L,m?.duration ?: 0L,finished)
        revision++
    }
    internal fun newPrivateId():Int{
        val ids=shows.mapTo(hashSetOf()) {it.id.toLong()}
        ids+=prefs.all.filterKeys {it.startsWith("portable:")}.values.filterIsInstance<Long>()
        var id=-1
        while(id.toLong() in ids)id--
        return id
    }
    internal fun remember(show: Show) {
        if (shows.firstOrNull { it.id == show.id } == show) return
        prefs.edit().putString("show:" + show.id,show.json().toString()).apply()
        shows = listOf(show) + shows.filterNot { it.id == show.id }
    }
    fun toggle(show: Show) {
        remember(show)
        val key = show.id.toString()
        favorites = if (key in favorites) favorites-key else favorites+key
        prefs.edit().putStringSet("favorites",favorites).apply()
    }
    fun save(show: Show, n: Int, time: Long, duration: Long, ended: Boolean) {
        remember(show)
        val data = Mark(n,time.coerceAtLeast(0),duration.coerceAtLeast(0),System.currentTimeMillis(),ended)
            .json().toString()
        val id = show.id
        prefs.edit().putString("mark:$id:$n",data).putString("last:$id",data).apply()
    }
    fun describe(uri: Uri): Source {
        require(uri.scheme == "content")
        val name = resolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
        return Source(uri.toString(),name ?: "本地视频")
    }

    // Retain read access only to the documents confirmed in the preview.
    fun bind(show: Show, changes: Map<Int,Source?>, remove:Source?=null) {
        val id = show.id
        val old = changes.keys.flatMap { all(id,it) }.map { it.uri }.toSet()
        val retained = resolver.persistedUriPermissions.map { it.uri.toString() }.toSet()
        val acquired = mutableListOf<String>()
        try {
            changes.values.filterNotNull().map { grantKey(it.uri) }.distinct()
                .filter { it.startsWith("content:") && it !in retained }.forEach {
                    resolver.takePersistableUriPermission(Uri.parse(it),Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    acquired.add(it)
                }
        } catch (e: Exception) {
            acquired.forEach { release(it) }
            throw e
        }
        remember(show)
        val editor = prefs.edit()
        changes.forEach { (n,source) ->
            val list=all(id,n)
            val next=if(source==null) list.filterNot {it==(remove ?: this.source(id,n))}
                else (list+source).distinctBy {it.uri}
            write(editor,"source:$id:$n",next)
        }
        editor.apply()
        val inUse = prefs.all.keys.filter {it.startsWith("source:")}.flatMap {
            val (_,i,n)=it.split(":")
            all(i.toInt(),n.toInt()).map {src -> src.uri}
        }.toSet()
        val permissions=inUse.map(::grantKey).toSet()
        (old-inUse).forEach {
            if (it.startsWith("content:") && grantKey(it) !in permissions) release(grantKey(it))
            if (it.startsWith("file:")) {
                val file = File(requireNotNull(Uri.parse(it).path))
                if (file.parentFile == media && file.name.startsWith("video-")) file.delete()
            }
        }
        revision++
    }

    private fun release(uri: String) {
        runCatching { resolver.releasePersistableUriPermission(Uri.parse(uri),Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    }
    fun directory(id: Int) = catalogCache.getString("eps:$id",null)?.let {
        JSONArray(it).rows().map(Episode::read)
    }.orEmpty()
    fun freshDirectory(id:Int)=recentlyLoaded(catalogCache.getLong("loaded:$id",0),System.currentTimeMillis(),30)
    fun cache(id: Int, items: List<Episode>) {
        if (items.isEmpty()) return
        val json = JSONArray()
        items.forEach { json.put(it.json()) }
        catalogCache.edit().putString("eps:$id",json.toString()).putLong("loaded:$id",System.currentTimeMillis()).apply()
    }
}
