package net.kazumi.mobile

import org.json.JSONArray
import org.json.JSONObject
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.SAXException
import org.xml.sax.helpers.DefaultHandler
import java.io.InputStream
import java.io.StringReader
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.text.Normalizer
import javax.xml.parsers.SAXParserFactory

internal fun InputStream.limited(limit:Int):ByteArray {
    val output=ByteArrayOutputStream()
    val bytes=ByteArray(8192)
    while(true) {
        val size=read(bytes)
        if(size<0)break
        require(size>0 && size<=limit-output.size()) { "文件超过大小限制" }
        output.write(bytes,0,size)
    }
    return output.toByteArray()
}

internal fun decodeText(data:ByteArray, encoding:String="自动"):String {
    fun decode(name:String)=Charset.forName(name).newDecoder().decode(ByteBuffer.wrap(data)).toString()
    val text=when {
        encoding!="自动" -> decode(encoding)
        data.size>1 && ((data[0].toInt()==-1 && data[1].toInt()==-2) ||
            (data[0].toInt()==-2 && data[1].toInt()==-1)) -> decode("UTF-16")
        else -> runCatching { decode("UTF-8") }.getOrElse { decode("GB18030") }
    }
    require('\u0000' !in text)
    return text.removePrefix("\uFEFF").replace("\r\n","\n").replace('\r','\n')
}

internal data class Line(val start:Long, val end:Long, val body:String)

internal class Captions(lines:List<Line>) {
    val lines=lines.sortedBy { it.start }
    private val ends=LongArray(lines.size)
    init {
        require(lines.isNotEmpty())
        for(i in this.lines.indices) ends[i]=maxOf(this.lines[i].end,ends.getOrNull(i-1) ?: 0)
    }
    fun at(position:Long):String {
        var lo=0
        var hi=ends.size
        while(lo<hi){
            val mid=(lo+hi) ushr 1
            if(ends[mid]<=position)lo=mid+1 else hi=mid
        }
        val result=StringBuilder()
        var count=0
        for(i in lo until lines.size) {
            val line=lines[i]
            if(line.start>position || count>=6)break
            if(line.end>position){
                if(count++>0)result.append('\n')
                result.append(line.body)
            }
        }
        return result.toString()
    }
}

internal object TimedText {
    private val clock=Regex("""(?:(\d{1,3}):)?(\d{1,2}):(\d{2})(?:[.,](\d{1,3}))?""")
    private val markup=Regex("""<[^<>\n]{1,200}>|\{\\[^{}]{1,300}\}""")
    private val drawing=Regex("""\\p(\d+)""")
    private fun stamp(raw:String):Long? {
        val (_,hh,mm,ss,ms)=clock.matchEntire(raw.trim().substringBefore(" "))?.groupValues ?: return null
        if(mm.toInt()>=60 || ss.toInt()>=60)return null
        return ((hh.toLongOrNull() ?: 0)*3600+mm.toInt()*60+ss.toInt())*1000+ms.padEnd(3,'0').toInt()
    }
    private fun dialogue(raw:String):String {
        var cursor=0
        var vector=false
        val out=StringBuilder()
        while(cursor<raw.length) {
            val start=raw.indexOf('{',cursor).let {if(it<0)raw.length else it}
            if(!vector)out.append(raw,cursor,start)
            if(start>=raw.length)break
            val end=raw.indexOf('}',start)
            if(end<0)break
            drawing.findAll(raw.substring(start+1,end)).forEach { vector=it.groupValues[1]!="0" }
            cursor=end+1
        }
        return out.toString().replace("\\N","\n").replace("\\n","\n").replace("\\h"," ")
    }
    fun captions(text:String):Captions {
        require(text.count { it=='\n' }<=250000)
        val result=ArrayList<Line>()
        fun add(a:String,b:String,body:String) {
            val begin=stamp(a) ?:return
            val end=stamp(b) ?:return
            val value=body.trim().take(1400)
            if(end>begin && value.isNotEmpty()){
                require(result.size<60000)
                result+=Line(begin,end,value)
            }
        }
        var events=false
        var fields="layer,start,end,style,name,marginl,marginr,marginv,effect,text".split(',')
        var a=""
        var b=""
        val body=StringBuilder()
        fun flush(){
            if(body.isNotEmpty())add(a,b,markup.replace(body.toString(),"").replace("&lt;","<")
                .replace("&gt;",">").replace("&nbsp;"," ").replace("&amp;","&"))
            a=""
            body.clear()
        }
        val script=text.lineSequence().any {it.trim().equals("[Events]",true)}
        for(raw in text.lineSequence()){
            val line=raw.trim()
            if(line.length>32768)continue
            if(script){
                if(line.startsWith("["))events=line.equals("[Events]",true)
                if(!events)continue
                when(line.substringBefore(':').lowercase()) {
                    "format" -> fields=line.substringAfter(':').split(',',limit=32).map { it.trim().lowercase() }
                    "dialogue" -> {
                        val start=fields.indexOf("start")
                        val end=fields.indexOf("end")
                        if(fields.last()!="text" || minOf(start,end)<0)continue
                        val row=line.substringAfter(':').split(',',limit=fields.size)
                        if(row.size==fields.size)add(row[start],row[end],dialogue(row.last()))
                    }
                }
            } else if("-->" in line){
                flush()
                a=line.substringBefore("-->")
                b=line.substringAfter("-->")
            } else if(line.isBlank())flush()
            else if(a.isNotBlank() && body.length<1400)body.appendLine(line.take(600))
        }
        flush()
        return Captions(result)
    }

