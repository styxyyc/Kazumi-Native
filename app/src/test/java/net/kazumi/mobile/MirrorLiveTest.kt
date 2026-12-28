package net.kazumi.mobile

import org.junit.Test
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import okhttp3.*
import org.json.*
import java.net.Proxy
import java.util.concurrent.TimeUnit

class MirrorLiveTest {
    @Test fun directPlaybackMetadata(){
        assumeTrue(System.getenv("KAZUMI_LIVE_TEST")=="1")
        val http=OkHttpClient.Builder().proxy(Proxy.NO_PROXY).dns(CatalogDns())
            .connectTimeout(4,TimeUnit.SECONDS).callTimeout(16,TimeUnit.SECONDS).build()
        fun bytes(url:String)=http.newCall(Request.Builder().url(url)
            .header("User-Agent","Kazumi-Android/0.4 (https://github.com/styxyyc/Kazumi-Native)").build())
            .execute().use {
                println("$url ${it.code}")
                check(it.isSuccessful)
                it.body!!.bytes()
            }
        fun get(path:String)=String(bytes(mirrorBase+path),Charsets.UTF_8)
        val route=MirrorRoute()
        val days=route.load({
            bytes("https://api.bgm.tv/calendar")
            throw java.io.IOException("exercise fallback even when upstream is available")
        },{mirrorDays(get("p1/calendar"),true)})
        assertTrue(days.values.flatten().any {it.title.isNotBlank()})
        val show=Show.read(mirrorSubject(JSONObject(get("p1/subjects/400602"))))
        assertEquals("葬送的芙莉莲",show.title)
        assertEquals(28,show.count)
        val eps=JSONObject(get("v0/episodes?subject_id=400602&type=0&limit=100&offset=0"))
        assertEquals(28,published(eps.getJSONArray("data").rows(),show.id).size)
        assertTrue(JSONArray(get("v0/subjects/400602/subjects")).shows().isNotEmpty())
        assertTrue(mirrorDays(get("kazumi/v1/calendar/season?start=2023-10-01&end=2023-12-31"),false).isNotEmpty())
        assertTrue(JSONObject(get("kazumi/v1/popular/subjects")).getJSONArray("data").length()>0)
        for(image in listOf(show.image,days.values.flatten().first {it.image.isNotBlank()}.image)){
            val url=artworkChoices(image,false,true).first()
            assertTrue(url.startsWith("https://wsrv.nl/"))
            assertTrue(bytes(url).size>1024)
        }
    }
}
