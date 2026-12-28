package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject
import okhttp3.HttpUrl.Companion.toHttpUrl

class DirectCheckTest {
    @Test fun blockedAddressesAreNetworkErrors(){
        val addresses=listOf("127.0.0.1","192.168.1.2","::1","0.0.0.0")
        for(ip in addresses)assertThrows(java.io.IOException::class.java){
            checkRuleAddresses(listOf(java.net.InetAddress.getByName(ip)))
        }
    }
    @Test fun noticesAreVersioned(){
        assertTrue(directSnapshot(CatalogRule("xzh","1.0"))!!.contains("403"))
        assertNull(directSnapshot(CatalogRule("xzh","1.1")))
        assertTrue(directSnapshot(CatalogRule("LMM","2.7"))!!.contains("验证"))
    }
    @Test fun onlyUpgradeAgeSameHost(){
        val rule=Rule(JSONObject("""{"api":"5","name":"AGE","baseURL":"https://www.agedm.io/",
          "searchURL":"https://www.agedm.io/search?query=@keyword","searchList":"//article","searchName":"//h3",
          "searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a"}"""))
        val html=listOf("www.agedm.io","other.example","www.agedm.io:8080").joinToString("") {
            "<article><h3>Example</h3><a href='http://$it/detail/1'>Test</a></article>"
        }
        assertEquals("https://www.agedm.io/detail/1",rule.htmlHits(html,"https://www.agedm.io/".toHttpUrl()).single().token)
    }
}
