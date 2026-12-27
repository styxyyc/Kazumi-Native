package net.kazumi.mobile

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import java.time.LocalDate

@Composable
internal fun ListMembership(library:Library,show:Show,close:()->Unit){
    val book=library.book
    val info=book.info(show.id)
    key(show.id){
        var chosen by remember {mutableStateOf(info.lists)}
        var name by remember {mutableStateOf("")}
        AlertDialog(onDismissRequest={close()},title={Text("加入片单")},text={
            Column {
                OutlinedTextField(name,{name=it.take(80)},singleLine=true,label={Text("新片单名，可留空")})
                LazyColumn(Modifier.heightIn(max=340.dp)){
                    items(book.groups.toList()){ group ->
                        Row(Modifier.fillMaxWidth().clickable {chosen=if(group in chosen) chosen-group else chosen+group}
                            .padding(vertical=12.dp),verticalAlignment=Alignment.CenterVertically){
                            Checkbox(group in chosen,null)
                            Text(group,Modifier.padding(start=10.dp))
                        }
                    }
                }
            }
        },confirmButton={TextButton({
            val new=name.trim()
            book.set(show,info.status,if(new.isEmpty()) chosen else chosen+new)
            close()
        }){Text("保存")}},dismissButton={TextButton({close()}){Text("取消")}})
    }
}

@Composable
private fun ManageLists(book:CollectionBook,select:(String?)->Unit){
    var old by remember {mutableStateOf<String?>(null)}
    var name by remember {mutableStateOf("")}
    var deleting by remember {mutableStateOf(false)}
    AlertDialog(onDismissRequest={select(null)},title={Text("管理片单")},text={
        Column {
            OutlinedTextField(name,{name=it.take(80)},singleLine=true,label={Text(if(old==null)"新片单" else "改名")})
            Row {
                TextButton({
                    book.group(old,name.trim())
                    select(name.trim())
                },enabled=name.isNotBlank() && name.trim() !in book.groups){Text(if(old==null)"创建" else "确认改名")}
                if(old!=null) TextButton({old=null;name=""}){Text("取消编辑")}
            }
            LazyColumn(Modifier.heightIn(max=330.dp)){
                items(book.groups.toList()){ group->
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        Text(group,Modifier.weight(1f).clickable{select(group)},maxLines=2,overflow=TextOverflow.Ellipsis)
                        TextButton({old=group;name=group}){Text("改名")}
                        TextButton({old=group;deleting=true}){Text("删除")}
                    }
                }
            }
        }
    },confirmButton={TextButton({select(null)}){Text("关闭")}})
    if(deleting)AlertDialog(onDismissRequest={deleting=false;old=null},title={Text("删除片单「$old」？")},
        text={Text("只取消归类，保留作品、进度和来源。")},
        confirmButton={TextButton({book.group(old,null);select(null)}){Text("删除")}},
        dismissButton={TextButton({deleting=false;old=null;name=""}){Text("取消")}})
}

@Composable
private fun FileBrowser(s:Session,close:()->Unit){
    val lib=s.library
    val files=remember(lib.revision,lib.shows){lib.localFiles()}
    var query by remember {mutableStateOf("")}
    var removing by remember {mutableStateOf<FileRow?>(null)}
    AlertDialog(onDismissRequest=close,title={Text("本地媒体 · ${files.size}")},text={
        Column {
            OutlinedTextField(query,{query=it.take(100)},singleLine=true,label={Text("片名或文件名")})
            LazyColumn(Modifier.heightIn(max=410.dp)){
                items(files.filter {it.show.matches(query) || it.source.name.contains(query,true)}){ file->
                    Column(Modifier.padding(vertical=8.dp)){
                        Text(file.source.name,maxLines=2,overflow=TextOverflow.Ellipsis)
                        Text(file.show.title+" · 第 ${file.episode} 集 · "+if(file.source.uri.startsWith("file:"))"应用内副本" else "外部文件",color=Muted,fontSize=13.sp)
                        Row {
                            TextButton({close();s.open(file.show);s.play(file.episode,file.source)}){Text("播放")}
                            TextButton({removing=file}){Text("移除")}
                        }
                        HorizontalDivider()
                    }
                }
            }
            if(files.isEmpty())Text("从首页选择视频或文件夹，确认入库后即可在这里管理。")
        }
    },confirmButton={TextButton(close){Text("关闭")}})
    removing?.let { row->
        AlertDialog(onDismissRequest={removing=null},title={Text("移除第 ${row.episode} 集的来源？")},
            text={Text("保留进度和外部原件。没有其他引用时将删除应用内副本。")},
            confirmButton={TextButton({lib.bind(row.show,mapOf(row.episode to null),row.source);removing=null}){Text("移除")}},
            dismissButton={TextButton({removing=null}){Text("取消")}})
    }
}

