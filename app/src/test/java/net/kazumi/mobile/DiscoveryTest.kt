package net.kazumi.mobile

import org.junit.Test
import org.junit.Assert.*
import org.json.*
import java.time.LocalDate

class DiscoveryTest {
    @Test fun quartersAndSunday(){
        val current=Quarter.from(LocalDate.of(2026,12,27))
        assertEquals(7,dayIndex(LocalDate.of(2026,12,27)))
        assertEquals(Quarter(2027,1),current.move(1))
        assertEquals(Quarter(2025,4),current.move(-4))
        val range=SearchSpec("",sort="heat",quarter=current).body().getJSONObject("filter").getJSONArray("air_date")
        assertEquals(">=2026-10-01",range.getString(0))
        assertEquals("<2027-01-01",range.getString(1))
    }
    @Test fun pageOffsetCountsRejectedAndDuplicateRows(){
        val rows=JSONArray().put(JSONObject().put("id",2).put("name","片名"))
            .put(JSONObject().put("id",2).put("name","重复"))
            .put(JSONObject().put("id",3).put("name","过滤").put("nsfw",true))
        val result=searchPage(JSONObject().put("data",rows).put("total",11),6)
        assertEquals(9,result.next)
        assertEquals(listOf("片名"),result.works.map {it.title})
        assertNull(searchPage(JSONObject().put("data",JSONArray()).put("total",99),1).next)
    }
    @Test fun historyAndFilters(){
        val history=(1..40).map{it.toString()}
        val recent=newSearches(history," 5 ")
        assertEquals(20,recent.size)
        assertEquals("5",recent.first())
        assertEquals(1,recent.count{it=="5"})
        val payload=SearchSpec("测试",2024,"奇幻","rank").body()
        assertEquals("奇幻",payload.getJSONObject("filter").getJSONArray("tag").getString(0))
        assertEquals("rank",payload.getString("sort"))
    }
    @Test fun uniqueNumbersOnOneRoadOnly(){
        val input=listOf("1","2","3","03","5","6","SP").map {Clip("A",it,"")}+Clip("B","4","")
        val result=episodeMap(input,input.first(),13,17,setOf(14))
        assertEquals(setOf(13,17),result.keys)
        assertEquals("5",result[17]?.label)
        assertEquals(mapOf(7 to input[6]),episodeMap(input,input[6],7,24,emptySet()))
    }
}
