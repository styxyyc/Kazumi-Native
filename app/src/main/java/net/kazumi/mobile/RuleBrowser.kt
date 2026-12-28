package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.withPermit

@Composable
internal fun RuleBrowser(lib:Library,close:()->Unit,preview:(Rule)->Unit){
    val rules=lib.rules
    val scope=rememberCoroutineScope()
    var base by remember {mutableStateOf("")}
    var query by remember {mutableStateOf("")}
    var custom by remember {mutableStateOf(false)}
    var entries by remember {mutableStateOf(emptyList<CatalogRule>())}
    var active by remember {mutableStateOf<RuleRepository?>(null)}
    var message by remember {mutableStateOf("")}
    var working by remember {mutableStateOf(false)}
    val checks=remember(entries){mutableStateMapOf<CatalogRule,String>()}
    var checking by remember {mutableStateOf(false)}
    fun testDirect(){
        val repo=active ?:return
        if(custom || working || checking || entries.size>50)return
        val batch=entries
        checking=true
        checks.clear()
        message=""
        scope.launch {
            try {
                val permits=kotlinx.coroutines.sync.Semaphore(4)
                batch.map {row->async {
                    permits.withPermit {
                        val rule=try {repo.read(row)}
                        catch(e:CancellationException){throw e}
                        catch(_:Exception){null}
                        checks[row]=rule?.checkDirect("柯南") ?: "规则读取失败，未测站点"
                    }
                }}.awaitAll()
            }finally{checking=false}
        }
    }
    var completed by remember {mutableIntStateOf(0)}
    var total by remember {mutableIntStateOf(0)}
    fun install(rows:List<CatalogRule>){
        if(working)return
        val repo=active ?:return
        val pending=rows.filter {row->rules.none {it.rule.name.equals(row.name,true)}}
        if(pending.isEmpty()){message="已全部安装";return}
        working=true
        total=pending.size
        completed=0
        message=""
        scope.launch {
            try{
                val failed=mutableListOf<String>()
                val permits=kotlinx.coroutines.sync.Semaphore(3)
                val accepted=pending.map {row->async {
                    permits.withPermit {
                        try {repo.read(row)}
                        catch(e:CancellationException){throw e}
                        catch(e:Exception){
                            val reason=when {
                                e is java.io.IOException -> "网络错误"
                                e.message=="name mismatch" -> "名称不符"
                                e.message=="version mismatch" -> "版本不符"
                                else -> "格式不支持"
                            }
                            failed.add(row.name+"（"+reason+"）")
                            null
                        }
                        finally{completed++}
                    }
                }}.awaitAll().filterNotNull()
                ensureActive()
                val added=lib.installNew(accepted)
                message="已安装并启用 $added 条，跳过 ${rows.size-pending.size} 条"+
                    if(failed.isEmpty())"" else "。失败 ${failed.size} 条 · "+failed.take(5).joinToString("、")
            } finally {working=false;total=0}
        }
    }
    fun fetch(item:CatalogRule?=null) {
        if(working)return
        message=""
        working=true
        scope.launch {
            try {
                if(item==null){
                    val repo=RuleRepository(if(custom)base else "")
                    val result=repo.list()
                    active=repo
                    entries=result
                    query=""
                }else{
                    val candidate=requireNotNull(active).read(item)
                    if(rules.any{it.rule.name==candidate.name && it.rule.raw.toString()==candidate.raw.toString()})
                        message="已安装相同内容，无需更新。"
                    else preview(candidate)
                }
            }catch(e:CancellationException){throw e}
            catch(_:java.io.IOException){message="连接失败，请检查网络并重试。"}
            catch(e:Exception){message=if(item==null)"无法读取目录，请检查 HTTPS 地址及索引格式。"
                else item.name+" · "+when(e.message){
                    "name mismatch" -> "规则名称与目录不一致"
                    "version mismatch" -> "规则版本已变化，请重新读取目录"
                    else -> "无法解析该规则的搜索或分集配置"
                }}
            finally{working=false}
        }
    }
    LaunchedEffect(custom){if(!custom && entries.isEmpty())fetch()}
    MediaSheet(onDismissRequest=close,title={Text("规则仓库")},dismissButton={TextButton(close){Text("返回")}},
        confirmButton={},text={
            Column(Modifier.fillMaxWidth()){
                Segments(listOf("KazumiRules","自定义"),if(custom)1 else 0){i->
                    if(!working && !checking){custom=i==1;entries=emptyList();active=null;message="";query=""}
                }
                if(custom)OutlinedTextField(base,{
                        base=it.take(2048);active=null;entries=emptyList();message=""
                    },Modifier.fillMaxWidth().padding(top=10.dp),singleLine=true,enabled=!working,
                    label={Text("HTTPS 目录或 index.json")},shape=RoundedCornerShape(16.dp))
                if(entries.isEmpty()){
                    Text(if(custom)"读取目录内的 index.json。只会从同一目录获取所选规则。"
                        else "从 GitHub 获取 KazumiRules 目录。",
                        Modifier.padding(vertical=12.dp),color=Muted,fontSize=14.sp,lineHeight=21.sp)
                    Button({fetch()},Modifier.fillMaxWidth().heightIn(min=48.dp),enabled=!working && (!custom || base.isNotBlank())){
                        Text("读取目录")
                    }
                }else{
                    OutlinedTextField(query,{query=it.take(80)},Modifier.fillMaxWidth().padding(top=10.dp),
                        singleLine=true,shape=RoundedCornerShape(16.dp),placeholder={Text("搜索 "+entries.size+" 条规则")},
                        leadingIcon={Icon(Icons.Default.Search,null)})
                    if(!custom && entries.size<=50){
                        Row(verticalAlignment=Alignment.CenterVertically){
                            Text(if(checking)"已测 ${checks.size} / ${entries.size}"
                                else if(checks.isEmpty())"12 月 28 日实测 · 仅标异常"
                                else "本机结果 · 搜索正常 ${checks.values.count {it==directOK}} / ${entries.size}",
                                Modifier.weight(1f),fontSize=12.sp,color=Muted)
                            TextButton({testDirect()},enabled=!working && !checking){Text("检测直连")}
                        }
                        if(!checking)Text("检测会向各站搜索“柯南”，不使用 HTTP 代理。",fontSize=12.sp,color=Muted)
                    }
                    val remaining=entries.count {row->rules.none {it.rule.name.equals(row.name,true)}}
                    Button({install(entries)},Modifier.fillMaxWidth().padding(top=10.dp).heightIn(min=48.dp),enabled=!working && remaining>0){
                        Text(when {
                            total>0 -> "正在安装  $completed / $total"
                            remaining==0 -> "已全部安装"
                            else -> "一键安装全部  ·  $remaining"
                        })
                    }
                    Text((active?.origin ?: "")+" · 新规则安装后启用。自动搜源会向启用站点发送公开片名，可在视频源设置关闭。仅安装可信且有权使用的规则。",
                        Modifier.padding(vertical=7.dp),fontSize=12.sp,color=Muted,lineHeight=18.sp)
                }
                if(working)LinearProgressIndicator(Modifier.fillMaxWidth().padding(top=6.dp))
                if(message.isNotEmpty())Text(message,Modifier.padding(vertical=8.dp),color=Teal,fontSize=14.sp)
                if(entries.isNotEmpty()){
                    val visible=entries.filter {it.name.contains(query.trim(),true)}
                    if(visible.isEmpty())Text("没有匹配的规则",Modifier.padding(14.dp),color=Muted)
                    LazyColumn(Modifier.fillMaxWidth().weight(1f,false)){
                        items(visible,key={it.name}){row->
                            val installed=rules.firstOrNull {it.rule.name==row.name}
                            Row(Modifier.fillMaxWidth().clickable(enabled=!working){fetch(row)}.heightIn(min=62.dp).padding(vertical=5.dp),
                                verticalAlignment=Alignment.CenterVertically){
                                Column(Modifier.weight(1f)){
                                    Text(row.name,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
                                    val status=if(custom)null else checks[row] ?: if(!checking)directSnapshot(row) else null
                                    if(status!=null)Text(status,fontSize=12.sp,lineHeight=16.sp,
                                        color=if(status==directOK)Teal else MaterialTheme.colorScheme.error)
                                    val version=installed?.rule?.raw?.text("version")?.ifEmpty{"未标注"}
                                    Text("目录 "+row.version+(if(version!=null)"    已装 "+version else ""),
                                        fontSize=13.sp,color=Muted,maxLines=1,overflow=TextOverflow.Ellipsis)
                                }
                                if(installed==null){
                                    TextButton({fetch(row)},enabled=!working){Text("预览")}
                                    FilledTonalButton({install(listOf(row))},enabled=!working){Text("安装")}
                                }else if(installed.rule.raw.text("version")!=row.version){
                                    TextButton({fetch(row)},enabled=!working){Text("对比更新")}
                                }else Text(if(installed.enabled)"已安装" else "已停用",color=Muted)
                            }
                            HorizontalDivider(color=Mist)
                        }
                    }
                }
            }
        })
}

@Composable
internal fun ReviewRule(next:Rule,old:StoredRule?,rollback:Boolean,close:()->Unit,confirm:()->Unit){
    val action=when{rollback->"恢复上一版";old!=null->"替换规则";else->"安装规则"}
    AlertDialog(onDismissRequest=close,title={Text(action)},text={
        Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(next.name,fontWeight=FontWeight.Bold,fontSize=18.sp)
            Text(next.summary,color=Teal)
            if(old!=null){
                Text("原版本 "+old.rule.raw.text("version").ifBlank{"未标注"}+" · "+old.rule.domain)
            }
            Text("待安装 "+next.raw.text("version").ifBlank{"未标注"})
            Text(remember(next){next.locations().joinToString("\n")},fontWeight=FontWeight.Medium)
            if(old!=null && (old.rule.domain!=next.domain || old.rule.local!=null || next.local!=null))
                Text("域名或本地索引发生变化。旧绑定将暂停使用，请重新核对分集。",color=MaterialTheme.colorScheme.error)
            Text(if(old==null)"安装后启用，搜源时会发送片名。仅安装可信且有权使用的规则。" else "更换后保持停用，核对后请手动启用。",color=Muted)
        }
    },confirmButton={TextButton(confirm){Text(action)}},dismissButton={TextButton(close){Text("取消")}})
}