@Composable
internal fun BackupPanel(book:CollectionBook,close:()->Unit){
    val resolver=LocalContext.current.contentResolver
    val scope=rememberCoroutineScope()
    var privateShows by rememberSaveable {mutableStateOf(false)}
    var busy by remember {mutableStateOf(false)}
    var plan by remember {mutableStateOf<ImportPlan?>(null)}
    var message by remember {mutableStateOf("")}
    val export=rememberLauncherForActivityResult(CreateDocument("application/json")){uri->
        if(uri!=null)scope.launch{
            busy=true
            try {
                val include=privateShows
                withContext(Dispatchers.IO){
                    val encoded=book.snapshot().encode(include)
                    requireNotNull(resolver.openOutputStream(uri,"wt")).use {it.write(encoded.toByteArray())}
                }
                message="已导出片库"
            }catch(e:CancellationException){throw e}
            catch(_:Exception){message="导出失败，请检查保存位置和可用空间"}
            finally{busy=false}
        }
    }
    val restore=rememberLauncherForActivityResult(OpenDocument()){uri->
        if(uri!=null)scope.launch{
            busy=true
            try {
                val preview=withContext(Dispatchers.IO){
                    val bytes=requireNotNull(resolver.openInputStream(uri)).use {it.limited(Archive.MAX_BYTES)}
                    book.snapshot().plan(Archive.decode(bytes.decodeToString(throwOnInvalidSequence=true).removePrefix("\uFEFF")))
                }
                if(preview.updates.isEmpty() && preview.groups.isEmpty())message="没有需要合并的变化，跳过 ${preview.skipped} 个冲突"
                else {message="";plan=preview}
            }catch(e:CancellationException){throw e}
            catch(_:Exception){message="无法读取此备份，请检查版本、大小和格式。片库未修改。"}
            finally{busy=false}
        }
    }
    val pending=plan
    AlertDialog(onDismissRequest={if(!busy)close()},title={Text(if(pending!=null)"确认合并" else "本机备份")},text={
        Column(Modifier.verticalScroll(rememberScrollState())){
            if(pending==null) {
                Text("导出喜爱、追番状态、片单、片头片尾和逐集进度。备份为明文 JSON，含片名和片单名，不含文件路径、规则、搜索历史或播放地址。")
                Row(verticalAlignment=Alignment.CenterVertically){
                    Checkbox(privateShows,{privateShows=it},enabled=!busy)
                    Text("包含私人作品资料和进度")
                }
                Button({runCatching {export.launch("Kazumi-${LocalDate.now()}.json")}.onFailure {message="无法打开保存窗口"}},
                    Modifier.fillMaxWidth(),enabled=!busy){Text("导出备份")}
                OutlinedButton({runCatching{restore.launch(arrayOf("*/*"))}.onFailure {message="无法打开选择器"}},
                    Modifier.fillMaxWidth(),enabled=!busy){Text("导入预览")}
                Text("支持 v1 片库字段，最大 8 MiB。导入不恢复视频、字幕或弹幕。",fontSize=13.sp,color=Muted)
                if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
                if(message.isNotEmpty())Text(message,color=Teal)
            }else{
                Text("新增 ${pending.added} 部，合并已有 ${pending.updates.size-pending.added} 部。更新 ${pending.marks} 条进度，新增 ${pending.groups.size} 个片单。跳过 ${pending.skipped} 个私人编号冲突。")
                Spacer(Modifier.height(10.dp))
                Text("保留本机追番状态和已有喜爱，合并片单。逐集采用较新的进度。不会覆盖本机来源。")
            }
        }
    },confirmButton={
        if(pending!=null) TextButton({book.apply(pending);message="已合并 ${pending.updates.size} 部作品";plan=null}){Text("确认合并")}
        else TextButton(close,enabled=!busy){Text("关闭")}
    },dismissButton={if(pending!=null) TextButton({plan=null}){Text("取消")}})
}

