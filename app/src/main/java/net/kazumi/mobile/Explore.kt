package net.kazumi.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import coil.imageLoader
import coil.request.ImageRequest
import androidx.compose.ui.platform.LocalContext
import java.time.LocalDate
import kotlinx.coroutines.CancellationException

internal val Quarter.archiveTitle get()="${year} 年"+listOf("冬季","春季","夏季","秋季")[number-1]+"精选"

internal fun upcomingRows(date:LocalDate,week:Map<Int,List<Show>>,seen:Set<Int>):Map<String,List<Show>> {
    val used=seen.toMutableSet()
    return buildMap {
        for(i in 1L..6L){
            val day=date.plusDays(i).dayOfWeek.value
            val list=week[day].orEmpty().filter {it.id>0 && used.add(it.id)}
            val label=if(i==1L)"明日放送" else "周"+"一二三四五六日"[day-1]+"放送"
            if(list.isNotEmpty())put(label,list)
        }
    }
}

internal fun LazyListScope.posterRows(s:Session,name:String,shows:List<Show>,columns:Int){
    shows.chunked(columns).forEachIndexed {index,row->
        item(key="$name-$index"){
            Row(Modifier.fillMaxWidth().padding(horizontal=17.dp,vertical=8.dp),
                horizontalArrangement=Arrangement.spacedBy(12.dp)){
                for(show in row)Tile(show,s,Modifier.weight(1f))
                repeat(columns-row.size){Spacer(Modifier.weight(1f))}
            }
        }
    }
}

@Composable
internal fun WarmPosters(shows:List<Show>){
    val context=LocalContext.current
    val images=shows.map {it.image}.filter {it.isNotBlank()}.distinct().take(4)
    LaunchedEffect(images){
        kotlinx.coroutines.delay(350)
        for(image in images){
            val urls=artworkChoices(image,false,artworkRoute.preferMirror())
            if(urls.none {it.startsWith("https://wsrv.nl/")})continue
            context.imageLoader.execute(ImageRequest.Builder(context).data(urls.first())
                .diskCacheKey("cover-v2:${urls.first()}").size(360,514).build())
        }
    }
}

@Composable
internal fun ArchiveLoader(s:Session,q:Quarter){
    LaunchedEffect(q){
        try {
            val cached=s.catalog.snapshots.archive(q)
            val titles=cached ?: s.catalog.seasonal(q).also {s.catalog.snapshots.saveArchive(q,it)}
            s.archives[q]=titles
        } catch(e:CancellationException){throw e}
        catch(_:Exception){s.archives[q]=emptyList()}
    }
    LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal=18.dp,vertical=16.dp))
}
