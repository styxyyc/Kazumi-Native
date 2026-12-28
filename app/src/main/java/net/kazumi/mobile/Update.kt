package net.kazumi.mobile

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

private const val repo="styxyyc/Kazumi-Native"
private const val releases="https://github.com/$repo/releases"
private const val maxSize=256L*1024*1024
internal data class AndroidUpdate(val version:String,val size:Long,val hash:String,val assetId:Long=0,val base:String=version){
    val tag get()="android-v$base"
    val name get()=if(base==version)"Kazumi-Android-$version.apk" else "Kazumi-Restore-$version.apk"
    val url get()="$releases/download/$tag/$name"
}
private val versionPattern=Regex("""(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})""")
private fun versionOrder(version:String):Long{
    require(versionPattern.matches(version))
    return version.split('.').fold(0L){v,n->v*1000000L+n.toLong()}
}

internal fun latestAndroid(rows:JSONArray,current:String):AndroidUpdate?{
    val candidates=rows.rows().mapNotNull {release->
        val tag=release.text("tag_name")
        val version=tag.removePrefix("android-v")
        if(release.optBoolean("prerelease") || release.optBoolean("draft") || version==tag || !versionPattern.matches(version))return@mapNotNull null
        val name="Kazumi-Android-$version.apk"
        val asset=release.optJSONArray("assets")?.rows()?.singleOrNull {
            it.text("name")==name && it.text("state")=="uploaded"
        } ?: return@mapNotNull null
        val update=AndroidUpdate(version,asset.optLong("size"),asset.text("digest").removePrefix("sha256:"),asset.optLong("id"))
        if(asset.text("browser_download_url")==update.url)update else null
    }
    val latest=candidates.maxByOrNull {versionOrder(it.version)} ?: throw IOException("No Android release")
    if(versionOrder(latest.version)<=versionOrder(current))return null
    require(latest.size in 1..maxSize && latest.hash.matches(Regex("[a-f0-9]{64}")))
    return latest
}

private val updateClient by lazy {
    OkHttpClient.Builder().followSslRedirects(false)
        .connectTimeout(6,TimeUnit.SECONDS).readTimeout(15,TimeUnit.SECONDS)
        .addNetworkInterceptor {chain->
            val url=chain.request().url
            if(!url.isHttps || url.host !in setOf("api.github.com","github.com","release-assets.githubusercontent.com","objects.githubusercontent.com","raw.githubusercontent.com","cdn.jsdelivr.net","gh-proxy.com"))
                throw IOException("Unexpected GitHub redirect")
            chain.proceed(chain.request())
        }.build()
}
private fun updateCall(url:String,binary:Boolean=false)=updateClient.newCall(Request.Builder().url(url)
    .header("Accept",if(binary)"application/octet-stream" else "application/json")
    .header("User-Agent","Kazumi-Android ($repo)").build())

private fun directNetwork(context:Context):Boolean {
    val manager=context.getSystemService(android.net.ConnectivityManager::class.java) ?:return false
    val network=manager.activeNetwork ?:return false
    val caps=manager.getNetworkCapabilities(network) ?:return false
    return !caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN) &&
        manager.defaultProxy==null && manager.getLinkProperties(network)?.httpProxy==null
}

internal fun metadataUrls(direct:Boolean):List<String>{
    val api="https://api.github.com/repos/$repo/releases?per_page=30&page=1"
    val raw="https://raw.githubusercontent.com/$repo/android/updates/android.json"
    val cdn="https://cdn.jsdelivr.net/gh/$repo@android/updates/android.json"
    return if(direct)listOf(cdn,raw,api) else listOf(api,raw,cdn)
}

internal fun downloadUrls(update:AndroidUpdate,direct:Boolean):List<String>{
    val backup="https://gh-proxy.com/"+update.url
    return buildList {
        if(direct)add(backup)
        if(update.assetId>0)add("https://api.github.com/repos/$repo/releases/assets/${update.assetId}")
        add(update.url)
        if(!direct)add(backup)
    }
}

internal const val series="0.5.5"
internal fun compatibleReleases(rows:JSONArray,current:String):List<AndroidUpdate>{
    val latest=latestAndroid(rows,current)
    val release=rows.rows().firstOrNull {it.text("tag_name")=="android-v$series" &&
        !it.optBoolean("draft") && !it.optBoolean("prerelease")}
    val assets=release?.optJSONArray("assets")?.rows().orEmpty()
    val history=listOf(series,"0.5.4","0.5.2").filter {it!=current}.mapNotNull {version->
        val entry=assets.singleOrNull {it.text("name")==AndroidUpdate(version,0,"",base=series).name &&
            it.text("state")=="uploaded"} ?: return@mapNotNull null
        AndroidUpdate(version,entry.optLong("size"),entry.text("digest").removePrefix("sha256:"),
            entry.optLong("id"),series).takeIf {it.url==entry.text("browser_download_url") &&
            it.size in 1..maxSize && it.hash.matches(Regex("[a-f0-9]{64}"))}
    }
    return (listOfNotNull(latest)+history).distinctBy {it.version}
}

