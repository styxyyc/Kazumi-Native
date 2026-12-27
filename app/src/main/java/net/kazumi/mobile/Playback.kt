package net.kazumi.mobile

internal fun adjacentEpisode(current:Int, last:Int, available:(Int)->Boolean):Int? =
    if(current in 1 until last && available(current+1)) current+1 else null

internal fun skipTarget(position:Long, duration:Long, intro:Int, outro:Int):Long? {
    if(duration<=0 || (intro+outro)*1000L>=duration) return null
    return when {
        position<intro*1000L -> intro*1000L
        outro>0 && position in (duration-outro*1000L) until duration -> duration
        else -> null
    }
}
internal fun jump(position:Long,duration:Long,seconds:Int)=
    (position+seconds*1000L).coerceIn(0L,duration.coerceAtLeast(0L))
