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
    private val prefs = context.getSharedPreferences("kazumi", Context.MODE_PRIVATE)
    private val catalogCache = context.getSharedPreferences("directories", Context.MODE_PRIVATE)
    private val resolver = context.contentResolver
    private val media = context.filesDir.resolve("imports")

    // Some providers grant temporary access only. Never copy without consent.
    suspend fun importCopies(show: Show, changes: Map<Int,Source?>) {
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
    fun source(id: Int, n: Int) = item("source:$id:$n")?.let(Source::read)
    fun bound(id: Int) = prefs.all.keys.filter { it.startsWith("source:$id:") }
        .mapNotNull { it.substringAfterLast(':').toIntOrNull() }.sorted()
    fun history() = shows.mapNotNull { s -> latest(s.id)?.let { s to it } }.sortedByDescending { it.second.updated }

    private fun remember(show: Show) {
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
    fun bind(show: Show, changes: Map<Int,Source?>) {
        val id = show.id
        val old = changes.keys.mapNotNull { source(id,it)?.uri }.toSet()
        val retained = resolver.persistedUriPermissions.map { it.uri.toString() }.toSet()
        val acquired = mutableListOf<String>()
        try {
            changes.values.filterNotNull().map { it.uri }.distinct()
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
        changes.forEach { (n,source) -> editor.putString("source:$id:$n",source?.json()?.toString()) }
        editor.apply()
        val inUse = prefs.all.filterKeys { it.startsWith("source:") }.values
            .map { JSONObject(it as String).getString("uri") }.toSet()
        (old-inUse).forEach {
            if (it.startsWith("content:")) release(it)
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
    fun cache(id: Int, items: List<Episode>) {
        if (items.isEmpty()) return
        val json = JSONArray()
        items.forEach { json.put(it.json()) }
        catalogCache.edit().putString("eps:$id",json.toString()).apply()
    }
}
