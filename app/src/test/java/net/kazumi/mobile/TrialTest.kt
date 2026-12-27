package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test

class TrialTest {
    @Test fun onlyComparableFramesCanWin() {
        val mark=Mark(2,80270,150000,0,false)
        val samples=listOf(Sample(error="等待超时"),checkSample(80,39000,mark,emptyList()),
            checkSample(150,147600,mark,emptyList()),checkSample(140,150200,mark,emptyList()))
        assertFalse(samples[1].usable)
        assertEquals(3,samples.fastest())
        assertNull(samples.take(2).fastest())
    }

    @Test fun firstPlayableDurationSetsBaselineWhenNew() {
        val earlier=listOf(Sample(error="无法播放"),Sample(300,150000))
        assertFalse(checkSample(8,39000,null,earlier).usable)
        assertFalse(checkSample(3,0,null,earlier).usable)
        assertTrue(checkSample(210,148000,null,earlier).usable)
        assertEquals(1,(earlier+Sample(300,150000)).fastest())
    }

    @Test fun completedMarkCanStartOverButNeverSeekPastEnd() {
        val mark=Mark(1,149900,150000,0,false)
        assertFalse(checkSample(90,148000,mark,emptyList()).usable)
        assertTrue(checkSample(90,148000,mark.copy(completed=true),emptyList()).usable)
    }
}
