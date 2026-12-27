package net.kazumi.mobile

import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class DiscoveryCacheTest {
    private val time=Instant.parse("2026-12-28T10:00:00Z").toEpochMilli()
    private val work=Show(44,"天空","","https://example.org/a.jpg",12,"2026","8.5","介绍",tags=listOf("tag"))
    @Test fun onlyPublicSummariesAreRetained() {
        val page=FeedPage(Feed.POPULAR,time,mapOf(0 to listOf(work,work,work.copy(id=-4,title="本地片名"))))
        val raw=page.encode()
        assertFalse(raw.contains("本地片名"))
        assertFalse(raw.contains("介绍"))
        assertEquals(listOf(44),FeedPage.decode(Feed.POPULAR,raw,time)?.rows?.get(0)?.map {it.id})
        assertNull(FeedPage.decode(Feed.WEEK,raw,time))
    }
    @Test fun weekIsCompleteAndExpires() {
        val page=FeedPage(Feed.WEEK,time,(1..7).associateWith {listOf(work.copy(id=it))})
        val raw=page.encode()
        assertEquals(7,FeedPage.decode(Feed.WEEK,raw,time)?.rows?.size)
        assertNull(FeedPage.decode(Feed.WEEK,raw,time-1))
        assertNull(FeedPage.decode(Feed.WEEK,raw,time+8L*86400000))
        assertNull(FeedPage.decode(Feed.WEEK,"{",time))
    }
    @Test fun unescapeOnlyNamesFromNetwork() {
        val raw=work.copy(title="甲&amp;乙 &#x2665;",image="https://example.org?a=1&amp;b=2")
        val list=org.json.JSONArray().put(raw.json())
        assertEquals(raw.title,list.shows().single().title)
        assertEquals("甲&乙 ♥",list.shows(publicApi=true).single().title)
        assertEquals(raw.image,list.shows(publicApi=true).single().image)
    }
    @Test fun previousQuarterIsNeverCurrent() {
        val page=FeedPage(Feed.SEASON,time,mapOf(0 to listOf(work)))
        assertTrue(page.freshEnough(time+86400000,ZoneOffset.UTC))
        assertFalse(page.freshEnough(time+5L*86400000,ZoneOffset.UTC))
    }
}