    fun comments(raw:String):List<Bullet> {
        val text=raw.trim()
        val result=ArrayList<Bullet>()
        fun append(meta:String,body:String,xml:Boolean){
            val parts=meta.split(',',limit=5)
            val time=parts.getOrNull(0)?.toDoubleOrNull() ?:return
            if(time !in 0.0..3_600_000.0 || body.isBlank() || parts.size<3)return
            require(result.size<60000)
            val mode=parts[1].toIntOrNull()?.takeIf {it==4 || it==5} ?: 1
            val rgb=(parts.getOrNull(if(xml)3 else 2)?.toIntOrNull() ?: 0xffffff) and 0xffffff
            result+=Bullet((time*1000).toLong(),mode,rgb,body.trim().take(140).replace('\n',' '))
        }
        if(text.startsWith("<")){
            require(!text.contains("<!DOCTYPE",true) && !text.contains("<!ENTITY",true))
            val parser=SAXParserFactory.newInstance().newSAXParser()
            val handler=object:DefaultHandler(){
                var depth=0
                var meta:String?=null
                val buffer=StringBuilder()
                override fun resolveEntity(publicId:String?,systemId:String?):InputSource =
                    throw SAXException("external entity")
                override fun startElement(uri:String?,localName:String?,qName:String?,atts:Attributes){
                    require(++depth<=32)
                    if(qName=="d"){
                        meta=atts.getValue("p")
                        buffer.clear()
                    }
                }
                override fun characters(ch:CharArray,start:Int,length:Int){
                    if(meta!=null && buffer.length<200)buffer.append(ch,start,minOf(length,200-buffer.length))
                }
                override fun endElement(uri:String?,localName:String?,qName:String?){
                    depth--
                    if(qName=="d"){
                        meta?.let { append(it,buffer.toString(),true) }
                        meta=null
                    }
                }
            }
            parser.parse(InputSource(StringReader(text)),handler)
        } else {
            checkJsonBounds(text)
            val rows=if(text.startsWith("["))JSONArray(text) else JSONObject(text).getJSONArray("comments")
            require(rows.length()<=60000)
            for(i in 0 until rows.length()){
                val row=rows.optJSONObject(i) ?:continue
                append(row.optString("p"),row.optString("m"),false)
            }
        }
        require(result.isNotEmpty())
        return result.sortedBy { it.time }
    }
}

internal fun checkJsonBounds(text:String,maxDepth:Int=24){
    var depth=0
    var count=0
    var escape=false
    var quote=false
    for(c in text) {
        if(escape){escape=false;continue}
        if(quote && c=='\\'){escape=true;continue}
        if(c=='"')quote=!quote
        if(quote)continue
        when(c){
            '[','{' -> { require(++depth<=maxDepth);require(++count<=100000) }
            ']','}' -> require(--depth>=0)
            '/', '\'', '#' -> error("invalid JSON")
        }
    }
    require(depth==0 && !quote)
}

internal data class Bullet(val time:Long,val mode:Int,val color:Int,val text:String)
internal data class Flight(val item:Bullet,val row:Int,val width:Float,val life:Long)

internal fun layoutComments(items:List<Bullet>,width:Float,rows:Int,life:Long,hideFixed:Boolean,
                            filters:String,measure:(String)->Float):List<Flight>{
    val count=rows.coerceIn(1,16)
    val block=filters.split(',', '，','\n').map {it.trim()}.filter {it.isNotEmpty()}.take(30)
    val result=ArrayList<Flight>()
    val ends=LongArray(count)
    val clear=LongArray(count)
    for(item in items){
        val fixed=item.mode!=1
        if((fixed && hideFixed) || block.any {item.text.contains(it,true)})continue
        val w=measure(item.text)
        val duration=if(fixed) minOf(4000L,life) else life
        val gap=(((w+20)*duration/(width+w)).toLong()).coerceIn(350L,duration)
        val order=if(item.mode==4) count-1 downTo 0 else 0 until count
        val row=order.firstOrNull {
            clear[it]<=item.time && ends[it]<=item.time+(if(fixed)0 else duration-gap)
        } ?:continue
        ends[row]=item.time+duration
        clear[row]=if(fixed)ends[row] else item.time+gap
        result+=Flight(item,row,w,duration)
    }
    return result
}

// Use full file stems, never infer a match from the episode number alone.
internal fun sidecarMatches(videos:Map<Int,List<String>>,names:List<String>):List<Int?> {
    fun stem(name:String)=Normalizer.normalize(name.substringBeforeLast('.'),Normalizer.Form.NFKC).trim().lowercase()
    val languages=Regex("""(?i)[._ -](?:zh(?:[-_](?:cn|tw|hans|hant))?|chs|cht|sc|tc|eng?|ja|jp|jpn|简体|繁体)$""")
    val lookup=mutableMapOf<String,MutableSet<Int>>()
    videos.forEach { (ep,files)->files.forEach {name->lookup.getOrPut(stem(name)){mutableSetOf()}.add(ep)} }
    val matches=names.map {
        val full=stem(it)
        (lookup[full] ?: lookup[languages.replace(full,"")])?.singleOrNull()
    }
    val counts=matches.groupingBy {it}.eachCount()
    return matches.map { ep->ep?.takeIf {counts[it]==1} }
}