@Composable
internal fun CollectionShelf(s:Session){
    val lib=s.library
    val book=lib.book
    val tab=s.libraryTab
    val panel=s.libraryPanel
    var group by rememberSaveable {mutableStateOf<String?>(null)}
    var sort by rememberSaveable {mutableStateOf("最近更新")}
    var menu by remember {mutableStateOf(false)}
    var tools by remember {mutableStateOf(false)}
    var state by rememberSaveable {mutableIntStateOf(3)}
    val chips=listOf("喜爱","追番","片单","本地","历史")
    val list=remember(lib.shows,lib.favorites,lib.revision,book.filings,state,tab,group,sort){
        val hasMedia=if(tab=="本地")lib.boundShows() else emptySet()
        val recent=lib.history().associate {it.first.id to it.second.updated}
        val entries=lib.shows.filter { show ->
            val f=book.info(show.id)
            when(tab){
                "喜爱" -> show.id.toString() in lib.favorites
                "追番" -> f.status==state
                "片单" -> if(group==null)f.lists.isNotEmpty() else f.lists.contains(group)
                "本地" -> show.id<0 || show.id in hasMedia
                else -> false
            }
        }
        when(sort){
            "片名" -> entries.sortedBy {it.title.lowercase()}
            "评分" -> entries.sortedByDescending {it.score.toDoubleOrNull() ?: 0.0}
            "年份" -> entries.sortedByDescending {it.year}
            else -> entries.sortedByDescending {maxOf(book.info(it.id).updated,recent[it.id] ?:0)}
        }
    }
    Column {
        Heading("媒体库"){
            Frosted {
                RoundAction(Icons.Default.Add,"添加媒体"){s.privateShow()}
                Box {
                    RoundAction(Icons.Default.MoreVert,"媒体库管理"){tools=true}
                    DropdownMenu(tools,{tools=false}){
                        for(name in listOf("本地文件","管理片单","本机备份")){
                            DropdownMenuItem({Text(name)},{tools=false;s.libraryPanel=when(name){"本地文件"->"文件";"管理片单"->"片单";else->"备份"}})
                        }
                    }
                }
            }
        }
        Segments(chips,chips.indexOf(tab),Modifier.padding(horizontal=16.dp,vertical=5.dp)){s.libraryTab=chips[it]}
        if(tab=="历史"){
            History(s)
            return@Column
        }
        if(tab=="追番")LazyRow(contentPadding=PaddingValues(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(9.dp)){
            items(watchLabels.keys.drop(1)){ k->
                FilterChip(state==k,{state=k},{Text(watchLabels.getValue(k))},shape=CircleShape)
            }
        }
        if(tab=="片单" && book.groups.isNotEmpty()) LazyRow(contentPadding=PaddingValues(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){
            items(book.groups.toList()){ name->FilterChip(group==name,{group=if(group==name)null else name},{Text(name,maxLines=1)},shape=CircleShape) }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal=17.dp),verticalAlignment=Alignment.CenterVertically){
            Text("${list.size} 部作品",Modifier.weight(1f),fontSize=14.sp,color=Muted)
            if(tab=="片单")TextButton({s.libraryPanel="片单"}){Text("管理片单")}
            if(tab=="本地")TextButton({s.libraryPanel="文件"}){Text("本地文件")}
            Box {
                TextButton({menu=true}){Text("$sort ▾")}
                DropdownMenu(menu,{menu=false}){
                    listOf("最近更新","片名","评分","年份").forEach {label->
                        DropdownMenuItem({Text(label)},{sort=label;menu=false})
                    }
                }
            }
        }
        if(list.isEmpty()) {
            val message=when(tab){
                "片单" -> "在作品详情中点「加入片单」即可归类。"
                "本地" -> "从右上角添加视频或文件夹，也可在详情中选源。"
                "追番" -> "在作品详情点「追番」设置观看状态。"
                else -> "点作品详情右上角的爱心，就能在这里找到它。"
            }
            Notice(message,if(tab=="本地")"添加" else "去搜索"){if(tab=="本地")s.privateShow() else s.switchTo(3,false)}
        }else key(tab,state,group,sort){Grid(s,list)}
    }
    when(panel){
        "文件" -> FileBrowser(s){s.libraryPanel=""}
        "备份" -> BackupPanel(book){s.libraryPanel=""}
        "片单" -> ManageLists(book){group=it;s.libraryPanel="";s.libraryTab="片单"}
    }
}

@Composable
internal fun HistoryControl(library:Library,show:Show?=null,mark:Mark?=null){
    var menu by remember {mutableStateOf(false)}
    var clear by remember {mutableStateOf(false)}
    if(show==null)TextButton({clear=true}){Text("清空历史")}
    else if(mark!=null)Box {
        IconButton({menu=true}){Icon(Icons.Default.MoreVert,"管理记录")}
        DropdownMenu(menu,{menu=false}){
            DropdownMenuItem({Text(if(mark.completed)"取消本集看完" else "标记本集看完")},{
                library.setFinished(show,mark.episode,!mark.completed)
                menu=false
            })
            DropdownMenuItem({Text("移除此作品记录")},{menu=false;clear=true})
        }
    }
    if(clear)AlertDialog(onDismissRequest={clear=false},
        title={Text(if(show==null)"清空所有观看历史？" else "移除「${show.title}」的所有进度？")},
        text={Text("清除逐集进度和续播记录，保留喜爱、追番、片单和播放来源。")},
        confirmButton={TextButton({library.clearHistory(show?.id);clear=false}){Text("确认清除")}},
        dismissButton={TextButton({clear=false}){Text("取消")}})
}
