package net.kazumi.mobile

import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import androidx.compose.runtime.*
import androidx.media3.common.*
import kotlinx.coroutines.*
import java.io.File

internal data class TrackOption(val key:String,val language:String,val label:String,
                                val supported:Boolean,val selected:Boolean,val override:TrackSelectionOverride)

internal fun Tracks.options(type:Int):List<TrackOption> = buildList {
    val count=mutableMapOf<String,Int>()
    for(group in groups.filter { it.type==type }){
        for(index in 0 until group.length){
            val format=group.getTrackFormat(index)
            val lang=format.language.orEmpty()
            val name=format.label.orEmpty()
            val stem="track|$lang|$name|"
            val order=(count[stem] ?: 0)+1
            count[stem]=order
            val language=if(lang.isBlank() || lang=="und") "" else java.util.Locale.forLanguageTag(lang).getDisplayLanguage(java.util.Locale.SIMPLIFIED_CHINESE)
            val codec=when(val mime=format.sampleMimeType){
                "audio/mp4a-latm" -> "AAC"
                "application/x-media3-cues" -> ""
                else -> mime?.substringAfterLast('/').orEmpty()
            }
            val title=listOf(name,language,codec,
                if(format.channelCount>0)"${format.channelCount} 声道" else "").filter{it.isNotBlank()}.distinct().joinToString(" · ").ifEmpty { "未标注语言" }
            add(TrackOption(stem+order,lang,"${size+1}   $title",group.isTrackSupported(index),group.isTrackSelected(index),
                TrackSelectionOverride(group.mediaTrackGroup,index)))
        }
    }
}

internal fun Player.choose(type:Int,mode:String,options:List<TrackOption>){
    val picker=trackSelectionParameters.buildUpon().clearOverridesOfType(type)
        .setTrackTypeDisabled(type,mode=="off" || mode=="file")
    val match=options.find { it.supported && it.key==mode }
        ?: options.find {mode.startsWith("lang|") && it.supported && it.language==mode.substringAfter('|')}
    if(match!=null)picker.setOverrideForType(match.override)
    val changed=picker.build()
    if(changed!=trackSelectionParameters)trackSelectionParameters=changed
}

internal class TextLayers(context:Context,val showId:Int,val episode:Int) {
    private val prefs=context.getSharedPreferences("text-layers",0)
    private val directory=File(context.filesDir,"overlays")
    private val resolver=context.contentResolver
    private val appFlags=context.applicationInfo.flags
    private val key="$showId:$episode:"
    private val captionFile=file(episode,false)
    private val bulletFile=file(episode,true)
    private fun file(ep:Int,comments:Boolean)=AtomicFile(File(directory,"${showId}_${ep}."+if(comments)"comments" else "captions"))
    private fun getChoice(type:String)=prefs.getString(key+type,null) ?: prefs.getString("$showId:$type","auto")!!
    var audio by mutableStateOf(getChoice("audio"))
        private set
    var text by mutableStateOf(getChoice("text"))
        private set
    var captions by mutableStateOf<Captions?>(null)
        private set
    var bullets by mutableStateOf(emptyList<Bullet>())
        private set
    var font by mutableIntStateOf(prefs.getInt("font",18))
    var shade by mutableStateOf(prefs.getBoolean("shade",true))
    var captionDelay by mutableIntStateOf(prefs.getInt(key+"delay",0))
    var enabled by mutableStateOf(prefs.getBoolean(key+"enabled",true))
    var commentDelay by mutableIntStateOf(prefs.getInt(key+"commentDelay",0))
    var rows by mutableIntStateOf(prefs.getInt("rows",4))
    var size by mutableIntStateOf(prefs.getInt("size",16))
    var opacity by mutableIntStateOf(prefs.getInt("opacity",90))
    var duration by mutableIntStateOf(prefs.getInt("duration",7))
    var hideFixed by mutableStateOf(prefs.getBoolean("hideFixed",false))
    var block by mutableStateOf(prefs.getString("block","")!!)
    var status by mutableStateOf("")
    var working by mutableStateOf(false)
    var charset by mutableStateOf("自动")

