package net.kazumi.mobile

import org.json.JSONObject
import org.json.JSONArray
import java.time.LocalDate

internal data class Quarter(val year:Int,val number:Int){
    init {require(number in 1..4 && year in 1900..2200)}
    val month get()=number*3-2
    val start get()=LocalDate.of(year,month,1)
    val label get()="${year} 年 · ${month} 月"
    fun move(increment:Int)=from(start.plusMonths(3L*increment))
    companion object{
        fun from(day:LocalDate=LocalDate.now())=Quarter(day.year,(day.monthValue-1)/3+1)
    }
}
internal data class SearchSpec(val word:String,val year:Int?=null,val tag:String="",val sort:String="match",val quarter:Quarter?=null){
    fun body():JSONObject {
        val filter=JSONObject().put("type",JSONArray().put(2)).put("nsfw",false)
        if(tag.isNotEmpty())filter.put("tag",JSONArray().put(tag))
        val start=quarter?.start ?: year?.let {LocalDate.of(it,1,1)}
        if(start!=null)filter.put("air_date",JSONArray().put(">=$start").put("<"+start.plusMonths(if(quarter==null)12 else 3)))
        return JSONObject().put("keyword",word.trim()).put("sort",sort).put("filter",filter)
    }
}
internal data class SearchResult(val works:List<Show>,val next:Int?)
internal fun searchPage(data:JSONObject,offset:Int):SearchResult{
    val rows=data.getJSONArray("data")
    val next=offset+rows.length()
    return SearchResult(rows.shows(publicApi=true),next.takeIf {rows.length()>0 && it<data.optInt("total") && it<=10000})
}
internal fun dayIndex(date:LocalDate)=date.dayOfWeek.value
internal fun newSearches(old:List<String>,query:String)=if(query.isBlank())old else
    (listOf(query.trim())+old.filterNot {it.equals(query.trim(),true)}).take(20)
