package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test
import java.time.ZonedDateTime

class AiringTest {
    private val show=Show(9,"测试","作品","",12,"2026","","简介",tags=listOf("甲"))
    private val monday=Airing(show,1,20,30)
    @Test fun nextIsAlwaysStrictlyFuture() {
        val at=ZonedDateTime.parse("2026-12-28T20:30:00+08:00")
        assertEquals(at,monday.next(at.minusSeconds(1)))
        assertEquals(at.plusWeeks(1),monday.next(at))
        assertEquals(at.plusWeeks(1),monday.next(at.plusDays(1)))
        assertEquals(at,monday.next(at.minusDays(6)))
    }
    @Test fun localTimeSurvivesDstAndClockGap() {
        val gapSunday=Airing(show,7,2,30)
        val before=ZonedDateTime.parse("2026-03-07T20:00:00-05:00[America/New_York]")
        val first=gapSunday.next(before)
        assertEquals(3,first.hour)
        assertEquals(30,first.minute)
        assertEquals(2,gapSunday.next(first).hour)
        assertEquals(20,monday.next(before).hour)
    }
    @Test fun snapshotOmitsDescriptionsAndRejectsPrivateShows() {
        val saved=monday.encode()
        assertFalse(saved.contains("简介"))
        assertEquals(monday.label,Airing.read(saved)?.label)
        assertNull(Airing.read(saved.replace("\"id\":9","\"id\":-1")))
        assertNull(Airing.read(saved.replace("\"minute\":30","\"minute\":60")))
        assertNull(Airing.read("broken"))
    }
}