    fun select(isAudio:Boolean,mode:String,language:String=""){
        val type=if(isAudio)"audio" else "text"
        val edit=prefs.edit().putString(key+type,mode)
        if(mode!="file" && mode!="off"){
            // Other episodes inherit a language preference, never an ordinal from a different file.
            val fallback=when {
                language.isNotBlank() && language!="und" -> "lang|$language"
                mode=="off" -> "off"
                else -> "auto"
            }
            edit.putString("$showId:$type",fallback)
        }
        edit.apply()
        if(isAudio)audio=mode else text=mode
    }

    fun saveStyle(){
        prefs.edit().putInt("font",font).putBoolean("shade",shade)
            .putInt(key+"delay",captionDelay).putInt(key+"commentDelay",commentDelay).putBoolean(key+"enabled",enabled)
            .putInt("rows",rows).putInt("size",size).putInt("duration",duration).putInt("opacity",opacity)
            .putBoolean("hideFixed",hideFixed).putString("block",block).apply()
    }

    suspend fun restore(){
        working=true
        try {
            captions=withContext(Dispatchers.IO){
                if(!captionFile.baseFile.exists())null else runCatching {
                    TimedText.captions(captionFile.openRead().use {it.limited(12 shl 20)}.decodeToString())
                }.getOrNull()
            }
            bullets=withContext(Dispatchers.IO){
                if(!bulletFile.baseFile.exists())emptyList() else runCatching {
                    TimedText.comments(bulletFile.openRead().use {it.limited(12 shl 20)}.decodeToString())
                }.getOrDefault(emptyList())
            }
            if(text=="file" && captions==null){
                text="auto"
                status="未能恢复本集外挂字幕，请重新导入"
            }
        }finally{working=false}
    }

    fun remove(comments:Boolean){
        if(comments){
            bulletFile.delete()
            bullets=emptyList()
            commentDelay=0
        }else{
            captionFile.delete()
            captions=null
            if(text=="file")select(false,"auto")
            captionDelay=0
        }
        saveStyle()
        status="已移除本集副本，原文件不变"
    }

    suspend fun importFiles(targets:List<Pair<Int,Uri>>,comments:Boolean){
        if(working)return
        working=true
        var ok=0
        val encoding=if(comments)"自动" else charset
        try{
            for((ep,uri) in targets){
                currentCoroutineContext().ensureActive()
                val success=withContext(Dispatchers.IO){
                    runCatching {
                        val limit=(if(comments) 6 else 4) shl 20
                        val bytes=requireNotNull(resolver.openInputStream(uri)).use { it.limited(limit) }
                        val content=decodeText(bytes,encoding)
                        if(comments)TimedText.comments(content) else TimedText.captions(content)
                        val normalized=content.toByteArray()
                        require(normalized.size<=(12 shl 20))
                        directory.mkdirs()
                        val target=file(ep,comments)
                        val stream=target.startWrite()
                        try {
                            stream.write(normalized)
                            target.finishWrite(stream)
                        }catch(e:Exception){target.failWrite(stream);throw e}
                    }.onFailure { failure ->
                        val cause=failure.cause ?: failure
                        val problem=cause.javaClass.simpleName
                        if((android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE and appFlags)!=0)
                            android.util.Log.w("KazumiTracks",problem+" "+cause.stackTrace.take(8).joinToString(" < "))
                    }.isSuccess
                }
                if(!success)continue
                ok++
                val prefix="$showId:$ep:"
                if(comments){
                    enabled=true
                    commentDelay=0
                    saveStyle()
                }else {
                    prefs.edit().putString(prefix+"text","file").putInt(prefix+"delay",0).apply()
                    if(ep==episode){text="file";captionDelay=0}
                }
            }
            if(ok>0)restore()
            status=if(ok==0)"导入失败，请检查格式、编码和文件大小" else "已导入 $ok 份"+if(ok<targets.size)"，另有 ${targets.size-ok} 份失败" else ""
        }finally{working=false}
    }


}
