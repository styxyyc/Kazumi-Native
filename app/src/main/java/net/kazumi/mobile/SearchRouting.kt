package net.kazumi.mobile

import java.io.IOException
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject

internal fun routedSearch(spec:SearchSpec,offset:Int,pool:LinePool,only:Boolean,custom:String,
    share:Boolean,fetch:(String,String,JSONObject?)->String):SearchResult {
    require(offset in 0..10000)
    val plain=spec.word.isNotBlank() && spec.word !in listOf(".","..") &&
        spec.tag.isBlank() && spec.year==null && spec.quarter==null && spec.sort=="match"
    val primary=try {
        pool.run("search",only,custom,false,share){line->
            searchPage(JSONObject(fetch(line,"v0/search/subjects?offset=$offset&limit=24",spec.body())),offset)
        }
    }catch(e:IOException){
        if(!plain)throw e
        null
    }
    if(primary!=null && (!plain || primary.works.isNotEmpty() || offset>0))return primary
    val path=officialApi.toHttpUrl().newBuilder().addPathSegments("search/subject").addPathSegment(spec.word)
        .addQueryParameter("type","2").addQueryParameter("responseGroup","large")
        .addQueryParameter("start",offset.toString()).addQueryParameter("max_results","24").build()
        .toString().removePrefix(officialApi)
    return try {
        pool.run("titleLookup",only,custom,false,share){line->
            val legacy=JSONObject(fetch(line,path,null))
            val data=JSONObject().put("data",legacy.getJSONArray("list")).put("total",legacy.optInt("results"))
            val found=searchPage(data,offset)
            found.copy(works=found.works.sortedByDescending {exactTitle(it.title)==exactTitle(spec.word)})
        }
    }catch(e:IOException){primary ?: throw e}
}
