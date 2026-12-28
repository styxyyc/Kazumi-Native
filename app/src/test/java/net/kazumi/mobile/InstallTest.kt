package net.kazumi.mobile

import org.junit.Test
import org.junit.Assert.*
import org.json.JSONObject
import okhttp3.HttpUrl.Companion.toHttpUrl

class InstallTest {
    private fun html(name:String="Example")=Rule(JSONObject("""{
        "api":"4","name":"$name","version":"1","baseURL":"https://catalog.example.org/",
        "searchURL":"https://catalog.example.org/search?q=@keyword","searchList":"//article",
        "searchName":"//h3/text()","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a",
        "useWebview":true
    }"""))
    @Test fun legacyRowsKeepNamesAndLinksTogether(){
        val rule=html()
        val url="https://catalog.example.org/".toHttpUrl()
        val results=rule.htmlHits("<article><h3>A</h3><a href='/a'>Go</a></article><article><h3>B</h3><a href='/b'>Go</a></article>",url)
        assertEquals(listOf("A","B"),results.map {it.title})
        assertEquals("https://catalog.example.org/b",results.last().token)
        val videos=rule.htmlClips("<ul><li><a href='/watch'>第2集</a></li></ul>",url)
        assertEquals(2,videos.single().number)
        assertEquals("https://catalog.example.org/watch",videos.single().url)
    }
    @Test fun batchPreservesExistingDisabledAndAvoidsDuplicates(){
        val old=StoredRule("old",html(),false)
        val next=mergeNewRules(listOf(old),listOf(html("example"),html("New"),html("New")))
        assertEquals(2,next.size)
        assertSame(old,next.first())
        assertTrue(next.last().enabled)
        assertEquals(next,mergeNewRules(next,listOf(html("New"))))
    }
    @Test fun nestedEpisodeTemplateUsesEncodedValues(){
        val rule=Rule(JSONObject("""{"api":10,"name":"Nested","searchMode":"api","chapterMode":"api",
            "searchApiConfig":{"request":{"method":"POST","url":"https://api.example.org/search","query":{},
            "bodyType":"json","body":{"keyword":"@keyword"}},"listPath":"$.data[*]","namePath":"$.title","sourcePath":"$.id"},
            "chapterApiConfig":{"request":{"url":"https://api.example.org/list","query":{"id":"@source"}},
            "format":"nested","episodesPath":"$.data[*]","episodeNamePath":"$.n","episodeUrlPath":"$.n",
            "episodePage":{"url":"https://player.example.org/watch/@source","query":{"ep":"@episodeUrl"}}}}"""))
        val clip=rule.parse(JSONObject("""{"data":[{"n":3}]}"""),"a/b").single()
        assertEquals("https://player.example.org/watch/a%2Fb?ep=3",clip.url)
    }
}
