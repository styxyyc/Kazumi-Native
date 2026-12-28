package net.kazumi.mobile

import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class WarmCacheTest {
    @Test fun futureDays(){
        fun title(id:Int)=Show(id,"Title $id","","",0,"","","")
        val days=upcomingRows(java.time.LocalDate.of(2026,12,27),
            mapOf(1 to listOf(title(1),title(2)),2 to listOf(title(2),title(3))),setOf(1))
        assertEquals(listOf("明日放送","周二放送"),days.keys.toList())
        assertEquals(listOf(2,3),days.values.flatten().map {it.id})
        assertEquals("2025 年秋季精选",Quarter(2026,1).move(-1).archiveTitle)
    }
    @Test fun offlineArchive()=runBlocking {
        val root=java.nio.file.Files.createTempDirectory("archive-test").toFile()
        try {
            val q=Quarter(2026,2)
            val item=Show(42,"Title","","",0,"","","")
            DiscoveryCache(root).saveArchive(q,listOf(item))
            assertEquals("Title",DiscoveryCache(root).archive(q)?.single()?.title)
            assertNull(DiscoveryCache(root).archive(q.move(-1)))
        } finally { root.deleteRecursively() }
        Unit
    }
    @Test fun premiereOrder(){
        fun show(id:Int,day:String)=Show.read(org.json.JSONObject().put("id",id).put("name","Title").put("date",day))
        val items=listOf(show(1,"2026-11-23"),show(2,"2026-12-28"),show(3,"2026-12-29"),
            show(4,"2026"),show(5,"2026-02-30"),show(2,"2026-12-28"))
        val restored=items.map {Show.read(it.json())}
        assertEquals(listOf(2,1),premieres(restored,java.time.LocalDate.of(2026,12,28)).map {it.id})
    }
    @Test fun sizes(){
        val url="https://api.bgm.tv/v0/subjects/400602/image?type=large"
        assertTrue(artworkChoices(url,false,true).single().contains("w=320"))
        assertFalse(artworkChoices(url,true,true).single().contains("w=320"))
    }
    @Test fun expiry(){
        assertFalse(recentlyLoaded(0,5,15))
        assertFalse(recentlyLoaded(100,99,15))
        assertTrue(recentlyLoaded(100,900099,15))
        assertFalse(recentlyLoaded(100,900100,15))
    }
    @Test fun coalesces()=runBlocking {
        var now=1L
        var calls=0
        val cache=RecentValue<String,Int>{now}
        val values=List(10){async {cache.get("a"){yield();++calls}}}.awaitAll()
        assertEquals(List(10){1},values)
        now+=120000
        assertEquals(2,cache.get("a"){++calls})
        assertEquals(3,cache.get("b"){++calls})
    }
}