internal fun checkRelease(current:String,direct:Boolean=false)=
    releaseChoices(current,direct).firstOrNull {versionOrder(it.version)>versionOrder(current)}

private fun releaseChoices(current:String,direct:Boolean):List<AndroidUpdate>{
    var result:List<AndroidUpdate>?=null
    for(url in metadataUrls(direct)){
        try{
            val rows=updateCall(url).apply {timeout().timeout(6,TimeUnit.SECONDS)}.execute().use {
                if(!it.isSuccessful)throw IOException()
                val src=requireNotNull(it.body).source()
                require(!src.request(4L*1024*1024))
                JSONArray(src.readUtf8())
            }
            val choices=compatibleReleases(rows,current)
            if(choices.isNotEmpty() && rows.rows().any {it.text("tag_name")=="android-v$series"})return choices
            if(result==null || choices.size>result.size)result=choices
        }catch(_:Exception){}
    }
    return result ?: throw IOException("No Android release")
}

internal fun verifyDownload(file:File,update:AndroidUpdate){
    require(file.length()==update.size)
    val digest=MessageDigest.getInstance("SHA-256")
    file.inputStream().use {input->
        val buf=ByteArray(65536)
        while(true){
            val count=input.read(buf)
            if(count<0)break
            digest.update(buf,0,count)
        }
    }
    require(digest.digest().joinToString(""){"%02x".format(it)}==update.hash)
}

private fun verifyPackage(context:Context,file:File,update:AndroidUpdate){
    verifyDownload(file,update)
    val pm=context.packageManager
    val flags=PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong())
    val current=pm.getPackageInfo(context.packageName,flags)
    val apk=requireNotNull(pm.getPackageArchiveInfo(file.path,flags))
    require(apk.packageName==current.packageName && (apk.longVersionCode>current.longVersionCode ||
        (update.base==series && apk.longVersionCode==current.longVersionCode && apk.longVersionCode==21L &&
            update.version!=current.versionName)) &&
        apk.versionName==update.version)
    val installed=requireNotNull(current.signingInfo).apkContentsSigners.toSet()
    val candidate=requireNotNull(apk.signingInfo)
    val signers=candidate.apkContentsSigners.toSet()
    val lineage=candidate.signingCertificateHistory?.toSet().orEmpty()
    require(installed.isNotEmpty() && (installed==signers ||
        (installed.size==1 && signers.size==1 && lineage.containsAll(installed))))
}

internal suspend fun downloadRelease(root:File,update:AndroidUpdate,direct:Boolean=false,progress:(Int)->Unit):File =
    raceDownload(root,update,downloadUrls(update,direct).associateWith {url->{updateCall(url,true)}},progress)

internal suspend fun raceDownload(root:File,update:AndroidUpdate,
    routes:Map<String,()->okhttp3.Call>,progress:(Int)->Unit):File {
    require(update.size in 1..maxSize)
    root.mkdirs()
    val remaining=routes.toMutableMap()
    var failure:Exception?=null
    while(remaining.isNotEmpty()){
        currentCoroutineContext().ensureActive()
        progress(-1)
        val calls=remaining.mapValues {it.value()}
        val winner=java.util.concurrent.atomic.AtomicReference<String?>()
        val left=java.util.concurrent.atomic.AtomicInteger(calls.size)
        try {
            return suspendCancellableCoroutine {continuation->
                continuation.invokeOnCancellation {calls.values.forEach {it.cancel()}}
                for((url,call) in calls)call.enqueue(object:okhttp3.Callback{
                    private fun failed(error:Exception){
                        if(left.decrementAndGet()==0 && continuation.isActive)
                            continuation.resumeWith(Result.failure(error))
                    }
                    override fun onFailure(call:okhttp3.Call,e:IOException)=failed(e)
                    override fun onResponse(call:okhttp3.Call,response:okhttp3.Response){
                        var partial:File?=null
                        try {
                            response.use {
                                if(it.code!=200)throw IOException("HTTP ${it.code}")
                                val body=requireNotNull(it.body)
                                require(body.contentLength() in listOf(-1L,update.size))
                                val src=body.source()
                                val sample=minOf(update.size,192L*1024)
                                if(!src.request(sample) || src.buffer[0]!=80.toByte() ||
                                    src.buffer[1]!=75.toByte())throw IOException("Invalid APK")
                                if(!continuation.isActive || !winner.compareAndSet(null,url))throw IOException("Lost race")
                                calls.values.filter {other->other!==call}.forEach {other->other.cancel()}
                                val file=File.createTempFile("release-",".apk",root)
                                partial=file
                                var total=0L
                                var last=-1
                                file.outputStream().use {out->
                                    val buffer=ByteArray(65536)
                                    while(continuation.isActive){
                                        val n=src.read(buffer)
                                        if(n<0)break
                                        total+=n
                                        require(total<=update.size)
                                        out.write(buffer,0,n)
                                        val percent=(total*100/update.size).toInt()
                                        if(percent!=last){progress(percent);last=percent}
                                    }
                                }
                                if(!continuation.isActive)throw IOException("Cancelled")
                                verifyDownload(file,update)
                                continuation.resumeWith(Result.success(file))
                                partial=null
                            }
                        }catch(e:Exception){partial?.delete();failed(e)}
                    }
                })
            }
        }catch(e:CancellationException){throw e}
        catch(e:Exception){
            failure=e
            remaining.remove(winner.get() ?: break)
        }
    }
    throw IOException("Download failed",failure)
}

