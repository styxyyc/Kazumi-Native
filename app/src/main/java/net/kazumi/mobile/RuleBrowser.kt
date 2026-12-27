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

@Composable
internal fun RuleBrowser(rules:List<StoredRule>,close:()->Unit,preview:(Rule)->Unit){
    val scope=rememberCoroutineScope()
    var base by remember {mutableStateOf("")}
    var query by remember {mutableStateOf("")}
    var custom by remember {mutableStateOf(false)}
    var entries by remember {mutableStateOf(emptyList<CatalogRule>())}
    var active by remember {mutableStateOf<RuleRepository?>(null)}
    var message by remember {mutableStateOf("")}
    var working by remember {mutableStateOf(false)}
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
            catch(_:Exception){message=if(item==null)"无法读取目录，请检查 HTTPS 地址及索引格式。"
                else "未安装。该规则不符合支持的格式，或名称、版本与目录不一致。"}
            finally{working=false}
        }
    }
    MediaSheet(onDismissRequest=close,title={Text("规则仓库")},dismissButton={TextButton(close){Text("返回")}},
        confirmButton={},text={
            Column(Modifier.fillMaxWidth()){
                Segments(listOf("KazumiRules","自定义"),if(custom)1 else 0){i->
                    if(!working){custom=i==1;entries=emptyList();active=null;message="";query=""}
                }
                if(custom)OutlinedTextField(base,{
                        base=it.take(2048);active=null;entries=emptyList();message=""
                    },Modifier.fillMaxWidth().padding(top=10.dp),singleLine=true,enabled=!working,
                    label={Text("HTTPS 目录或 index.json")},shape=RoundedCornerShape(16.dp))
                if(entries.isEmpty()){
                    Text(if(custom)"读取目录内的 index.json。只会从同一目录获取所选规则。"
                        else "从 GitHub 读取公开目录，再按需预览单条规则。不会自动安装，也不会向视频站点发送片名。",
                        Modifier.padding(vertical=12.dp),color=Muted,fontSize=14.sp,lineHeight=21.sp)
                    Button({fetch()},Modifier.fillMaxWidth().heightIn(min=48.dp),enabled=!working && (!custom || base.isNotBlank())){
                        Text("读取目录")
                    }
                }else{
                    OutlinedTextField(query,{query=it.take(80)},Modifier.fillMaxWidth().padding(top=10.dp),
                        singleLine=true,shape=RoundedCornerShape(16.dp),placeholder={Text("搜索 "+entries.size+" 条规则")},
                        leadingIcon={Icon(Icons.Default.Search,null)})
                    Text((active?.origin ?: "")+" · 仅支持本地索引和部分 API 10 规则",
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
                            Row(Modifier.fillMaxWidth().heightIn(min=62.dp).padding(vertical=5.dp),
                                verticalAlignment=Alignment.CenterVertically){
                                Column(Modifier.weight(1f)){
                                    Text(row.name,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
                                    val version=installed?.rule?.raw?.text("version")?.ifEmpty{"未标注"}
                                    Text("目录 "+row.version+(if(version!=null)"    已装 "+version else ""),
                                        fontSize=13.sp,color=Muted,maxLines=1,overflow=TextOverflow.Ellipsis)
                                }
                                TextButton({fetch(row)},enabled=!working){Text(if(installed==null)"预览" else "对比")}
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
            Text("请确认来源可信且有权访问。保存后保持停用，需手动启用。只保留上一版供恢复。",color=Muted)
        }
    },confirmButton={TextButton(confirm){Text(action)}},dismissButton={TextButton(close){Text("取消")}})
}
