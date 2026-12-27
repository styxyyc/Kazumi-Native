package net.kazumi.mobile

import org.json.JSONObject
import java.time.LocalTime
import java.time.ZonedDateTime
import java.util.Locale

internal const val WEEKDAYS = "一二三四五六日"

internal data class Airing(val show:Show,val day:Int,val hour:Int,val minute:Int) {
    init {
        require(show.id>0 && show.title.isNotBlank())
        require(day in 1..7 && hour in 0..23 && minute in 0..59)
    }
    val label:String get()="每周"+WEEKDAYS[day-1]+String.format(Locale.ROOT,"  %02d:%02d",hour,minute)

    // Rebuild at the requested wall clock time every week, including across DST transitions.
    fun next(now:ZonedDateTime=ZonedDateTime.now()):ZonedDateTime {
        val date=now.toLocalDate().plusDays(Math.floorMod(day-now.dayOfWeek.value,7).toLong())
        val time=LocalTime.of(hour,minute)
        val current=date.atTime(time).atZone(now.zone)
        return if(current.isAfter(now))current else date.plusWeeks(1).atTime(time).atZone(now.zone)
    }
    fun encode():String {
        val summary=show.copy(summary="",tags=emptyList(),title=show.title.take(160),original=show.original.take(160))
        return JSONObject().put("show",summary.json()).put("day",day).put("hour",hour).put("minute",minute).toString()
    }
    companion object {
        fun read(value:String):Airing?=runCatching{
            val obj=JSONObject(value)
            Airing(Show.read(obj.getJSONObject("show")),obj.getInt("day"),obj.getInt("hour"),obj.getInt("minute"))
        }.getOrNull()
    }
}
