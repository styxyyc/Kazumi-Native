package net.kazumi.mobile

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CoreTest {
    private val show = Show(12,"暮色湖畔","Dusk","",12,"2026","","")
    private fun files(vararg names: String) = names.map {Source("content://test/$it",it)}
    @Test fun explicitNumbers() {
        listOf("暮色湖畔 S01E02.mp4","暮色湖畔 第02话.m4v","暮色湖畔 [02][1080p].mkv",
            "暮色湖畔 - 02 · 末班车.mp4","暮色湖畔 EP02.mp4","暮色湖畔 【０２】.mp4").forEach {
            assertEquals(it,2,Matching.number(it))
        }
    }
    @Test fun ambiguousFilesRequireReview() {
        listOf("2026.mkv","SP2.mp4","PV-01.mkv","暮色湖畔 E01 E02.mp4","暮色湖畔 E02-03.mp4",
            "暮色湖畔 [720].mp4","暮色湖畔 E01.5.mp4","暮色湖畔 1至3.mp4","暮色湖畔 [1080p].mkv","暮色湖畔 第0集.mp4").forEach { assertNull(it,Matching.number(it)) }
    }
    @Test fun preservesGapsAndChecksTitles() {
        val list = files("暮色湖畔 S01E02.mp4","Dusk - 04.mp4","其他 第03集.mp4","未知.mp4")
        assertEquals(listOf(2,4,null,null),Matching.targets(show,list,1))
    }
    @Test fun conflictingNumbersAreNotPicked() {
        assertEquals(listOf(null,null),Matching.targets(show,files("暮色湖畔 E02.mp4","Dusk EP02.mp4"),1))
    }
    @Test fun manualSingleOverride() {
        assertEquals(listOf(13),Matching.targets(show,files("别名 E01.mp4"),13))
    }
    @Test fun secureLinks() {
        assertNotNull(Source.fromUrl("https://example.org/show/1.m3u8?t=1"))
        listOf("http://example.org/","file:///sdcard/1","javascript:abc","https://me:pass@example.org/",
            "content://test/2","").forEach {assertNull(Source.fromUrl(it))}
    }
    @Test fun seasonKeysAndPublicOrdinals() {
        val rows = JSONArray("""[{"type":0,"subject_id":12,"id":2,"ep":2,"sort":14},
          {"type":0,"subject_id":12,"id":1,"ep":1,"sort":13},{"type":0,"subject_id":12,"id":1,"ep":1,"sort":13},
          {"subject_id":13,"id":3,"ep":3,"sort":15},{"subject_id":12,"type":1,"id":4}]""")
        val episodes = published(rows.rows(),12)
        assertEquals(listOf(1,2),episodes.map{it.number})
        assertEquals(listOf("13","14"),episodes.map{it.label})
        assertEquals(episodes,episodes.map {Episode.read(it.json())})
    }
    @Test fun cumulativeLabelsAreNotLocalKeys() {
        val eps = published(JSONArray("""[{"type":0,"id":10,"ep":13,"sort":13},{"type":0,"id":11,"ep":14,"sort":14}]""").rows(),12)
        assertEquals(listOf(1,2),eps.map {it.number})
    }
    @Test fun roundTrip() {
        assertEquals(show,Show.read(JSONObject(show.json().toString())))
        val mark = Mark(2,80000L,150000L,112L,false)
        assertEquals(mark,Mark.read(JSONObject(mark.json().toString())))
        assertEquals("01:20",stamp(mark.resume))
        assertEquals(0L,mark.copy(completed=true).resume)
        assertEquals("1:01:01",stamp(3661000))
        val file = Source("content://test/任意","文件.mp4")
        assertEquals(file,Source.read(file.json()))
    }
    @Test fun catalogFiltersAndUpgradesCover() {
        val items = JSONArray("""[{"id":1,"name":"测试","images":{"common":"http://lain.bgm.tv/cover.jpg"}},
          {"id":2,"type":4,"name":"漫画"},{"id":3,"name":"隐藏","nsfw":true},{"id":1,"name":"重复"}]""").shows()
        assertEquals("https://lain.bgm.tv/cover.jpg",items.single().image)
        assertTrue(items.single().matches("测"))
    }
}
