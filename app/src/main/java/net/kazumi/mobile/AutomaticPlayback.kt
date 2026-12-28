package net.kazumi.mobile

import androidx.compose.runtime.*
import androidx.compose.material3.*
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.text.Normalizer
import java.util.Locale

internal data class AutoPick(val entry:StoredRule,val hit:Hit,val road:List<Clip>,val clip:Clip){
    val source=binding(entry,hit,clip)
    fun bindings(n:Int,count:Int,existing:Set<Int>)=
        episodeMap(road,clip,n,count,existing).mapValues {binding(entry,hit,it.value)}
}

internal fun autoPicks(entry:StoredRule,hit:Hit,clips:List<Clip>,n:Int):List<AutoPick> =
    clips.groupBy {it.road}.values.mapNotNull { road ->
        val target=road.singleOrNull {it.number==n} ?:return@mapNotNull null
        AutoPick(entry,hit,road,target)
    }

internal fun exactTitle(text:String)=Normalizer.normalize(text,Normalizer.Form.NFKC)
    .lowercase(Locale.ROOT).filterNot {it.isWhitespace()}

internal fun enabledInOrder(rules:List<StoredRule>,last:String?)=rules.filter{it.enabled}
    .distinctBy {it.id}.sortedWith(compareByDescending<StoredRule>{it.id==last}
        .thenBy {it.rule.raw.optBoolean("useWebview")})

internal class AutoLookup(val show:Show,val n:Int,val entries:List<StoredRule>,val tried:Set<String> = emptySet()){
    val picks=mutableStateListOf<AutoPick>()
    val hits=mutableListOf<Hit>()
    var finished by mutableStateOf(false)
    var accepted by mutableStateOf(false)
    var checked by mutableIntStateOf(0)
    var failures=0

    suspend fun search(){
        if(show.id<=0 || n !in 1..5000){finished=true;return}
        val limit=Semaphore(4)
        withTimeoutOrNull(25_000){
            coroutineScope {
                entries.mapIndexed {i,entry-> launch {
                    if(i>0)delay(200)
                    limit.withPermit {
                        try {
                            withTimeoutOrNull(10_000) checkRule@{
                                val found=entry.rule.find(show.firstArcSeries() ?: show.title).ifEmpty {
                                    if(show.original.isNotBlank() && exactTitle(show.original)!=exactTitle(show.title))
                                        entry.rule.find(show.original) else emptyList()
                                }
                                hits.addAll(found)
                                val match=uniqueHit(show,found) ?:return@checkRule
                                val clips=entry.rule.clips(match.token)
                                picks.addAll(autoPicks(entry,match,clips,n).filterNot {it.source.uri in tried})
                            } ?: run {failures++}
                        }catch(cancel:CancellationException){throw cancel}
                        catch(_:Exception){failures++}
                        finally {checked++}
                    }
                }}
            }
        }
        finished=true
    }
}

@Composable
internal fun AutomaticPlayback(s:Session,lookup:AutoLookup){
    val state by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val foreground=state.isAtLeast(Lifecycle.State.RESUMED)
    LaunchedEffect(lookup,lookup.accepted){
        if(!lookup.accepted)lookup.search()
    }
    fun manual(){
        s.playing=false
        s.sourceDialog=true
        s.rulePage="search"
    }
    LaunchedEffect(lookup,lookup.finished,foreground){
        if(foreground && lookup.finished && lookup.picks.isEmpty())manual()
    }
    if(lookup.picks.isEmpty()){
        MediaSheet(onDismissRequest={s.playing=false},title={Text("正在自动搜源")},
            text={Column(Modifier.fillMaxWidth().padding(vertical=12.dp)){
                Text(lookup.show.title+" · 第 "+lookup.n+" 集")
                LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical=14.dp))
                Text("已查 ${lookup.checked} / ${lookup.entries.size} 个来源",color=Muted)
            }},
            dismissButton={TextButton({s.playing=false}){Text("取消")}},
            confirmButton={TextButton({manual()}){Text("手动选源")}})
    }
}
