package net.kazumi.mobile

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document

internal fun grantKey(value:String):String {
    if(!value.startsWith("content:"))return value
    val uri=Uri.parse(value)
    if(!DocumentsContract.isTreeUri(uri))return value
    return DocumentsContract.buildTreeDocumentUri(uri.authority!!,DocumentsContract.getTreeDocumentId(uri)).toString()
}

internal fun ContentResolver.videos(tree:Uri):List<Source> {
    val children=DocumentsContract.buildChildDocumentsUriUsingTree(tree,DocumentsContract.getTreeDocumentId(tree))
    val files=mutableListOf<Source>()
    query(children,arrayOf(Document.COLUMN_DOCUMENT_ID,Document.COLUMN_DISPLAY_NAME,Document.COLUMN_MIME_TYPE),null,null,null)?.use { c ->
        while(c.moveToNext()) {
            val name=c.getString(1) ?: continue
            val mime=c.getString(2).orEmpty()
            if(mime==Document.MIME_TYPE_DIR) continue
            if(!mime.startsWith("video/") && name.substringAfterLast('.').lowercase() !in setOf("mp4","mkv","webm","mov","m4v","avi","ts"))continue
            require(files.size<5000)
            files+=Source(DocumentsContract.buildDocumentUriUsingTree(tree,c.getString(0)).toString(),name)
        }
    } ?: error("unavailable")
    return files.distinctBy{it.uri}.sortedWith(compareBy({Matching.number(it.name) ?: Int.MAX_VALUE},{it.name}))
}

internal fun seasonNumbers(files:List<Source>,start:Int?,existing:Set<String>):List<String> {
    var i=start ?: 0
    return files.map {
        if(it.uri in existing || Regex("(?i)预告|花絮|trailer|\\bPV[0-9]*\\b").containsMatchIn(it.name)) ""
        else (if(start!=null) i++ else Matching.number(it.name))?.toString().orEmpty()
    }
}
