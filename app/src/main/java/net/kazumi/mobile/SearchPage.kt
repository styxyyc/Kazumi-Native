package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*

import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import org.json.JSONArray
import java.time.LocalDate

internal class SearchModel {
    var input by mutableStateOf("")
    var keyword by mutableStateOf("")
    var year by mutableStateOf("")
    var tag by mutableStateOf("")
    var sort by mutableStateOf("match")
    var found by mutableStateOf<List<Show>?>(null)
    var next by mutableStateOf<Int?>(null)
    var failed by mutableStateOf(false)
    var refresh by mutableIntStateOf(0)
    val spec get()=SearchSpec(keyword,year.toIntOrNull(),tag,sort)
    val filtering get()=year.isNotBlank() || tag.isNotBlank() || sort!="match"
    fun submit(word:String){
        keyword=word.trim()
        input=word
        found=null
        next=null
        failed=false
        refresh++
    }
}

private val sorts=linkedMapOf("match" to "相关","heat" to "热度","rank" to "排名","score" to "评分")
private val genres=listOf("日常","治愈","恋爱","奇幻","科幻","悬疑","冒险","运动","校园","搞笑","战斗","音乐")

@Composable
private fun Filters(model:SearchModel,apply:()->Unit,close:()->Unit){
    var tag by remember {mutableStateOf(model.tag)}
    var year by remember {mutableStateOf(model.year)}
    var order by remember {mutableStateOf(model.sort)}
    val valid=year.isBlank() || year.toIntOrNull() in 1900..LocalDate.now().year+2
    AlertDialog(onDismissRequest=close,title={Text("筛选与排序")},text={
        Column(Modifier.verticalScroll(rememberScrollState())){
            Segments(sorts.values.toList(),sorts.keys.indexOf(order)){ order=sorts.keys.elementAt(it) }
            Spacer(Modifier.height(12.dp))
            Text("题材",fontWeight=FontWeight.Bold)
            genres.chunked(4).forEach {row->
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                    row.forEach {g->
                        val active=g==tag
                        Box(Modifier.weight(1f).padding(vertical=3.dp).clip(RoundedCornerShape(12.dp))
                            .background(if(active)Teal else Mist)
                            .clickable{tag=if(active)"" else g}.heightIn(min=40.dp),contentAlignment=Alignment.Center){
                            Text(g,color=if(active)OnAccent else Ink,fontSize=14.sp)
                        }
                    }
                }
            }
            OutlinedTextField(year,{year=it.filter(Char::isDigit).take(4)},singleLine=true,
                keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),isError=!valid,
                label={ Text("年份，留空不限") },modifier=Modifier.fillMaxWidth().padding(top=10.dp))
        }
    },confirmButton={TextButton({model.year=year;model.tag=tag;model.sort=order;apply();close()},enabled=valid){Text("应用")}},
        dismissButton={TextButton({year="";tag="";order="match"}){Text("重置")}})
}

