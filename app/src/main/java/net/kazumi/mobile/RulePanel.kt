package net.kazumi.mobile

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenDocument
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import org.json.JSONObject
import java.util.UUID

@Composable
fun RulePanel(s:Session) {
    val lib=s.library
    val revision=lib.revision
    val show=s.detail
    val n=s.selected
    val active=remember(revision,n,show){show?.let {lib.active(it.id,n)}.orEmpty()}
    val manage=s.rulePage=="manage" || s.rulePage=="catalog"
    val scope=rememberCoroutineScope()
    val context=LocalContext.current
    var raw by remember {mutableStateOf("")}
    var showRoutes by remember {mutableStateOf(false)}
    var apiRoot by remember {mutableStateOf(s.catalog.custom)}
    var artRoot by remember {mutableStateOf(customArtwork)}
    var share by remember {mutableStateOf(s.catalog.shareSearch)}
    var proxy by remember {mutableStateOf(s.catalog.proxy)}
    var word by remember {mutableStateOf(show?.title.orEmpty())}
    val prior=remember {s.lookup?.takeIf {it.show.id==show?.id && it.n==n && !manage}}
    var message by remember {mutableStateOf(when {
        prior==null -> ""
        prior.picks.isNotEmpty() || prior.tried.isNotEmpty() -> "自动线路未能播放，请手动选择其他来源"
        prior.hits.isNotEmpty() -> "没有唯一匹配的分集，请手动选择"
        prior.failures>0 -> "部分来源不可用，未找到可播放的分集"
        else -> "未找到匹配，请调整片名"
    })}
    var busy by remember {mutableStateOf(false)}
    var filter by remember {mutableStateOf("")}
    var hits by remember {mutableStateOf(prior?.hits?.toList().orEmpty())}
    var hit by remember {mutableStateOf<Hit?>(null)}
    var clips by remember {mutableStateOf(emptyList<Clip>())}
    var target by remember {mutableStateOf(n.toString())}
    var browse by remember {mutableStateOf(s.rulePage=="catalog")}
    var reviewing by remember {mutableStateOf<Rule?>(null)}
    var rollback by remember {mutableStateOf(false)}
    var deleting by remember {mutableStateOf<StoredRule?>(null)}
    var job by remember {mutableStateOf<Job?>(null)}
    fun close() {
        job?.cancel()
        s.rulePage=if(manage && show!=null) "search" else ""
        if(!manage) s.sourceDialog=false
    }
    fun runTask(block:suspend ()->Unit) {
        if(busy) return
        busy=true
        message=""
        job=scope.launch {
            try {block()} catch(e:CancellationException){throw e}
            catch(_:Exception){message="操作失败，请检查网络和规则格式。"}
            finally {busy=false}
        }
    }
    fun play(number:Int,source:Source) {
        s.rulePage=""
        s.play(number,source)
    }
    fun add(text:String) {
        require(text.length<=262144)
        checkJsonBounds(text)
        val rule=Rule(JSONObject(text.removePrefix("\uFEFF")))
        val known=lib.rules.firstOrNull {it.rule.name==rule.name}
        if(known?.rule?.raw?.toString()==rule.raw.toString()){
            message="已安装相同内容，无需更新。"
        }else{
            rollback=false
            reviewing=rule
        }
    }
    val picker=rememberLauncherForActivityResult(OpenDocument()){uri->
        if(uri!=null) runTask {
            val text=withContext(Dispatchers.IO) {
                context.contentResolver.openInputStream(uri)!!.bufferedReader().use { reader ->
                    val buf=CharArray(262145)
                    var size=0
                    while(size<buf.size) {
                        val k=reader.read(buf,size,buf.size-size)
                        if(k<0) break
                        size+=k
                    }
                    require(size<buf.size)
                    String(buf,0,size)
                }
            }
            add(text)
        }
    }
    fun search() {
        val subject=show ?: return
        val enabled=lib.rules.filter {it.enabled && (filter.isEmpty() || it.id==filter)}
        runTask {
            hit=null
            hits=emptyList()
            val limit=Semaphore(4)
            val query=word.trim()
            val found=coroutineScope {
                enabled.map {entry->async {
                    limit.withPermit {
                        try {entry.rule.find(query)}
                        catch(e:CancellationException){throw e}
                        catch(_:Exception){null}
                    }
                }}.awaitAll()
            }
            val errors=found.count {it==null}
            hits=found.filterNotNull().flatten()
            message=when {
                enabled.isEmpty()->"请先导入并启用可信规则"
                errors>0->"有 $errors 个来源查询失败，可重新搜索"
                hits.isEmpty()->"未找到结果，请更换片名"
                else->"请选择作品"
            }
        }
    }
    if(browse && reviewing==null)RuleBrowser(lib,{browse=false}){candidate->rollback=false;reviewing=candidate}
    reviewing?.let {candidate->
        val old=lib.rules.firstOrNull {it.rule.name==candidate.name}
        ReviewRule(candidate,old,rollback,close={reviewing=null;rollback=false}){
            val next=when{
                old==null->StoredRule(UUID.randomUUID().toString(),candidate,true)
                rollback->old.rollback()
                else->old.replaceWith(candidate)
            }
            lib.configure(if(old==null)lib.rules+next else lib.rules.map{if(it==old)next else it})
            message=if(next.enabled)"已安装并启用「"+candidate.name+"」" else "已保存「"+candidate.name+"」，启用后生效。"
            reviewing=null
            rollback=false
            browse=false
            raw=""
        }
    }
    if(browse)return
    deleting?.let { entry ->
        AlertDialog(onDismissRequest={deleting=null},title={Text("删除 "+entry.rule.name+"？")},
            text={Text("同时解除该规则的全部绑定，观看进度和其他来源保留。")},
            confirmButton={TextButton({lib.configure(lib.rules-entry);deleting=null}){Text("删除")}},
            dismissButton={TextButton({deleting=null}){Text("取消")}})
    }
    MediaSheet(onDismissRequest={close()},title={Text(if(manage)"视频源规则" else "第 $n 集 · 搜源")},
        text={
            Column {
                if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                if(message.isNotBlank()) Text(message,color=Teal,modifier=Modifier.padding(vertical=6.dp))
                if(lib.hasNewDirect() && hit==null)TextButton(enabled=!busy,onClick={
                    lib.installNew(lib.directRules)
                    if(!manage && show!=null && lib.auto){
                        close()
                        s.play(n)
                    }else message="已添加直连规则"
                }){Text(if(manage || !lib.auto)"添加直连规则 mdzy / guangsu" else "添加 mdzy / guangsu 并重新搜源播放")}
                key(manage,hit) {
                    LazyColumn(Modifier.fillMaxWidth().weight(1f,false),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                        if(manage) {
                            item {
                                FilledTonalButton({browse=true},Modifier.fillMaxWidth().heightIn(min=48.dp),enabled=!busy){
                                    Text("规则仓库 · 一键安装全部")
                                }
                                Text("手动导入规则或本地索引",color=Muted,modifier=Modifier.padding(vertical=8.dp))
                                OutlinedTextField(raw,{raw=it.take(262145)},label={Text("粘贴单条规则 JSON")},maxLines=3)
                                Row {
                                    TextButton({runTask {add(raw)}},enabled=raw.isNotBlank()&&!busy){Text("导入文本")}
                                    TextButton({picker.launch(arrayOf("*/*"))},enabled=!busy){Text("选择文件")}
                                }
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text("自动搜源播放",Modifier.weight(1f))
                                    Switch(lib.auto,{lib.automatic(it)})
                                }
                                Text("播放未绑定的公开番剧时，自动向启用的站点查询片名。",color=Muted)
                                var only by remember { mutableStateOf(s.catalog.mirrorOnly) }
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text("仅使用镜像",Modifier.weight(1f))
                                    Switch(only,{
                                        only=it
                                        s.catalog.setMirrorOnly(it)
                                        s.refresh++
                                    })
                                }
                                Text(if(only)"跳过官方、自建和加密直连，在内置镜像间自动切换。"
                                    else "官方 → 自建（选填）→ 加密直连（阿里 DoH + HTTPS）→ 镜像",color=Muted)
                                TextButton({showRoutes=!showRoutes}){Text(if(showRoutes)"收起线路设置" else "线路设置")}
                                if(showRoutes){
                                OutlinedTextField(apiRoot,{apiRoot=it.take(256)},Modifier.fillMaxWidth(),
                                    label={Text("自建 Bangumi API 根地址 · HTTPS")},singleLine=true)
                                OutlinedTextField(artRoot,{artRoot=it.take(256)},Modifier.fillMaxWidth(),
                                    label={Text("自建图床根地址 · HTTPS")},singleLine=true)
                                Row(verticalAlignment=Alignment.CenterVertically){
                                    Text("允许社区镜像搜索",Modifier.weight(1f))
                                    Switch(share,{share=it})
                                }
                                Text("资料经 Kazumi、agm.lat、chii.sarl 备用线路加载，封面也可经 wsrv.nl。在线搜索默认在直连失败时向社区镜像发送搜索词，可关闭。自建地址请仅填写可信服务。",color=Muted,fontSize=12.sp)
                                TextButton({
                                    message=runCatching {
                                        s.catalog.configureLines(apiRoot,artRoot,share)
                                        s.refresh++
                                        "线路已保存"
                                    }.getOrDefault("请填写有效的 HTTPS 根地址，或留空")
                                }){Text("保存线路")}
                                }
                            }
                            items(lib.rules,key={it.id}) { entry ->
                                HorizontalDivider()
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)){
                                        val version=entry.rule.raw.text("version")
                                        Text(entry.rule.name+if(version.isNotEmpty())"  "+version else "",
                                            fontWeight=androidx.compose.ui.text.font.FontWeight.SemiBold)
                                        Text(entry.rule.domain,color=Muted)
                                    }
                                    Switch(entry.enabled,{v->lib.configure(lib.rules.map {if(it==entry) it.copy(enabled=v) else it})})
                                }
                                Row {
                                    TextButton({
                                        val list=lib.rules.toMutableList()
                                        java.util.Collections.swap(list,list.indexOf(entry),list.indexOf(entry)-1)
                                        lib.configure(list)
                                    },enabled=entry!=lib.rules.first()){Text("上移")}
                                    entry.previous?.let{previous->
                                        TextButton({rollback=true;reviewing=previous.rule}){Text("恢复上一版")}
                                    }
                                    TextButton({deleting=entry}){Text("删除")}
                                }
                            }
                            item {
                                HorizontalDivider()
                                Text("Bangumi 资料 HTTP 代理",Modifier.padding(top=12.dp))
                                Text("留空跟随系统。加密直连不使用 HTTP 代理。",color=Muted)
                                OutlinedTextField(proxy,{proxy=it},singleLine=true,placeholder={Text("主机:端口")})
                                TextButton({
                                    message=runCatching {s.catalog.updateProxy(proxy);s.refresh++;"资料代理已保存，正在刷新"}.getOrDefault("请输入有效主机和端口")
                                }){Text("保存代理")}
                            }
                        } else if(show!=null && hit==null) {
                            item {
                                Text(show.title)
                                OutlinedTextField(word,{word=it.take(120)},singleLine=true,label={Text("搜索片名")})
                                var choosing by remember { mutableStateOf(false) }
                                val enabled=lib.rules.filter {it.enabled}
                                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                                    Box(Modifier.weight(1f)){
                                        TextButton({choosing=true},enabled=!busy){
                                            Text((enabled.firstOrNull{it.id==filter}?.rule?.name ?: "全部来源")+"  ▾")
                                        }
                                        DropdownMenu(choosing,{choosing=false}){
                                            DropdownMenuItem({Text("全部来源")},{filter="";choosing=false})
                                            enabled.forEach {entry->
                                                DropdownMenuItem({Text(entry.rule.name)},{filter=entry.id;choosing=false})
                                            }
                                        }
                                    }
                                    Button({search()},enabled=enabled.isNotEmpty() && !busy && word.isNotBlank()){
                                        Text("搜索")
                                    }
                                }
                            }
                            items(hits) { selected ->
                                FilledTonalButton({runTask {
                                    clips=selected.rule.clips(selected.token)
                                    hit=selected
                                    message="选择来源集，按偏移绑定同线路的明确集号。"
                                }},enabled=!busy) {Text(selected.title+" · "+selected.rule.name)}
                            }
                            item {TextButton({s.rulePage="manage";message="";hits=emptyList()},enabled=!busy){Text("管理规则")}}
                            items(active) { src ->
                                Text(src.name)
                                Row {
                                    TextButton({play(n,src)}){Text("播放")}
                                    TextButton({lib.bind(show,mapOf(n to null),src);message="已移除 "+src.name}){Text("移除")}
                                }
                            }
                        } else if(show!=null) {
                            val match=hit!!
                            item {
                                Text(match.title+" · "+match.rule.name)
                                TextButton({hit=null;message=""}){Text("返回搜索结果")}
                                OutlinedTextField(target,{target=it.filter(Char::isDigit).take(4)},label={Text("对应本季集号")})
                            }
                            items(clips) { clip ->
                                val to=target.toIntOrNull() ?: 0
                                val same=clips.filter {it.road==clip.road}
                                val valid=to in 1..5000 && same.count {it.label==clip.label}==1
                                TextButton({
                                    val entry=lib.rules.single {it.rule==match.rule}
                                    val entries=episodeMap(same,clip,to,show.count,lib.bound(show.id).toSet())
                                        .mapValues {binding(entry,match,it.value)}
                                    val chosen=entries.getValue(to)
                                    lib.bind(show,entries)
                                    play(to,chosen)
                                },enabled=valid){Text(clip.road+" · "+clip.label+" → 第 $to 集")}
                            }
                        }
                    }
                }
            }
        },confirmButton={TextButton({close()}){Text("关闭")}},
        dismissButton={if(!manage) TextButton({job?.cancel();s.rulePage=""}){Text("文件或直链")}})
}
