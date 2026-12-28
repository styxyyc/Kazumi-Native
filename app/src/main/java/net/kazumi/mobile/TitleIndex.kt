package net.kazumi.mobile

internal class TitleIndex(lines:Sequence<String>){
    private val items=lines.mapNotNull {line->
        val fields=line.split('\t')
        val id=fields.first().toIntOrNull() ?:return@mapNotNull null
        if(fields.size<4)return@mapNotNull null
        val date=fields[1]
        Show(id,fields[2],fields[3],"https://api.bgm.tv/v0/subjects/$id/image?type=common",
            0,date.take(4),"","",premiere=date) to fields.drop(2).map(::key).distinct()
    }.toList()
    fun search(word:String):List<Show>{
        val q=key(word)
        if(q.length<2)return emptyList()
        return items.filter {it.second.any {name->name.contains(q)}}
            .sortedByDescending {q in it.second}.take(30).map {it.first}
    }
    fun recent(date:java.time.LocalDate)=items.asSequence().map {it.first}
        .filter {it.premiere in date.minusDays(90).toString()..date.toString()}
        .sortedByDescending {it.premiere}.take(18).toList()
}
