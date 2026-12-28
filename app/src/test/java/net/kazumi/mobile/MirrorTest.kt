package net.kazumi.mobile

import org.junit.Test
import org.junit.Assert.*
import java.io.IOException

class MirrorTest {
    @Test fun failover(){
        val pool=LinePool()
        val attempts=mutableListOf<String>()
        val custom="https://catalog.example.org/"
        val winner=pool.run("week",false,custom,true){line->
            attempts.add(line)
            if(line!="https://api.chii.sarl/")throw IOException()
            line
        }
        assertEquals(listOf(officialApi,custom,encryptedApi,mirrorBase,"https://api.agm.lat/",winner),attempts)
        assertEquals(winner,pool.order("week",false,custom,true).first())
        assertEquals(mirrorBase,pool.order("detail",false,custom,true).first())
        assertEquals(officialApi,LinePool().order("week",false,custom,true).first())
    }
    @Test fun mirrorOnly(){
        val pool=LinePool()
        assertEquals(listOf(mirrorBase,"https://api.agm.lat/","https://api.chii.sarl/"),
            pool.order("week",true,"https://example.org/",true))
        assertTrue(pool.order("search",true,"",false,false).isEmpty())
        assertThrows(IllegalArgumentException::class.java){customRoot("http://example.org/")}
    }
    @Test fun invalidMirrorAndTimeout(){
        val seen=mutableListOf<String>()
        val value=LinePool().run("detail",true,"",true){
            seen.add(it)
            when(it){
                mirrorBase -> throw java.net.SocketTimeoutException()
                "https://api.agm.lat/" -> org.json.JSONObject("<html>").getInt("id")
                else -> 42
            }
        }
        assertEquals(42,value)
        assertEquals(3,seen.size)
    }
    @Test fun noSearchDisclosure(){
        var sent=false
        assertThrows(IOException::class.java){
            LinePool().run("search",true,"",false,false){sent=true}
        }
        assertFalse(sent)
    }
    @Test fun imageAlternatives(){
        val urls=artworkChoices("https://lain.agm.lat/pic/cover/l/aa/bb/123.jpg",false,true)
        assertEquals(4,urls.size)
        assertTrue(urls[1].startsWith("https://lain.agm.lat/"))
        assertTrue(urls[2].startsWith("https://lain.chii.sarl/"))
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
