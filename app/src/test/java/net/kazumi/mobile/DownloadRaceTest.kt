package net.kazumi.mobile

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.*
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList

class DownloadRaceTest {
    @Test fun firstValidSampleAndDigestRecovery(){
        val data=ByteArray(300000){1}.apply {this[0]=80;this[1]=75}
        val digest=MessageDigest.getInstance("SHA-256").digest(data).joinToString(""){"%02x".format(it)}
        val update=AndroidUpdate("0.5.5",data.size.toLong(),digest)
        val order=CopyOnWriteArrayList<String>()
        val client=OkHttpClient.Builder().addInterceptor {chain->
            val path=chain.request().url.encodedPath
            if(path=="/slow")Thread.sleep(250)
            order+=path
            val bytes=if(path=="/bad")data.clone().apply {this[lastIndex]=2} else data
            Response.Builder().request(chain.request()).code(200).message("OK").protocol(Protocol.HTTP_1_1)
                .body(bytes.toResponseBody()).build()
        }.build()
        val dir=Files.createTempDirectory("apk-race").toFile()
        try {
            for(fast in listOf("fast","bad")){
                order.clear()
                val routes=listOf("slow",fast).associateWith {p->{client.newCall(Request.Builder().url("https://test.invalid/$p").build())}}
                val file=runBlocking {withTimeout(5000){raceDownload(dir,update,routes){}}}
                assertEquals("/$fast",order.first())
                assertArrayEquals(data,file.readBytes())
                assertEquals(1,dir.listFiles()!!.size)
                file.delete()
                Thread.sleep(300)
            }
        }finally{dir.delete();client.dispatcher.executorService.shutdown()}
    }
}
