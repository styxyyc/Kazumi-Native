package net.kazumi.mobile

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ArchiveTest {
    private val work=Show(5,"演示","example","https://img.example.org/s.jpg?secret=token",12,"2026","8.1","简介")
    private val mark=Mark(2,79875,120400,2000,false)
    private val item=Entry(work,true,Filing(3,setOf("清单"),3500),mapOf(2 to mark),90,85)
    private val personal=Entry(work.copy(id=-1,title="本机剧"),true)
    private val archive=Archive(listOf(item,personal),setOf("清单"))
    @Test fun publicExportAndAppleV1(){
        val text=archive.encode(false)
        assertFalse(text.contains("本机剧"))
        assertFalse(text.contains("token"))
        val entry=JSONObject(text).getJSONObject("entries").getJSONObject("5")
        assertEquals(0,entry.getJSONObject("links").length())
        assertEquals(79.875,entry.getJSONObject("progress").getJSONObject("2").getDouble("elapsed"),0.0001)
        assertEquals(item.copy(show=work.copy(image="")),Archive.decode(text).entries.single())
        assertEquals(0,archive.plan(Archive.decode(archive.encode(true))).updates.size)
    }
    @Test fun badInputIsRejectedBeforeWriting(){
        val raw=JSONObject(archive.encode(false))
        val episode=raw.getJSONObject("entries").getJSONObject("5").getJSONObject("progress").getJSONObject("2")
        episode.put("episode",1)
        assertThrows(IllegalArgumentException::class.java){Archive.decode(raw.toString())}
        episode.put("episode",2).put("updated",Long.MAX_VALUE)
        assertThrows(IllegalArgumentException::class.java){Archive.decode(raw.toString())}
        assertThrows(IllegalArgumentException::class.java){Archive.decode(raw.put("version",2).toString())}
    }
    @Test fun preserveLegacyLikesAndIndependentProgress(){
        val old=item.copy(filing=Filing(),intro=0)
        val next=mark.copy(time=81000,updated=2001)
        val merged=old.merge(item.copy(favorite=false,marks=mapOf(2 to next)))
        assertEquals(next,merged.marks[2])
        assertEquals(3,merged.filing.status)
        assertTrue(merged.favorite)
        assertEquals(merged,merged.merge(old))
        assertEquals(0,Entry(work,true).filing.status)
    }
    @Test fun skipPrivateConflictAndKeepLargePortableKey(){
        val other=personal.copy(show=personal.show.copy(title="其他私人作品"))
        assertEquals(1,archive.plan(Archive(listOf(other),emptySet())).skipped)
        val added=archive.plan(Archive(listOf(other.copy(portableId=-9000000001L)),emptySet())).updates.single()
        assertEquals(-2,added.show.id)
        assertEquals(-9000000001L,added.portableId)
    }
}
