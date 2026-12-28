package net.kazumi.mobile

import java.io.File
import kotlinx.coroutines.runBlocking
import org.json.*
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

class UpdateTest {
    private fun row(version:String):JSONObject {
        val tag="android-v$version"
        val name="Kazumi-Android-$version.apk"
        val asset=JSONObject().put("name",name).put("size",42).put("state","uploaded")
            .put("digest","sha256:"+"1".repeat(64))
            .put("browser_download_url","https://github.com/styxyyc/Kazumi-Native/releases/download/$tag/$name")
        return JSONObject().put("tag_name",tag).put("prerelease",false).put("assets",JSONArray().put(asset))
    }
    @Test fun directPrefersBackup(){
        val release=AndroidUpdate("0.5.0",42,"1".repeat(64),123)
        assertTrue(metadataUrls(true).first().startsWith("https://cdn.jsdelivr.net/"))
        assertTrue(metadataUrls(false).first().startsWith("https://api.github.com/"))
        assertEquals("https://gh-proxy.com/"+release.url,downloadUrls(release,true).first())
        assertTrue(downloadUrls(release,false).first().endsWith("assets/123"))
        assertEquals(downloadUrls(release,true).toSet(),downloadUrls(release,false).toSet())
        assertEquals(release.url,downloadUrls(release.copy(assetId=0),true).last())
    }
    @Test fun versions(){
        val data=JSONArray().put(row("2.0.1").put("prerelease",true)).put(row("0.4.9")).put(row("0.4.10"))
            .put(row("1.0.1").put("draft",true)).put(row("2.0.0").put("tag_name","windows-v2.0.0"))
        assertEquals("0.4.10",latestAndroid(data,"0.4.8")?.version)
        assertNull(latestAndroid(data,"0.4.10"))
        assertNull(latestAndroid(data,"0.5.0"))
    }
    @Test fun untrustedAsset(){
        val bad=row("1.0.0")
        bad.getJSONArray("assets").getJSONObject(0).put("browser_download_url","https://example.org/app.apk")
        assertThrows(java.io.IOException::class.java){latestAndroid(JSONArray().put(bad),"0.4.9")}
    }
    @Test fun compatibleHistory(){
        val release=row("0.5.5")
        val name="Kazumi-Restore-0.5.4.apk"
        val old=row("0.5.4").getJSONArray("assets").getJSONObject(0).put("name",name)
            .put("browser_download_url","https://github.com/styxyyc/Kazumi-Native/releases/download/android-v0.5.5/$name")
        release.getJSONArray("assets").put(old)
        val rows=JSONArray().put(release).put(row("0.5.1"))
        assertEquals(listOf("0.5.4"),compatibleReleases(rows,"0.5.5").map {it.version})
        assertEquals(listOf("0.5.5"),compatibleReleases(rows,"0.5.4").map {it.version})
        old.put("digest","bad")
        assertTrue(compatibleReleases(rows,"0.5.5").isEmpty())
    }
    @Test fun tampering(){
        val file=File.createTempFile("apk",".tmp")
        try{
            file.writeText("abc")
            val update=AndroidUpdate("0.5.0",3,"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            verifyDownload(file,update)
            file.writeText("abd")
            assertThrows(IllegalArgumentException::class.java){verifyDownload(file,update)}
        }finally{file.delete()}
    }
    @Test fun github(){
        assumeTrue(System.getenv("KAZUMI_UPDATE_TEST")=="1")
        val update=requireNotNull(checkRelease("0.1.0",true))
        println("GitHub ${update.version} ${update.size}")
        val root=java.nio.file.Files.createTempDirectory("update").toFile()
        try {
            val file=runBlocking {downloadRelease(root,update,true){}}
            assertEquals(update.size,file.length())
        }finally{root.deleteRecursively()}
    }
}
