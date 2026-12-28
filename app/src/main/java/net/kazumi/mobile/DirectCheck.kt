package net.kazumi.mobile

import java.io.IOException
import java.net.Proxy
import kotlinx.coroutines.CancellationException

internal class SearchChallenge:IOException()
internal class RuleHttpError(val code:Int):IOException("HTTP $code")
internal const val directOK="直连搜索正常"
private val directClient by lazy {ruleClient.newBuilder().proxy(Proxy.NO_PROXY).build()}

internal suspend fun Rule.checkDirect(keyword:String):String=try {
    if(findUsing(keyword,directClient).isEmpty())"已连接，未匹配到结果" else directOK
} catch(e:CancellationException){throw e}
catch(_:SearchChallenge){"已连接 · 搜索需验证"}
catch(e:RuleHttpError){"直连搜索失败 · HTTP ${e.code}"}
catch(_:BlockedRuleAddress){"直连失败 · DNS 返回非公网地址"}
catch(_:java.net.UnknownHostException){"直连失败 · 域名解析异常"}
catch(_:javax.net.ssl.SSLException){"直连失败 · TLS 异常"}
catch(_:java.io.InterruptedIOException){"直连超时"}
catch(_:IOException){"直连失败 · 连接异常"}
catch(_:Exception){"搜索解析异常"}

internal fun directSnapshot(row:CatalogRule):String?=when(row) {
    CatalogRule("Fantuan","3.0"),CatalogRule("mutefun","1.6"),
    CatalogRule("xzh","1.0"),CatalogRule("zakoway","1.2")->"直连搜索失败 · HTTP 403"
    CatalogRule("moonci","1.1")->"直连失败 · 域名解析异常"
    CatalogRule("LMM","2.7")->"已连接 · 搜索需验证"
    else->null
}