@Composable
internal fun UpdateDialog(close:()->Unit){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val current=remember {context.packageManager.getPackageInfo(context.packageName,0).versionName.orEmpty()}
    var choices by remember {mutableStateOf(emptyList<AndroidUpdate>())}
    var expanded by remember {mutableStateOf(false)}
    var next by remember {mutableStateOf<AndroidUpdate?>(null)}
    var busy by remember {mutableStateOf(true)}
    var error by remember {mutableStateOf("")}
    var progress by remember {mutableIntStateOf(-1)}
    var retry by remember {mutableIntStateOf(0)}
    var ready by remember {mutableStateOf<File?>(null)}
    var needsAccess by remember {mutableStateOf(false)}
    val root=remember {context.cacheDir.resolve("updates")}
    LaunchedEffect(retry){
        busy=true
        error=""
        try {
            choices=withContext(Dispatchers.IO){
                root.listFiles()?.filter {it.extension=="apk" && it.lastModified()<System.currentTimeMillis()-86400000L}
                    ?.forEach {it.delete()}
                releaseChoices(current,directNetwork(context))
            }
            next=choices.firstOrNull {versionOrder(it.version)>versionOrder(current)}
        }catch(e:CancellationException){throw e}
        catch(_:Exception){error="未能从 GitHub 获取 Android 版本，请重试。"}
        finally{busy=false}
    }
    fun install(update:AndroidUpdate){
        busy=true
        error=""
        scope.launch {
            try {
                val file=withContext(Dispatchers.IO){
                    val apk=ready ?: downloadRelease(root,update,directNetwork(context)){progress=it}
                    try {verifyPackage(context,apk,update)}
                    catch(e:Exception){apk.delete();throw e}
                    apk
                }
                ready=file
                if(!context.packageManager.canRequestPackageInstalls()){
                    needsAccess=true
                    context.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+context.packageName)))
                }else{
                    val uri=FileProvider.getUriForFile(context,context.packageName+".updates",file)
                    context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    close()
                }
            }catch(e:CancellationException){throw e}
            catch(_:IllegalArgumentException){ready=null;error="安装包校验未通过，已停止安装。"}
            catch(_:Exception){error=if(ready==null)"下载失败，请重试或打开 GitHub。" else "无法启动系统安装程序，请检查安装权限。"}
            finally{busy=false;progress=-1}
        }
    }
    AlertDialog(onDismissRequest=close,title={Text("检查更新")},text={
        Column(verticalArrangement=Arrangement.spacedBy(10.dp)){
            Text("当前版本  $current",color=Muted)
            val update=next
            if(choices.isNotEmpty() && !busy)Box {
                TextButton({expanded=true}){Text("选择版本 · 历史回退  ▾")}
                DropdownMenu(expanded,{expanded=false}){
                    choices.forEach {item->
                        DropdownMenuItem({Text(item.version+if(versionOrder(item.version)<versionOrder(current))"  ·  回退" else "  ·  更新")},{
                            expanded=false
                            if(next!=item){
                                next=item
                                ready=null
                                needsAccess=false
                                error=""
                            }
                        })
                    }
                }
            }
            if(update!=null){
                Text("Kazumi ${update.version} · ${update.size/1048576} MB")
                if(versionOrder(update.version)<versionOrder(current))
                    Text("将覆盖安装旧版功能并保留新版更新器。请先备份重要数据，旧版可能无法识别新设置。无需卸载。")
            }
            when {
                error.isNotEmpty()->Text(error,color=MaterialTheme.colorScheme.error)
                busy && update==null->Text("正在检查 GitHub 发布版本…")
                busy->Text(if(progress in 0..99)"正在下载  $progress%" else if(progress==100)"正在校验安装包…" else "正在比较下载速度…")
                update==null->Text("已是最新版本")
                needsAccess->Text("请在系统设置中允许安装此来源的应用，返回后点「继续安装」。")
                else->Text("同时测速 GitHub 和备用线路，校验通过后由系统确认安装。")
            }
            if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
            TextButton({
                val url=next?.let {"$releases/tag/${it.tag}"} ?: releases
                runCatching {context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)))}
                    .onFailure {error="未找到可用浏览器。"}
            }){Text("查看 GitHub 发布页")}
        }
    },confirmButton={
        if(!busy)next?.let {update->
            TextButton({install(update)}){Text(if(ready!=null)"继续安装" else if(versionOrder(update.version)<versionOrder(current))"下载并回退" else "下载并安装")}
        } ?: if(error.isNotEmpty())TextButton({retry++}){Text("重试")} else Unit
    },dismissButton={TextButton(close){Text(if(busy)"取消" else "关闭")}})
}
