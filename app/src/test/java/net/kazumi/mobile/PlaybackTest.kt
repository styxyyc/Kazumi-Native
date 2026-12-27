package net.kazumi.mobile
import org.junit.Test
import org.junit.Assert.*

class PlaybackTest {
    @Test fun autoSwitchOnlyMovesForwardAndCanBeDisabled(){
        assertEquals(1,nextCandidate(0,3,false,false))
        assertEquals(2,nextCandidate(1,3,true,true))
        assertNull(nextCandidate(2,3,true,true))
        assertNull(nextCandidate(0,3,true,false))
        assertNull(nextCandidate(0,1,false,true))
    }

    @Test fun backupCannotOverwriteAProgressPointFromAnotherCut(){
        val point=PlaybackPoint(80_000,150_000)
        assertTrue(point.matches(151_000))
        assertFalse(point.matches(0))
        assertFalse(point.matches(40_000))
        assertFalse(point.matches(300_000))
        assertFalse(PlaybackPoint(39_900,40_000).matches(39_850))
        assertTrue(PlaybackPoint(0,0).matches(0))
    }

    @Test fun adjacentOnly(){
        assertNull(adjacentEpisode(2,4){it==4})
        assertEquals(3,adjacentEpisode(2,4){it==3})
        assertNull(adjacentEpisode(4,4){true})
    }
    @Test fun skipBoundaries(){
        assertNull(skipTarget(0,20000,10,10))
        assertEquals(10000L,skipTarget(0,30000,10,5))
        assertNull(skipTarget(10000,30000,10,5))
        assertEquals(30000L,skipTarget(25000,30000,10,5))
    }
    @Test fun clampJump(){
        assertEquals(0L,jump(1,5000,-10))
        assertEquals(5000L,jump(1,5000,10))
    }
}
