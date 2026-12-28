package net.kazumi.mobile

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun Sources(s: Session, show: Show) {
    val n = s.selected
    val current = s.library.source(show.id,n)
    val scope = rememberCoroutineScope()
    var trial by remember(show.id,n) {mutableStateOf(false)}
    if(trial){
        TrialPanel(s,show,n){trial=false}
        return
    }
    var showAddress by remember {mutableStateOf(false)}
    var remove by remember {mutableStateOf<Source?>(null)}
    var address by remember { mutableStateOf("") }
    var target by remember { mutableStateOf(n.toString()) }
    var files by remember {mutableStateOf<List<Source>>(emptyList())}
    var numbers by remember {mutableStateOf<List<String>>(emptyList())}
    var error by remember {mutableStateOf("")}
    var busy by remember {mutableStateOf(false)}
    var copy by remember {mutableStateOf(false)}
    val fresh=show.id<0 && s.library.shows.none {it.id==show.id}
    var title by remember {mutableStateOf("")}
    var only by remember {mutableStateOf(false)}
    var startAt by remember {mutableStateOf(((s.library.bound(show.id).maxOrNull() ?: 0)+1).toString())}
    val existing=remember(show.id){s.library.bound(show.id).flatMap {s.library.all(show.id,it)}.map {it.uri}.toSet()}
    fun reviewFiles(batch:List<Source>){
        if(batch.isEmpty()){error="当前目录没有视频，请选择直接包含视频的文件夹";return}
        numbers=when {
            batch.size==1 -> listOf(if(batch.first().uri in existing) "" else n.toString())
            show.id<0 -> seasonNumbers(batch,null,existing)
            else -> Matching.targets(show,batch,n).mapIndexed {i,v->if(batch[i].uri in existing) "" else v?.toString().orEmpty()}
        }
        files=batch
        error=""
        copy=false
    }
    LaunchedEffect(Unit){
        val uri=s.incoming ?: return@LaunchedEffect
        s.incoming=null
        busy=true
        try { reviewFiles(listOf(withContext(Dispatchers.IO){s.library.describe(uri)})) }
        catch(_:Exception){error="无法读取分享的视频，请重新选择"}
        finally {busy=false}
    }
    val resolver=androidx.compose.ui.platform.LocalContext.current.contentResolver
    val tree=rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.OpenDocumentTree()){uri->
        if(uri!=null) scope.launch {
            busy=true
            try { reviewFiles(withContext(Dispatchers.IO){resolver.videos(uri)}) }
            catch(_:Exception){error="目录不可读或超过 5000 个视频"}
            finally {busy=false}
        }
    }
    val picker = rememberLauncherForActivityResult(remember { object: OpenMultipleDocuments() {
        override fun createIntent(context: android.content.Context, input: Array<String>) =
            super.createIntent(context, input).addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or
                android.content.Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
    } }) { uris ->
        if(uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            busy = true
            try {
                val batch = withContext(Dispatchers.IO) {
                    uris.distinct().map { s.library.describe(it) }.sortedBy {Matching.number(it.name) ?: Int.MAX_VALUE}
                }
                reviewFiles(batch)
            } catch(_: Exception) { error = "无法读取文件，请从系统文件管理器重新选择。" }
            finally {busy = false}
        }
    }
    fun close() { if(!busy){s.sourceDialog=false;if(fresh)s.detail=null} }
    fun bind(entries: Map<Int,Source?>, start: Int?) {
        if (busy) return
        scope.launch {
            busy=true
            try {
                val work=if(fresh)show.copy(title=title.trim().ifBlank{Matching.importName(entries.values.filterNotNull())}) else show
                val saved=if(copy) s.library.importCopies(work,entries) else entries.also {s.library.bind(work,it)}
                s.detail=work
                s.sourceDialog=false
                if (!only && start != null) s.play(start,saved[start])
            } catch (e: Exception) {
                if(!copy && files.isNotEmpty() && e is SecurityException) {
                    copy=true
                    error="系统只允许临时读取。可将所选视频复制到应用内，占用额外空间。移除来源会删除副本，原文件不变。"
                } else {
                    error="保存失败，请检查文件访问权限和可用空间后重新选择。"
                }
            } finally {busy=false}
        }
    }
    val ids = numbers.mapNotNull { it.toIntOrNull() }
    val valid = ids.isNotEmpty() && ids.all { it in 1..5000 } && ids.distinct().size == ids.size
    val first = if(n in ids) n else ids.minOrNull()
    val review = files.isNotEmpty()
    remove?.let{candidate->
        AlertDialog(onDismissRequest={remove=null},title={Text("移除此来源？")},
            text={Text("保留观看进度和外部原件。仅此处使用的应用内视频副本将被删除。")},
            confirmButton={TextButton({s.library.bind(show,mapOf(n to null),candidate);remove=null;close()}){Text("移除")}},
            dismissButton={TextButton({remove=null}){Text("取消")}})
    }
    MediaSheet(busy=busy,onDismissRequest={close()},title={ Text(if(review) "核对分集" else if(fresh)"打开媒体" else "第 $n 集 · 视频源") },text={
        Column {
            if(fresh) OutlinedTextField(title,{title=it.take(100)},Modifier.fillMaxWidth(),singleLine=true,label={Text("私人作品名（可选）")})
            else Text(show.title,maxLines=2,overflow=TextOverflow.Ellipsis)
            Spacer(Modifier.height(8.dp))
            if(review) {
                Text("留空跳过，已导入的相同地址默认跳过。",color=Muted,fontSize=13.sp)
                if(files.size>1) Row(verticalAlignment=Alignment.CenterVertically){
                    EpisodeInput(startAt){startAt=it}
                    TextButton({numbers=seasonNumbers(files,startAt.toIntOrNull(),existing)},enabled=startAt.toIntOrNull() in 1..5000){Text("起连续编号")}
                    TextButton({numbers=seasonNumbers(files,null,existing)}){Text("按文件名")}
                }
                LazyColumn(Modifier.weight(1f,fill=false)) {
                    itemsIndexed(files) { i, file ->
                        Row(Modifier.fillMaxWidth().padding(vertical=6.dp),verticalAlignment=Alignment.CenterVertically) {
                            Column(Modifier.weight(1f).padding(end=8.dp)) {
                                Text(file.name,fontSize=14.sp,maxLines=4,overflow=TextOverflow.Ellipsis)
                                val guess = Matching.number(file.name)
                                val dest = numbers[i].toIntOrNull()
                                val hint = when {
                                    dest != null && s.library.source(show.id,dest)!=null -> "已有来源，将添加备选"
                                    dest != null && show.count in 1 until dest -> "超过目录集数，请确认"
                                    !Matching.suggests(show,file.name) -> "请确认片名和集号"
                                    guess == null -> "集号不明确"
                                    dest == null -> "请手动确认"
                                    else -> "文件标注第 $guess 集"
                                }
                                Text(hint,color=if(hint.startsWith("文件"))Teal else Muted,fontSize=12.sp)
                            }
                            EpisodeInput(numbers[i]) { value -> numbers = numbers.toMutableList().also {it[i]=value} }
                        }
                    }
                }
                if(!valid) Text("请填写 1 至 5000 之间不重复的集号。",color=Teal,fontSize=13.sp)
            } else {
                Column(Modifier.weight(1f,fill=false).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(10.dp)){
                    if(current!=null){
                        Text("本集来源",fontWeight=FontWeight.Bold)
                        val candidates=s.library.active(show.id,n).distinctBy {it.uri}
                        if(candidates.size>1){
                            val total=candidates.size.coerceAtMost(TRIAL_LIMIT)
                            ActionLine(Icons.Default.PlayArrow,"试播择优","静音比较前 $total 个来源的首帧耗时，在线试播会消耗流量",!busy){trial=true}
                        }
                        candidates.forEach {src->
                            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                                TextButton({close();s.play(n,src)},Modifier.weight(1f),enabled=!busy){
                                    Icon(Icons.Default.PlayArrow,null)
                                    Text(src.name,Modifier.weight(1f),maxLines=2,overflow=TextOverflow.Ellipsis)
                                }
                                TextButton({remove=src},enabled=!busy){Text("移除")}
                            }
                        }
                    }
                    if(show.id>0) {
                        val count=s.library.rules.count{it.enabled}
                        if(s.library.hasNewDirect() && s.library.auto && current==null){
                            ActionLine(Icons.Default.PlayArrow,"一键安装并搜源播放",
                                "添加缺少的 mdzy、guangsu 直连规则，向已启用的站点搜索本片。仅使用有权访问的来源。",!busy){
                                scope.launch {
                                    busy=true
                                    error=""
                                    try {
                                        val rules=s.library.directRules
                                        if(rules.isEmpty())error="未获取到规则，请重试或打开规则仓库"
                                        else if(s.detail?.id==show.id && s.selected==n){
                                            s.library.installNew(rules)
                                            s.sourceDialog=false
                                            s.play(n)
                                        }
                                    }catch(e:kotlinx.coroutines.CancellationException){throw e}
                                    catch(_:Exception){error="规则下载失败，请重试或打开规则仓库"}
                                    finally{busy=false}
                                }
                            }
                        }
                        ActionLine(Icons.Default.Search,if(count>0)"规则搜源" else "规则仓库 · 一键安装全部",
                            if(count>0)"从 $count 个已启用的来源查找本作" else "从仓库添加视频源，或在下方选择本地视频",!busy){
                            s.rulePage=if(count>0)"search" else "catalog"
                        }
                    }
                    ActionLine(Icons.Default.PlayArrow,"选择本地视频","支持多选，按文件名核对集号",!busy){
                        runCatching {picker.launch(arrayOf("video/*"))}
                            .onFailure { error = "设备缺少系统文件选择器，请使用直链。" }
                    }
                    ActionLine(Icons.AutoMirrored.Filled.List,"扫描文件夹","读取当前层的视频，确认后入库",!busy){
                        runCatching{tree.launch(null)}.onFailure{error="系统不支持选择文件夹"}
                    }
                    ActionLine(Icons.Default.Add,"HTTPS 直链",if(showAddress)"收起输入框" else "MP4、HLS 等可直接播放的媒体",!busy){
                        showAddress=!showAddress
                    }
                    if(showAddress){
                        OutlinedTextField(address,{address=it;error=""},Modifier.fillMaxWidth(),
                            placeholder={Text("https://…")},singleLine=true,
                            keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Uri))
                        Row(verticalAlignment=Alignment.CenterVertically,modifier=Modifier.padding(top=6.dp)){
                            Text("本季集号",Modifier.weight(1f),color=Muted)
                            EpisodeInput(target){target=it}
                        }
                        Text("地址仅保存在本机，请勿粘贴账号或密码。",fontSize=12.sp,color=Muted)
                    }
                    Text("仅使用你有权播放的内容。",fontSize=12.sp,color=Muted)
                }
            }
            if(review || (showAddress && address.isNotBlank())) Row(verticalAlignment=Alignment.CenterVertically){
                Checkbox(only,{only=it},enabled=!busy)
                Text("仅入库，不播放")
            }
            if(error.isNotEmpty()) Text(error,color=MaterialTheme.colorScheme.error,fontSize=13.sp)
        }
    },confirmButton={
        if(review) {
            Button({
                val pairs = files.mapIndexedNotNull { i, file -> numbers[i].toIntOrNull()?.let { it to file } }
                bind(pairs.toMap(), first)
            },modifier=Modifier.fillMaxWidth(),enabled=valid && !busy) {Text(if(busy)"正在保存…" else if(only && copy)"复制并入库" else if(only)"仅入库" else if(copy)"复制并播放" else if(valid)"保存并播放第 $first 集" else "保存并播放")}
        } else if(showAddress && address.isNotBlank()) {
            Button({
                val item = Source.fromUrl(address)
                val dest = target.toIntOrNull()
                if(item == null || dest == null || dest !in 1..5000) error="请检查 HTTPS 地址和集号。"
                else bind(mapOf(dest to item),dest)
            },enabled=!busy,modifier=Modifier.fillMaxWidth()) { Text(if(only)"仅入库" else "绑定并播放") }
        } else if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
    },dismissButton={ TextButton({close()}) {Text("取消")} })
}

@Composable
private fun EpisodeInput(value: String, onChange: (String)->Unit) {
    OutlinedTextField(value,{onChange(it.filter { c -> c in '0'..'9' }.take(4))},Modifier.width(84.dp),
        label={Text("集号")},keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),singleLine=true)
}
