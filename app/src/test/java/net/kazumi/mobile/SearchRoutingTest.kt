package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test
import org.junit.Assume.assumeTrue
import okhttp3.*
import java.net.Proxy
import java.io.IOException
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType

class SearchRoutingTest {
    private val query=SearchSpec("一人之下")
    @Test fun switchesAndRemembers(){
        val pool=LinePool()
        val lines=mutableListOf<String>()
        repeat(2){
            val result=routedSearch(query,0,pool,false,"",true){line,_,_->
                lines.add(line)
                if(!line.contains("chii.sarl"))throw IOException()
                """{"data":[{"name_cn":"一人之下","id":175457}]}"""
            }
            assertEquals(175457,result.works.single().id)
        }
        assertEquals(listOf(officialApi,encryptedApi,"https://api.agm.lat/","https://api.chii.sarl/","https://api.chii.sarl/"),lines)
    }
    @Test fun emptyResultsTryTitleLookup(){
        val result=routedSearch(query,0,LinePool(),true,"",true){_,path,body->
            if(body!=null)"""{"data":[]}""" else {
                assertTrue(path.startsWith("search/subject/%"))
                """{"list":[{"id":2,"name":"一人之下 第二季"},{"id":1,"name":"一人之下"}]}"""
            }
        }
        assertEquals(1,result.works.first().id)
    }
    @Test fun honorsOptOut(){
        assertThrows(IOException::class.java){
            routedSearch(query,0,LinePool(),true,"",false){_,_,_->error("unexpected disclosure")}
        }
    }
    @Test fun liveSearch(){
        assumeTrue(System.getenv("KAZUMI_LIVE_TEST")=="1")
        val client=OkHttpClient.Builder().proxy(Proxy.NO_PROXY).followRedirects(false)
            .callTimeout(6,java.util.concurrent.TimeUnit.SECONDS).build()
        val secure=client.encryptedClient()
        val result=routedSearch(query,0,LinePool(),false,"",true){line,path,body->
            val url=(if(line==encryptedApi)officialApi else line)+path
            val request=Request.Builder().url(url).header("User-Agent","Kazumi-Android/0.4 (https://github.com/styxyyc/Kazumi-Native)")
            if(body!=null)request.post(body.toString().toRequestBody("application/json".toMediaType()))
            println("Direct search $line")
            (if(line==encryptedApi)secure else client).newCall(request.build()).execute().use {
                if(!it.isSuccessful)throw IOException()
                it.body!!.string()
            }
        }
        assertTrue(result.works.any {it.id==175457 && it.title=="一人之下"})
        println("Matches: ${result.works.size}")
    }
}
