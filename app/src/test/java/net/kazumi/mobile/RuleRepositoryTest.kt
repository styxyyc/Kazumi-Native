package net.kazumi.mobile

import org.json.*
import org.junit.Assert.*
import org.junit.Test

class RuleRepositoryTest {
    private fun example(v:String)=Rule(JSONObject().put("name","Sample").put("version",v)
        .put("library",JSONArray().put(JSONObject().put("title","Example").put("roads","line")
            .put("episodes","1\$https://cdn.example.org/$v.mp4"))))
    private fun site(host:String):Rule{
        fun config(token:String)=JSONObject()
            .put("request",JSONObject().put("url","https://$host/api").put("query",JSONObject().put("q",token)))
        return Rule(JSONObject().put("name","Sample").put("api","10")
            .put("searchMode","api").put("chapterMode","api")
            .put("searchApiConfig",config("@keyword").put("namePath","$.title").put("listPath","$.items[*]").put("sourcePath","$.id"))
            .put("chapterApiConfig",config("@source").put("format","delimited")
                .put("roadNamesPath","$.names").put("roadEpisodesPath","$.eps")))
    }

    @Test fun acceptsSiblingFilesAndRejectsEscapes(){
        val repository=RuleRepository("https://cdn.example.org/rules/index.json")
        assertEquals("https://cdn.example.org/rules/A.json",repository.path("A").toString())
        assertEquals(repository.path("A"),RuleRepository("https://cdn.example.org/rules").path("A"))
        listOf("../x","A%2Ftest","..","a?b","a#b").forEach {name->
            assertTrue(runCatching{repository.path(name)}.isFailure)
        }
        listOf("http://example.org","https://test.example/path?key=value","https://example.org/#hash")
            .forEach {assertTrue(runCatching{RuleRepository(it)}.isFailure)}
    }
    @Test fun indexDropsConflictsAndUnsafeNames(){
        val list=readIndex("""[{"name":"x","version":"1"},{"name":"X","version":"2"},
            {"name":"test","version":3},{"name":"test","version":3},{"name":"../bad","version":1}]""")
        assertEquals(listOf(CatalogRule("test","3")),list)
    }
    @Test fun verifiesDownloadedNameAndVersion(){
        val text=example("2").raw.toString()
        val row=CatalogRule("Sample","2")
        assertEquals(listOf("cdn.example.org"),checkedDownload(row,text).locations())
        assertTrue(runCatching{checkedDownload(row.copy(name="Other"),text)}.isFailure)
        assertTrue(runCatching{checkedDownload(row.copy(version="3"),text)}.isFailure)
        assertTrue(runCatching{checkedDownload(row,"{bad json}")}.isFailure)
    }
    @Test fun disabledUpdatesPreserveOnlySafeTokens(){
        val initial=StoredRule("id",site("a.example.org"),true)
        val sameSite=initial.replaceWith(site("a.example.org"))
        assertEquals(initial.id,sameSite.id)
        assertFalse(sameSite.enabled)
        val otherSite=initial.replaceWith(site("b.example.org"))
        assertNotEquals(initial.id,otherSite.id)
        assertFalse(otherSite.enabled)
        val back=StoredRule.read(JSONObject(otherSite.json().toString())).rollback()
        assertEquals("a.example.org",back.rule.domain)
        assertEquals(initial.id,back.id)
        assertFalse(back.enabled)
    }
    @Test fun changedLocalRowNumbersDoNotReuseBindings(){
        val old=StoredRule("id",example("1"),true)
        val updated=old.replaceWith(example("2"))
        assertNotEquals(old.id,updated.id)
        assertEquals("id",updated.rollback().id)
        assertEquals("1",updated.rollback().rule.raw.text("version"))
        assertNull(StoredRule.read(JSONObject(old.json().toString())).previous)
    }
}
