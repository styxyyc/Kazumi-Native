package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test

class ExperienceTest {
    @Test fun usesSeasonNameWhenFilesAgree(){
        fun title(vararg names:String)=Matching.importName(names.map {Source(it,it)})
        assertEquals("Season",title("Season S01E01.mkv","Season S01E02.mkv"))
        assertEquals("星空",title("星空 第01话.mp4","星空 第02话.mp4"))
        assertEquals("Season S01E01",title("Season S01E01.mkv"))
        assertEquals("A S01E01",title("A S01E01.mkv","B S01E02.mkv"))
        assertEquals("01",title("01.mp4","02.mp4"))
    }

    @Test fun horizontalSeekUsesClipLengthWithTravelLimit(){
        assertEquals(20_000L,scrubPosition(0,40_000,360f,720))
        assertEquals(1_010_000L,scrubPosition(920_000,2_000_000,360f,720))
        assertEquals(0L,scrubPosition(1000,10000,-200f,720))
        assertEquals(10000L,scrubPosition(9800,10000,300f,720))
        assertEquals(20L,scrubPosition(20,10000,500f,0))
    }
    @Test fun sectionsRecoverFromStaleAndRepeatedKeys(){
        assertEquals(homeSections,orderedSections(listOf("unused")))
        val sorted=orderedSections(listOf("热门动画","热门动画","old","当季新番"))
        assertEquals(listOf("热门动画","当季新番"),sorted.take(2))
        assertEquals(homeSections.sorted(),sorted.sorted())
    }
}
