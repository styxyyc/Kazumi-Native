package net.kazumi.mobile

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal fun recentlyLoaded(saved:Long,now:Long,minutes:Int)=
    saved>0 && now-saved in 0L until minutes*60_000L

// One title per rule. Never persist temporary source URLs.
internal class RecentValue<K,V:Any>(private val clock:()->Long=System::currentTimeMillis) {
    private val lock=Mutex()
    private var key:K?=null
    private var value:V?=null
    private var at=0L
    suspend fun get(id:K,load:suspend ()->V):V=lock.withLock {
        if(key==id && recentlyLoaded(at,clock(),2))value?.let {return@withLock it}
        load().also {key=id;value=it;at=clock()}
    }
}
