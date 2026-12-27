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

internal data class PlaybackPoint(val time:Long,val duration:Long) {
    fun matches(other:Long):Boolean {
        if(duration<=0L)return time==0L || other>time
        // A short logo or a slightly different cut is fine. Never translate positions between unrelated videos.
        val tolerance=(duration/20).coerceIn(3000L,90_000L)
        return other>time && kotlin.math.abs(other-duration)<=tolerance
    }
}

// Each candidate is visited at most once until the viewer explicitly retries.
internal fun nextCandidate(index:Int,size:Int,started:Boolean,recover:Boolean):Int? =
    (index+1).takeIf {it in 1 until size && (!started || recover)}
