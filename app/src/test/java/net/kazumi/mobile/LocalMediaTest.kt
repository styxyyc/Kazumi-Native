package net.kazumi.mobile
import org.junit.Test
import org.junit.Assert.*

class LocalMediaTest {
    private val batch=listOf("S01E02.mp4","S01E04.mp4","Trailer.mp4","S01E04.mkv").map {Source(it,it)}
    @Test fun keepsGapsAndFlagsDuplicates(){
        assertEquals(listOf("2","4","","4"),seasonNumbers(batch,null,emptySet()))
    }
    @Test fun renumberExcludesKnownAndTrailer(){
        assertEquals(listOf("","8","","9"),seasonNumbers(batch,8,setOf(batch.first().uri)))
    }
}
