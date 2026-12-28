package net.kazumi.mobile

import java.io.File
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import okhttp3.HttpUrl.Companion.toHttpUrl

class DirectTest {
    private val assets=File("src/main/assets")
    @Test fun titlesAndRules(){
        val index=assets.resolve("bangumi-titles.tsv").useLines {TitleIndex(it)}
        assertEquals(137937,index.search("狐妖小红娘").first().id)
        val show=index.search("一人之下").first()
        assertEquals(175457,show.id)
        for(name in listOf("mdzy","guangsu")){
            val rule=Rule(JSONObject(assets.resolve("$name.json").readText()))
            val hit=Hit(rule,"一人之下 第一季","a")
            val arc=show.copy(title="狐妖小红娘1 下沙篇",original="狐妖小红娘 下沙篇")
            assertEquals("狐妖小红娘",arc.firstArcSeries())
            assertNull(arc.copy(title="狐妖小红娘2 王权篇").firstArcSeries())
            assertEquals(hit,uniqueHit(show,listOf(hit)))
            assertNull(uniqueHit(show,listOf(hit,hit.copy(token="b"))))
            assertNull(uniqueHit(show,listOf(hit.copy(title="一人之下 第二季"))))
        }
    }
    @Test fun sizedCoverRedirects(){
        val origin="https://api.agm.lat/v0/subjects/137937/image?type=common".toHttpUrl()
        val image="https://lain.agm.lat/r/400/pic/cover/l/f9/61/137937_APuc8.jpg"
        assertTrue(coverRedirect(origin,image.toHttpUrl()))
        assertTrue(coverRedirect(origin,image.replace("/r/400","").toHttpUrl()))
        assertFalse(coverRedirect(origin,image.replace("agm.lat","other.test").toHttpUrl()))
        assertFalse(coverRedirect(origin,image.replace("/pic/cover/","/downloads/").toHttpUrl()))
        assertFalse(coverRedirect(origin,image.replace("https","http").toHttpUrl()))
    }
    @Test fun isolatePosters(){
        val health=PosterHealth()
        val urls=listOf("https://lain.bgm.tv/a","https://lain.agm.lat/a")
        health.failure(urls.first(),java.io.IOException("404"))
        assertEquals(urls,health.order("cover",urls))
        health.failure(urls.first(),java.net.ConnectException())
        assertEquals(urls.drop(1),health.order("cover",urls))
        health.reset()
        health.success("subject",urls.last())
        assertEquals(urls,health.order("cover",urls))
        assertEquals(urls.reversed(),health.order("subject",urls))
    }
    @Test fun slowPrimary(){
        val winner=LinePool().run("week",false,"",false){
            if(it==officialApi)Thread.sleep(3000)
            it
        }
        assertEquals(encryptedApi,winner)
    }
}
