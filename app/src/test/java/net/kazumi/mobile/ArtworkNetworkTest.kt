package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test
import okhttp3.Dns
import java.net.InetAddress

class ArtworkNetworkTest {
    @Test fun alternatives(){
        val root="https://lain.bgm.tv/"
        val image=root+"r/400/pic/cover/l/13/c5/400602_ZI8Y9.jpg"
        assertEquals(listOf(image,root+"pic/cover/m/13/c5/400602_ZI8Y9.jpg"),posters(image,false))
        assertEquals(3,posters(image,true).size)
        assertEquals(listOf("content://local/1"),posters("content://local/1",false))
    }
    @Test fun addresses(){
        val v6=InetAddress.getByName("::1")
        val v4=InetAddress.getByName("127.0.0.1")
        val dns=CatalogDns(object:Dns{override fun lookup(hostname:String)=listOf(v6,v4)})
        assertEquals(listOf(v4,v6),dns.lookup("api.bgm.tv"))
        assertEquals(listOf(v6,v4),dns.lookup("example.org"))
    }
}
