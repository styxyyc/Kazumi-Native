package net.kazumi.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MediaSheet(onDismissRequest:()->Unit,title:@Composable ()->Unit,text:@Composable ()->Unit,
                        confirmButton:@Composable ()->Unit,dismissButton:@Composable ()->Unit={},busy:Boolean=false){
    val working by rememberUpdatedState(busy)
    val state=rememberModalBottomSheetState(skipPartiallyExpanded=true,confirmValueChange={it!=SheetValue.Hidden || !working})
    ModalBottomSheet(onDismissRequest=onDismissRequest,sheetState=state,containerColor=Paper,
        shape=RoundedCornerShape(topStart=28.dp,topEnd=28.dp),tonalElevation=0.dp,
        dragHandle={BottomSheetDefaults.DragHandle(width=38.dp,height=4.dp,color=Muted.copy(.45f))}){
        val parent=androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider
        val light=!Dark
        SideEffect {
            parent?.window?.let {window->
                val bars=androidx.core.view.WindowCompat.getInsetsController(window,window.decorView)
                bars.isAppearanceLightStatusBars=light
                bars.isAppearanceLightNavigationBars=light
            }
        }
        Column(Modifier.fillMaxWidth().imePadding().padding(horizontal=19.dp).padding(bottom=9.dp)){
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                Box(Modifier.weight(1f)){
                    ProvideTextStyle(MaterialTheme.typography.titleLarge.copy(fontWeight=FontWeight.Bold,color=Ink)){title()}
                }
                dismissButton()
            }
            Spacer(Modifier.height(8.dp))
            Box(Modifier.fillMaxWidth().weight(1f,fill=false)){text()}
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.End){confirmButton()}
        }
    }
}

@Composable
internal fun ActionLine(icon:ImageVector,label:String,detail:String="",enabled:Boolean=true,action:()->Unit){
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(Mist)
        .clickable(enabled=enabled,onClick=action).padding(horizontal=14.dp,vertical=12.dp).heightIn(min=33.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        Icon(icon,null,Modifier.size(23.dp),tint=Teal)
        Column(Modifier.weight(1f)){
            Text(label,fontWeight=FontWeight.SemiBold,fontSize=16.sp,color=Ink)
            if(detail.isNotBlank())Text(detail,fontSize=13.sp,color=Muted,maxLines=2,overflow=TextOverflow.Ellipsis,lineHeight=18.sp)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight,null,tint=Muted,modifier=Modifier.size(20.dp))
    }
}
