package net.kazumi.mobile

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AutomaticPlaybackTest {
    private val show=Show(44,"夏日","Summer","",3,"","","")
    private fun entry(id:String,enabled:Boolean=true):StoredRule{
        val raw="""{"name":"$id","library":[{"title":"夏日","roads":"A|||B","episodes":"2|https://example.org/a#3|https://example.org/b|||2|https://example.org/c"}]}"""
        return StoredRule(id,Rule(JSONObject(raw.replace('|','$'))),enabled)
    }
    @Test fun twoSitesAndTwoRoadsAreIndependent()=runBlocking {
        val run=AutoLookup(show,2,listOf(entry("first"),entry("other")))
        run.search()
        assertTrue(run.finished)
        assertEquals(4,run.picks.size)
        assertEquals(setOf(2,3),run.picks.first().bindings(2,3,emptySet()).keys)
        assertEquals(setOf(2),run.picks.first().bindings(2,3,setOf(3)).keys)
    }
    @Test fun duplicateNumberSkipsOnlyThatRoad() {
        val rule=entry("first")
        val hit=Hit(rule.rule,"夏日","1")
        val clips=listOf(Clip("A","2",""),Clip("A","第2集",""),Clip("B","2",""))
        assertEquals("B",autoPicks(rule,hit,clips,2).single().clip.road)
        assertTrue(autoPicks(rule,hit,clips,3).isEmpty())
    }
    @Test fun exhaustedRoadIsNeverRetried()=runBlocking{
        val site=entry("a")
        val first=AutoLookup(show,2,listOf(site))
        first.search()
        val retry=AutoLookup(show,2,listOf(site),setOf(first.picks.first().source.uri))
        retry.search()
        assertEquals("B",retry.picks.single().clip.road)
    }
    @Test fun preferenceExcludesDisabledRules(){
        val list=listOf(entry("a"),entry("b",false),entry("c"))
        assertEquals(listOf("c","a"),enabledInOrder(list,"c").map {it.id})
        assertEquals(listOf("a","c"),enabledInOrder(list,"b").map {it.id})
    }
    @Test fun ambiguousOrPrivateTitlesStayManual()=runBlocking{
        val rule=entry("a")
        val hit=Hit(rule.rule,"夏日","1")
        assertNull(uniqueHit(show,listOf(hit,hit.copy(token="2"))))
        assertNull(uniqueHit(show,listOf(hit.copy(title="夏日！"))))
        val run=AutoLookup(show.copy(id=-1),2,listOf(rule))
        run.search()
        assertTrue(run.picks.isEmpty())
        assertEquals(0,run.checked)
    }
}
