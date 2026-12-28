package net.kazumi.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.LocalDate
import kotlinx.coroutines.CancellationException

internal fun premieres(items:List<Show>,today:LocalDate)=items.mapNotNull {show->
    val date=runCatching {LocalDate.parse(show.premiere)}.getOrNull()
    if(date==null || date>today)null else show
}.sortedByDescending {it.premiere}.distinctBy {it.id}

@Composable
internal fun PremiereDate(show:Show){
    Text(show.premiere.replace("-",".")+" 开播",color=Muted,fontSize=12.sp)
}

@Composable
internal fun ExploreGrid(s:Session,name:String){
    val latest=name=="最新上架"
    val popular=name=="热门动画"
    val quarter=Quarter.from(s.date)
    var limit by rememberSaveable(s.refresh){mutableIntStateOf(24)}
    var failed by remember(s.refresh){mutableStateOf(false)}
    var retry by remember {mutableIntStateOf(0)}
    val list=mutableListOf<Show>()
    var page=1
    if(popular){
        list.addAll(s.popular.orEmpty())
        while(s.morePopular.containsKey(page) && s.morePopular[page]!!.isNotEmpty()){
            list.addAll(s.morePopular.getValue(page++))
        }
    }else{
        list.addAll(s.season.orEmpty())
        if(latest)while(page<=40){
            val previous=s.archives[quarter.move(-page)] ?: break
            if(previous.isEmpty())break
            list.addAll(previous)
            page++
        }
    }
    val all=if(latest)premieres(list,s.date) else list.distinctBy {it.id}
    val shown=all.take(limit)
    val more=when {
        shown.size<all.size -> true
        popular -> page !in s.morePopular && page*24<=10000
        latest -> page<=40 && quarter.move(-page) !in s.archives
        else -> false
    }
    val state=rememberLazyGridState()
    val afterViewport by remember(state){derivedStateOf {
        (state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1)+1
    }}
    if(!state.isScrollInProgress && afterViewport>0)WarmPosters(shown.drop(afterViewport))
    val nearEnd by remember(state,shown.size){derivedStateOf {
        shown.isEmpty() || (state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1)>=shown.size-6
    }}
    LaunchedEffect(nearEnd,page,limit,retry,s.refresh,all.size){
        if(!nearEnd || !more || failed)return@LaunchedEffect
        if(shown.size<all.size){limit+=24;return@LaunchedEffect}
        try {
            if(popular){
                val known=all.mapTo(hashSetOf()){it.id}
                val rows=s.catalog.popular(page*24).filter {it.id !in known}
                s.morePopular[page]=rows
            }else{
                val q=quarter.move(-page)
                val cached=s.catalog.snapshots.archive(q)
                s.archives[q]=cached ?: s.catalog.seasonal(q).also {s.catalog.snapshots.saveArchive(q,it)}
            }
        }catch(e:CancellationException){throw e}
        catch(_:Exception){failed=true}
    }
    LazyVerticalGrid(GridCells.Fixed(LocalPosterColumns.current),state=state,
        contentPadding=PaddingValues(16.dp,6.dp,16.dp,104.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(16.dp)){
        items(shown,key={it.id}){show->
            Column {
                Tile(show,s,Modifier.fillMaxWidth())
                if(latest)PremiereDate(show)
            }
        }
        item(span={GridItemSpan(maxLineSpan)}){
            when {
                failed -> TextButton({failed=false;retry++}){Text("重新加载")}
                more -> LinearProgressIndicator(Modifier.fillMaxWidth())
                else -> Text(if(latest)"已浏览至最早收录季度" else if(popular)"已显示全部热门动画" else "本季共 ${all.size} 部",color=Muted)
            }
        }
    }
}
