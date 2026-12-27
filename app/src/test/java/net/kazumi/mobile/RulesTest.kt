package net.kazumi.mobile

import org.junit.Test
import org.junit.Assert.*
import org.json.JSONObject
import kotlinx.coroutines.runBlocking

class RulesTest {
    private val spec="""{
        "api":"10","name":"验证","searchMode":"api","chapterMode":"api",
        "searchApiConfig":{"request":{"method":"GET","url":"https://catalog.example.org/query",
          "query":{"wd":"@keyword"}},"listPath":"$.data[*]","namePath":"$.title","sourcePath":"$.id"},
        "chapterApiConfig":{"request":{"method":"GET","url":"https://catalog.example.org/show","query":{"key":"@source"}},
          "format":"delimited","roadNamesPath":"$.list[0].names","roadEpisodesPath":"$.list[0].links"}
    }"""
    @Test fun jsonApi() {
        val r=Rule(JSONObject(spec))
        assertEquals("海 & 风",r.query("海 & 风").queryParameter("wd"))
        val h=r.results(JSONObject("""{"data":[{"title":"海风","id":13}]}""")).single()
        assertEquals("13",h.token)
        val rows=r.parse(JSONObject("""{"list":[{"names":"A|||B","links":"第1集|https://video.example.org/1.mp4#03|https://video.example.org/3.mp4|||2|https://video.example.org/2.mp4"}]}""".replace('|', '$')))
        assertEquals(listOf(1,3,2),rows.map {it.number})
        assertEquals("B",rows.last().road)
        assertFalse(binding(StoredRule("r",r,true),h,rows.first()).uri.contains("https:"))
    }
    @Test fun strictImport() {
        for(value in listOf("http://catalog.example.org","https://127.0.0.1","https://localhost","https://u:p@example.org"))
            assertTrue(runCatching {Rule(JSONObject(spec.replace("https://catalog.example.org",value)))}.isFailure)
        for(token in listOf("fixed","@source@source")) assertTrue(runCatching {
            Rule(JSONObject(spec.replace("@source",token))) }.isFailure)
    }
    @Test fun conflict() {
        val r=Rule(JSONObject(spec))
        val h=Hit(r,"海 风","1")
        val s=Show(2,"海风","", "",12,"","","")
        assertEquals(h,uniqueHit(s,listOf(h)))
        assertNull(uniqueHit(s,listOf(h,h.copy(token="2"))))
        assertNull(uniqueHit(s,listOf(h.copy(title="海风 第二季"))))
        for(label in listOf("PV","01-02","1.5","0","SP2")) assertNull(Clip("A",label,"").number)
    }
    @Test fun staticVideo() {
        val page="https://catalog.example.org/watch/1"
        assertEquals("https://catalog.example.org/ep.mp4",staticMedia("<video><source src='../ep.mp4'></video>",page))
        assertTrue(runCatching {staticMedia("<script>video()</script>",page)}.isFailure)
        assertTrue(runCatching {staticMedia("<video src='file:///private'></video>",page)}.isFailure)
    }
    @Test fun localList()=runBlocking {
        val r=Rule(JSONObject("""{"name":"本机","library":[{"title":"海风","roads":"A","episodes":"第2话|https://video.example.org/2.mp4"}]}""".replace('|', '$')))
        val hit=r.find("海").single()
        assertEquals(2,r.clips(hit.token).single().number)
    }
}
