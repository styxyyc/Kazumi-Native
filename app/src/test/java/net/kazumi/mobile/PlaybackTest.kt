package net.kazumi.mobile
import org.junit.Test
import org.junit.Assert.*

class PlaybackTest {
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
