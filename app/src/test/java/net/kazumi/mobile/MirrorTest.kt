package net.kazumi.mobile

import org.junit.Test
import org.junit.Assert.*
import java.io.IOException

class MirrorTest {
    @Test fun failover(){
        var now=0L
        val route=MirrorRoute {now}
        assertEquals(2,route.load({throw IOException()},{2}))
        assertEquals(2,route.load({1},{2}))
        assertEquals(1,route.load({1},{throw IOException()}))
        assertFalse(route.preferMirror())
        route.failed()
        now=121_000_000_000L
        assertEquals(1,route.load({1},{2}))
    }
    @Test fun images(){
        val image="https://api.bgm.tv/v0/subjects/400602/image?type=large"
        assertTrue(artworkChoices(image,false,true).first().startsWith("https://wsrv.nl/"))
        for(url in listOf("content://private",image+"&key=secret","https://example.org/pic"))
            assertEquals(listOf(url),artworkChoices(url,false,true))
    }
    @Test fun calendar(){
        val data="""{"1":[{"subject":{"id":1,"nameCN":"中文","name":"original"}},{"subject":{"id":2,"nsfw":true,"name":"x"}}]}"""
        assertEquals("中文",mirrorDays(data,false).getValue(1).single().title)
        assertThrows(IOException::class.java){mirrorDays(data,true)}
    }
}
