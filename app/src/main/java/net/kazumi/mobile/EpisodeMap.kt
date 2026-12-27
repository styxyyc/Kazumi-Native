package net.kazumi.mobile

internal fun episodeMap(clips:List<Clip>,chosen:Clip,target:Int,count:Int,existing:Set<Int>):Map<Int,Clip> {
    require(target in 1..5000)
    val result=mutableMapOf(target to chosen)
    val start=chosen.number ?: return result
    val road=clips.filter {it.road==chosen.road}
    val counts=road.groupingBy {it.number}.eachCount()
    for(other in road){
        val number=other.number ?:continue
        val episode=number-start+target
        if(episode in 1..5000 && (count==0 || episode<=count) && counts[number]==1 && episode !in existing)
            result[episode]=other
    }
    return result
}
