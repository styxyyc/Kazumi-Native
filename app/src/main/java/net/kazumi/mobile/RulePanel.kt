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
import kotlinx.coroutines.*
import org.json.JSONObject
import java.util.UUID

@Composable
fun RulePanel(s:Session) {
    val lib=s.library
    val revision=lib.revision
    val show=s.detail
    val n=s.selected
    val active=remember(revision,n,show){show?.let {lib.active(it.id,n)}.orEmpty()}
    val manage=s.rulePage=="manage"
    val scope=rememberCoroutineScope()
    val context=LocalContext.current
    var raw by remember {mutableStateOf("")}
    var proxy by remember {mutableStateOf(s.catalog.proxy)}
    var word by remember {mutableStateOf(show?.title.orEmpty())}
    var message by remember {mutableStateOf("")}
    var busy by remember {mutableStateOf(false)}
    var filter by remember {mutableStateOf("")}
    var hits by remember {mutableStateOf(emptyList<Hit>())}
    var hit by remember {mutableStateOf<Hit?>(null)}
    var clips by remember {mutableStateOf(emptyList<Clip>())}
    var target by remember {mutableStateOf(n.toString())}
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
        val rule=Rule(JSONObject(text.removePrefix("\uFEFF")))
        require(lib.rules.none {it.rule.name==rule.name})
        lib.configure(lib.rules+StoredRule(UUID.randomUUID().toString(),rule,false))
        raw=""
        message="已导入，请核对域名后启用。"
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
    fun search(auto:Boolean) {
        val subject=show ?: return
        val enabled=lib.rules.filter {it.enabled && (filter.isEmpty() || it.id==filter)}
        runTask {
            hit=null
            hits=emptyList()
            var errors=0
            for(entry in enabled) {
                val result=try {entry.rule.find(word.trim())}
                catch(e:CancellationException){throw e}
                catch(_:Exception){errors++;continue}
                hits=hits+result
            }
            message=when {
                enabled.isEmpty()->"请先导入并启用可信规则"
                errors>0->"有 $errors 个来源查询失败，可重新搜索"
                hits.isEmpty()->"未找到结果，请更换片名"
                else->"请选择作品"
            }
            if(auto && errors==0 && hits.isNotEmpty()) {
                val match=uniqueHit(subject,hits)
                val clip=match?.rule?.clips(match.token)?.singleOrNull {it.number==n}
                if(match!=null && clip!=null) {
                    val source=binding(enabled.single {it.rule==match.rule},match,clip)
                    lib.bind(subject,mapOf(n to source))
                    play(n,source)
                } else message="无法唯一确认，请手动选作品和集号。"
            }
        }
    }
    LaunchedEffect(Unit){if(s.rulePage=="auto") search(true)}
    deleting?.let { entry ->
        AlertDialog(onDismissRequest={deleting=null},title={Text("删除 "+entry.rule.name+"？")},
            text={Text("同时解除该规则的全部绑定，观看进度和其他来源保留。")},
            confirmButton={TextButton({lib.configure(lib.rules-entry);deleting=null}){Text("删除")}},
            dismissButton={TextButton({deleting=null}){Text("取消")}})
    }
    AlertDialog(onDismissRequest={close()},title={Text(if(manage)"视频源规则" else "第 $n 集 · 搜源")},
        text={
            Column {
                if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                if(message.isNotBlank()) Text(message,color=Teal,modifier=Modifier.padding(vertical=6.dp))
                key(manage,hit) {
                    LazyColumn(Modifier.fillMaxWidth().weight(1f,false),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                        if(manage) {
                            item {
                                Text("仅导入可信且获准访问的来源。支持 API 10 分隔式规则和本地索引。")
                                OutlinedTextField(raw,{raw=it.take(262145)},label={Text("粘贴单条规则 JSON")},maxLines=3)
                                Row {
                                    TextButton({runTask {add(raw)}},enabled=raw.isNotBlank()&&!busy){Text("导入文本")}
                                    TextButton({picker.launch(arrayOf("*/*"))},enabled=!busy){Text("选择文件")}
                                }
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text("无绑定时自动搜源",Modifier.weight(1f))
                                    Switch(lib.auto,{lib.automatic(it)})
                                }
                                Text("联网查询会向启用的站点发送片名。",color=Muted)
                            }
                            items(lib.rules,key={it.id}) { entry ->
                                HorizontalDivider()
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text(entry.rule.name+" · "+entry.rule.domain,Modifier.weight(1f))
                                    Switch(entry.enabled,{v->lib.configure(lib.rules.map {if(it==entry) it.copy(enabled=v) else it})})
                                }
                                Row {
                                    TextButton({
                                        val list=lib.rules.toMutableList()
                                        java.util.Collections.swap(list,list.indexOf(entry),list.indexOf(entry)-1)
                                        lib.configure(list)
                                    },enabled=entry!=lib.rules.first()){Text("上移")}
                                    TextButton({deleting=entry}){Text("删除")}
                                }
                            }
                            item {
                                HorizontalDivider()
                                Text("Bangumi 资料 HTTP 代理",Modifier.padding(top=12.dp))
                                Text("留空跟随系统。仅影响资料请求，不代理视频和图片。",color=Muted)
                                OutlinedTextField(proxy,{proxy=it},singleLine=true,placeholder={Text("主机:端口")})
                                TextButton({
                                    message=runCatching {s.catalog.updateProxy(proxy);s.today=null;"已保存，重新进入页面生效"}.getOrDefault("请输入有效主机和端口")
                                }){Text("保存代理")}
                            }
                        } else if(show!=null && hit==null) {
                            item {
                                Text(show.title)
                                OutlinedTextField(word,{word=it.take(120)},singleLine=true,label={Text("搜索片名")})
                                TextButton({filter="";search(false)},enabled=!busy&&word.isNotBlank()){Text("搜索全部启用来源")}
                            }
                            items(lib.rules.filter {it.enabled}) { entry ->
                                TextButton({filter=entry.id;search(false)},enabled=!busy&&word.isNotBlank()){Text("只搜 · "+entry.rule.name)}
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
                                    val entries=mutableMapOf<Int,Source?>()
                                    val start=clip.number
                                    if(start!=null) for(c in same) {
                                        val num=c.number ?: continue
                                        val dest=num-start+to
                                        if(dest in 1..5000 && (show.count==0 || dest<=show.count) &&
                                            same.count {it.number==num}==1 && lib.all(show.id,dest).isEmpty())
                                            entries[dest]=binding(entry,match,c)
                                    }
                                    val chosen=binding(entry,match,clip)
                                    entries[to]=chosen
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
