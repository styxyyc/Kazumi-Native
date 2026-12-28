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
internal data class AndroidUpdate(val version:String,val size:Long,val hash:String,val assetId:Long=0){
    val tag get()="android-v$version"
    val name get()="Kazumi-Android-$version.apk"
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

internal fun checkRelease(current:String,direct:Boolean=false):AndroidUpdate? {
    val urls=metadataUrls(direct)
    var checked=false
    var failure:Exception?=null
    for(url in urls){
        try {
            val rows=updateCall(url).execute().use {
                if(!it.isSuccessful)throw IOException("GitHub HTTP ${it.code}")
                val src=requireNotNull(it.body).source()
                require(!src.request(4L*1024*1024))
                JSONArray(src.readUtf8())
            }
            val offer=latestAndroid(rows,current)
            if(offer!=null || !direct || !url.startsWith("https://cdn.jsdelivr.net/"))return offer
            checked=true
        }catch(e:Exception){failure=e}
    }
    if(checked)return null
    throw IOException("No Android release",failure)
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
    require(apk.packageName==current.packageName && apk.longVersionCode>current.longVersionCode &&
        apk.versionName==update.version)
    val installed=requireNotNull(current.signingInfo).apkContentsSigners.toSet()
    val candidate=requireNotNull(apk.signingInfo)
    val signers=candidate.apkContentsSigners.toSet()
    val lineage=candidate.signingCertificateHistory?.toSet().orEmpty()
    require(installed.isNotEmpty() && (installed==signers ||
        (installed.size==1 && signers.size==1 && lineage.containsAll(installed))))
}

internal suspend fun downloadRelease(root:File,update:AndroidUpdate,direct:Boolean=false,progress:(Int)->Unit):File {
    val urls=downloadUrls(update,direct)
    var failure:Exception?=null
    for(url in urls){
        currentCoroutineContext().ensureActive()
        progress(0)
        try {return fetchApk(root,update,url,progress)}
        catch(e:CancellationException){throw e}
        catch(e:Exception){failure=e}
    }
    throw IOException("Download failed",failure)
}

private suspend fun fetchApk(root:File,update:AndroidUpdate,url:String,progress:(Int)->Unit):File {
    val file=File.createTempFile("release-",".apk",root)
    try {
        val call=updateCall(url,true)
        try {
            call.execute().use {response->
                if(!response.isSuccessful)throw IOException("GitHub HTTP ${response.code}")
                val input=requireNotNull(response.body).byteStream()
                file.outputStream().use {out->
                    val buffer=ByteArray(65536)
                    var total=0L
                    var last=-1
                    while(true){
                        currentCoroutineContext().ensureActive()
                        val count=input.read(buffer)
                        if(count<0)break
                        total+=count
                        require(total<=update.size && total<=maxSize)
                        out.write(buffer,0,count)
                        val percent=(total*100/update.size).toInt()
                        if(percent!=last){progress(percent);last=percent}
                    }
                }
            }
        }finally{call.cancel()}
        verifyDownload(file,update)
        return file
    }catch(e:Exception){file.delete();throw e}
}

@Composable
internal fun UpdateDialog(close:()->Unit){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val current=remember {context.packageManager.getPackageInfo(context.packageName,0).versionName.orEmpty()}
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
            next=withContext(Dispatchers.IO){
                root.listFiles()?.filter {it.extension=="apk" && it.lastModified()<System.currentTimeMillis()-86400000L}
                    ?.forEach {it.delete()}
                checkRelease(current,directNetwork(context))
            }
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
            if(update!=null)Text("新版 ${update.version} · Android 正式版 · ${update.size/1048576} MB")
            when {
                error.isNotEmpty()->Text(error,color=MaterialTheme.colorScheme.error)
                busy && update==null->Text("正在检查 GitHub 发布版本…")
                busy->Text(if(progress in 0..99)"正在下载  $progress%" else if(progress==100)"正在校验安装包…" else "正在准备安装…")
                update==null->Text("已是最新版本")
                needsAccess->Text("请在系统设置中允许安装此来源的应用，返回后点「继续安装」。")
                else->Text("直连优先使用 gh-proxy.com，使用 VPN 或系统代理时优先从 GitHub 下载。校验通过后由系统确认安装。")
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
            TextButton({install(update)}){Text(if(ready!=null)"继续安装" else "下载并安装")}
        } ?: if(error.isNotEmpty())TextButton({retry++}){Text("重试")} else Unit
    },dismissButton={TextButton(close){Text(if(busy)"取消" else "关闭")}})
}
