package net.kazumi.mobile

import org.junit.Assert.*
import org.junit.Test
import java.nio.charset.Charset

class TimedTextTest {
    @Test fun overlappingSrtAndSeek(){
        val text="1\r\n00:00:00,200 --> 00:02:05,010\r\n<b>甲</b>\r\n\r\n2\r\n01:02.1 --> 01:04.000 align:start\r\n乙"
        val cues=TimedText.captions(decodeText(text.toByteArray()))
        assertEquals("",cues.at(199))
        assertEquals("甲\n乙",cues.at(62100))
        assertEquals("甲",cues.at(124999))
        assertEquals("",cues.at(125010))
        assertEquals("甲",cues.at(200))
    }
    @Test fun assNoTagsOrVectorPaths(){
        val text="[Events]\nFormat: Start, End, Text\nDialogue: 0:00:01.00,0:00:04.10,{\\p1}m 4 0{\\p0}你好,\\N{\\b1}世界"
        assertEquals("你好,\n世界",TimedText.captions(text).at(1000))
        assertThrows(IllegalArgumentException::class.java){ TimedText.captions("00:00:02 --> 00:00:01\nno") }
    }
    @Test fun encodingsAndBudget(){
        for(c in listOf("GB18030","UTF-16","UTF-8"))assertEquals("文字",decodeText("文字".toByteArray(Charset.forName(c))))
        assertThrows(IllegalArgumentException::class.java){ByteArray(8001).inputStream().limited(8000)}
    }
    @Test fun xmlAndJson(){
        val xml=TimedText.comments("<i><d p=\"1.2,5,25,123\">a&amp;b</d><d p=\"0,1,25,5\">你好</d></i>")
        assertEquals(Bullet(1200,5,123,"a&b"),xml.last())
        val json=TimedText.comments("""{"comments":[{"p":"0,4,42,3","m":"中文"}]}""")
        assertEquals(Bullet(0,4,42,"中文"),json.single())
        assertThrows(IllegalArgumentException::class.java){TimedText.comments("<!DOCTYPE i><i></i>")}
        assertThrows(IllegalArgumentException::class.java){TimedText.comments("[".repeat(1000))}
    }
    @Test fun fixedAndScrollingDoNotOverlap(){
        val list=listOf(Bullet(0,5,1,"x"),Bullet(0,4,1,"y"),Bullet(5,1,1,"z"),Bullet(4000,1,1,"a"))
        val result=layoutComments(list,400f,2,6000,false,""){50f}
        assertEquals(listOf(0,1,0),result.map {it.row})
        assertEquals("z",layoutComments(list,400f,2,6000,true,"A"){50f}.single().item.text)
    }
    @Test fun duplicatesAndUnrelatedTitlesStayUnbound(){
        val files=mapOf(2 to listOf("旅行.S01E01.mkv"),4 to listOf("B.mp4","C.mkv"),5 to listOf("C.mp4"))
        assertEquals(listOf(2,null,null,null,null),sidecarMatches(files,listOf("旅行.S01E01.zh-CN.ass","B.cht.srt","B.srt","C.srt","别的.S01E01.srt")))
    }
}
