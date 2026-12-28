package net.kazumi.mobile

import java.io.File
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import org.junit.Test
import org.junit.Assume.assumeTrue

class DirectLiveTest {
    @Test fun searchEndpoints() {
        val root=System.getenv("KAZUMI_RULE_TEST_DIR")
        assumeTrue(root!=null)
        val rows=readIndex(File(root,"index48.json").readText())
        runBlocking {
            val permits=Semaphore(5)
            rows.map { row->async(Dispatchers.IO){
                permits.withPermit {
                    val rule=checkedDownload(row,File(root,"direct48/${row.name}.json").readText())
                    val first=rule.checkDirect("海贼王")
                    val second=if(first==directOK)first else rule.checkDirect("柯南")
                    println("PROBE ${row.name} ${row.version} ${rule.domain} $first | $second")
                }
            }}.awaitAll()
        }
    }
}