@Composable
internal fun SearchPage(s:Session){
    val context=LocalContext.current
    val prefs=remember {context.getSharedPreferences("queries",0)}
    val focus=LocalFocusManager.current
    val lib=s.library
    val local=s.localSearch
    val model=if(local)s.deviceQuery else s.onlineQuery
    val spec=model.spec
    var filter by remember {mutableStateOf(false)}
    var loadingPage by remember {mutableStateOf(false)}
    var retry by remember {mutableIntStateOf(0)}
    var history by remember {mutableStateOf(JSONArray(prefs.getString("recent","[]")).let{a->
        (0 until a.length()).map {a.getString(it)}
    })}
    fun update(items:List<String>){
        history=items
        prefs.edit().putString("recent",JSONArray(items).toString()).apply()
    }
    fun submit(word:String=model.input){
        focus.clearFocus()
        model.submit(word)
        if(!local && word.isNotBlank())update(newSearches(history,word))
    }
    var instant by remember(spec){mutableStateOf(emptyList<Show>())}
    val browsing=spec.word.isBlank() && !model.filtering
    LaunchedEffect(local,model.refresh,spec,retry){
        if(local || browsing || model.found!=null && !loadingPage)return@LaunchedEffect
        val offset=if(loadingPage)model.next ?:0 else 0
        try{
            if(offset==0 && !model.filtering && spec.word.length>=2)
                instant=kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default){s.catalog.titles.search(spec.word)}
            val result=s.catalog.page(spec,offset)
            ensureActive()
            if(spec!=model.spec)return@LaunchedEffect
            val previous=if(offset>0)model.found.orEmpty() else emptyList()
            val combined=(previous+result.works).distinctBy {it.id}
            model.found=combined
            model.next=result.next.takeIf {combined.size>previous.size}
            model.failed=false
        }catch(e:CancellationException){throw e}
        catch(_:Exception){model.failed=true}
        finally{loadingPage=false}
    }
    val fileIndex=remember(lib.shows,lib.revision,local,model.failed){
        if(local || model.failed)lib.localFiles() else emptyList()
    }
    val localRows=remember(lib.shows,lib.revision,lib.book.filings,local,model.input,model.failed,spec,s.recommendations){
        if(!local && !model.failed)emptyList() else {
            val term=if(local)model.input.trim() else spec.word
            val files=if(term.isBlank())emptySet() else fileIndex.filter {it.source.name.contains(term,true)}.map {it.show.id}.toSet()
            val items=if(local)lib.shows else (lib.shows+s.recommendations).distinctBy{it.id}
            val candidates=items.filter {work->
                (term.isEmpty() || work.matches(term) || work.id in files || lib.book.info(work.id).lists.any{it.contains(term,true)}) &&
                    (spec.year==null || work.year==spec.year.toString()) && (spec.tag.isEmpty() || spec.tag in work.tags)
            }
            when(spec.sort){
                "heat"->candidates.sortedByDescending {it.votes}
                "rank"->candidates.sortedBy {if(it.rank==0)Int.MAX_VALUE else it.rank}
                "score"->candidates.sortedByDescending {it.score.toDoubleOrNull() ?:0.0}
                else->candidates
            }
        }
    }
    Column {
        Heading("搜索"){
            TextButton({filter=true}){ Text(if(model.filtering)"筛选中" else "筛选",fontWeight=FontWeight.SemiBold) }
        }
        Segments(listOf("在线","本机"),if(local)1 else 0,Modifier.padding(horizontal=17.dp)){
            focus.clearFocus()
            s.localSearch=it==1
            loadingPage=false
        }
        Row(Modifier.fillMaxWidth().padding(horizontal=17.dp,vertical=12.dp)
            .clip(RoundedCornerShape(16.dp)).background(Mist).heightIn(min=50.dp),verticalAlignment=Alignment.CenterVertically){
            IconButton({submit()}){Icon(Icons.Default.Search,"提交搜索",tint=if(model.input.isBlank())Muted else Teal)}
            BasicTextField(model.input,{value->
                model.input=value.take(100)
                if(value.isBlank())model.submit("")
            },Modifier.weight(1f).semantics {contentDescription=if(local)"本机搜索" else "在线搜索"},singleLine=true,
                textStyle=LocalTextStyle.current.copy(fontSize=16.sp,color=Ink),cursorBrush=SolidColor(Teal),
                keyboardOptions=KeyboardOptions(imeAction=ImeAction.Search),keyboardActions=KeyboardActions(onSearch={submit()}),
                decorationBox={field->
                    Box {
                        if(model.input.isEmpty())Text(if(local)"片名、文件名或片单" else "搜索番剧",color=Muted,fontSize=16.sp)
                        field()
                    }
                })
            if(model.input.isNotBlank())IconButton({submit("")}){Icon(Icons.Default.Clear,"清空输入",tint=Muted,modifier=Modifier.size(19.dp))}
        }
        if(model.filtering)Row(Modifier.padding(horizontal=18.dp),verticalAlignment=Alignment.CenterVertically){
            Text(listOf(spec.tag,model.year,sorts[spec.sort].orEmpty()).filter {it.isNotBlank()}.joinToString(" · "),
                Modifier.weight(1f),color=Teal,fontSize=14.sp)
            TextButton({model.sort="match";model.year="";model.tag="";submit()}){Text("重置")}
        }
        if(filter) Filters(model,{submit()},{filter=false})
        val current=when {
            local->localRows
            browsing->s.recommendations.take(24)
            model.found!=null -> model.found.orEmpty().ifEmpty {instant}
            model.failed->(instant+localRows).distinctBy {it.id}
            else->instant
        }
        val gridState=key(local){rememberLazyGridState()}
        LaunchedEffect(local,model.refresh,if(local)model.input else ""){if(gridState.firstVisibleItemIndex>0)gridState.scrollToItem(0)}
        LazyVerticalGrid(GridCells.Fixed(LocalPosterColumns.current),state=gridState,contentPadding=PaddingValues(16.dp,2.dp,16.dp,100.dp),
            horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(16.dp)){
            if(!local && browsing){
                if(s.catalog.shareSearch)item(span={GridItemSpan(maxLineSpan)}){
                    Text(if(s.catalog.mirrorOnly)"在线搜索使用社区镜像" else "直连失败时自动通过社区镜像搜索",color=Muted,fontSize=12.sp)
                }
                if(history.isNotEmpty())item(span={GridItemSpan(maxLineSpan)}){
                    Column {
                        Row(verticalAlignment=Alignment.CenterVertically){
                            Text("最近搜索",Modifier.weight(1f),fontWeight=FontWeight.Bold,fontSize=19.sp)
                            TextButton({update(emptyList())}){Text("清空")}
                        }
                        LazyRow(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                            items(history){entry->
                                Row(Modifier.clip(CircleShape).background(Mist).clickable{submit(entry)}
                                    .padding(start=14.dp),verticalAlignment=Alignment.CenterVertically){
                                    Text(entry,maxLines=1,fontSize=14.sp,overflow=TextOverflow.Ellipsis,modifier=Modifier.widthIn(max=165.dp))
                                    IconButton({update(history-entry)},Modifier.size(40.dp)){Icon(Icons.Default.Clear,"移除 $entry",Modifier.size(15.dp),tint=Muted)}
                                }
                            }
                        }
                    }
                }
                if(current.isNotEmpty())item(span={GridItemSpan(maxLineSpan)}){Text("动画精选",fontWeight=FontWeight.Bold,fontSize=19.sp)}
            }
            if(!local && !browsing && current.isEmpty() && model.found==null && !model.failed)item(span={GridItemSpan(maxLineSpan)}){LinearProgressIndicator(Modifier.fillMaxWidth())}
            if(!local && instant.isEmpty() && model.failed && model.found==null)item(span={GridItemSpan(maxLineSpan)}){
                if(!s.catalog.shareSearch)Notice("当前未启用镜像搜索，显示本机匹配。","启用并重试"){
                    s.catalog.configureLines(s.catalog.custom,customArtwork,true)
                    submit()
                }
                else Notice("在线搜索失败，暂时显示本机匹配。"){submit()}
            }
            if(current.isEmpty() && (local || model.found!=null))item(span={GridItemSpan(maxLineSpan)}){
                Text(if(local)"本机暂无匹配，试试文件名或片单。" else "没有找到作品，试试其他片名或筛选条件。",color=Muted)
            }
            items(current,key={it.id}){Tile(it,s)}
            if(!local && !browsing && model.next!=null)item(span={GridItemSpan(maxLineSpan)}){
                TextButton({loadingPage=true;retry++},enabled=!loadingPage,modifier=Modifier.fillMaxWidth()){
                    Text(if(loadingPage)"正在加载…" else if(model.failed)"加载失败，重试" else "加载更多")
                }
            }
        }
    }
}
