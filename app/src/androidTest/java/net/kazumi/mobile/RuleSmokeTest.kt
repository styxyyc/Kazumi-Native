package net.kazumi.mobile

import android.app.Activity
import android.app.Instrumentation
import android.os.Bundle
import org.json.JSONObject
import okhttp3.HttpUrl.Companion.toHttpUrl

/** Exercise the same platform XPath implementation used on the phone without contacting a website. */
class RuleSmokeTest : Instrumentation() {
    override fun onCreate(arguments:Bundle?) {
        super.onCreate(arguments)
        start()
    }

    override fun onStart() {
        val report=Bundle()
        val result=runCatching {
            val rule=Rule(JSONObject("""{"api":"5","name":"Example","baseURL":"https://catalog.example.org/",
                "searchURL":"https://catalog.example.org/?q=@keyword","searchList":"//article","searchName":"//h3",
                "searchResult":"//a","chapterRoads":"//ul","chapterResult":"//li/a"}"""))
            val site="https://catalog.example.org/".toHttpUrl()
            val rows=rule.htmlHits("<article><h3>Test</h3><a href='/a'>Go</a></article>",site)
            check(rows.single().title=="Test")
            check(rows.single().token=="https://catalog.example.org/a")
            val episodes=rule.htmlClips("<ul><li><a href='/2'>2</a></li></ul>",site)
            check(episodes.single().number==2)
            check(episodes.single().url=="https://catalog.example.org/2")
            check(staticMedia("<video src='/sample.mp4'></video>",episodes.single().url)=="https://catalog.example.org/sample.mp4")
        }
        report.putString("outcome",result.exceptionOrNull()?.stackTraceToString() ?: "PASS: Android XPath, episode and static media")
        finish(if(result.isSuccess)Activity.RESULT_OK else Activity.RESULT_CANCELED,report)
    }
}
