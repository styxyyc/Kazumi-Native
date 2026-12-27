package net.kazumi.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import androidx.core.view.WindowCompat

@Composable
internal fun Frosted(modifier:Modifier=Modifier,content:@Composable RowScope.()->Unit){
    Row(modifier.shadow(7.dp,CircleShape).clip(CircleShape)
        .background(Brush.verticalGradient(if(Dark)listOf(Color(0xF332373F),Color(0xF121252A)) else listOf(Color.White.copy(.96f),Color(0xF0F6F7F8))))
        .border(1.dp,Color.White.copy(if(Dark).16f else .88f),CircleShape),
        verticalAlignment=Alignment.CenterVertically,content=content)
}

@Composable
internal fun RoundAction(icon:ImageVector,label:String,tint:Color=Teal,action:()->Unit){
    IconButton(action,Modifier.size(48.dp)){Icon(icon,label,tint=tint,modifier=Modifier.size(22.dp))}
}

@Composable
internal fun Segments(items:List<String>,selected:Int,modifier:Modifier=Modifier,choose:(Int)->Unit){
    Row(modifier.fillMaxWidth().clip(CircleShape).background(Mist).padding(3.dp)){
        items.forEachIndexed {i,name->
            val active=i==selected
            Box(Modifier.weight(1f).heightIn(min=38.dp)
                .then(if(active)Modifier.shadow(2.dp,CircleShape).background(if(Dark)Color(0xFF3A4048) else Paper,CircleShape) else Modifier)
                .clip(CircleShape).semantics {this.selected=active}.clickable{choose(i)},contentAlignment=Alignment.Center){
                Text(name,fontSize=14.sp,fontWeight=if(active)FontWeight.Bold else FontWeight.Medium,
                    color=if(active) Ink else Muted,maxLines=1)
            }
        }
    }
}

@Composable
private fun TabBar(s:Session,sheet:GraphicsLayer,modifier:Modifier=Modifier){
    val names=listOf("首页","媒体库","时间表","搜索")
    val icons=listOf(Icons.Default.Home,Icons.AutoMirrored.Filled.List,Icons.Default.DateRange,Icons.Default.Search)
    var origin by remember {mutableStateOf(Offset.Zero)}
    Box(modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Transparent,Paper.copy(.42f))))
        .navigationBarsPadding().padding(horizontal=18.dp,vertical=9.dp),contentAlignment=Alignment.Center){
        Box(Modifier.widthIn(max=540.dp).fillMaxWidth().shadow(8.dp,CircleShape).clip(CircleShape)
            .border(1.dp,Color.White.copy(if(Dark).16f else .88f),CircleShape)){
            Box(Modifier.matchParentSize().onGloballyPositioned { origin=it.positionInRoot() }
                .blur(18.dp).drawBehind {
                    translate(-origin.x,-origin.y){ drawLayer(sheet) }
                })
            Row(Modifier.fillMaxWidth().background(Brush.verticalGradient(if(Dark)listOf(Color(0xC520242A),Color(0xD40F1116)) else listOf(Color.White.copy(.74f),Color(0xACF6F9FC))))){
                names.forEachIndexed {index,name->
                    val active=s.tab==index
                    Column(Modifier.weight(1f).padding(4.dp).clip(CircleShape)
                        .background(if(active)Teal.copy(.13f) else Color.Transparent)
                        .semantics {selected=active}.clickable(role=Role.Tab){
                            s.switchTo(index)
                        }.padding(vertical=5.dp),horizontalAlignment=Alignment.CenterHorizontally){
                        val color=if(active)Teal else Ink
                        val cutout=Paper
                        if(index==1)Canvas(Modifier.size(23.dp)){
                            val u=size.width/24
                            for(i in 0..2){
                                rotate(if(i==2)-12f else 0f,pivot=Offset((5+6*i)*u,5*u)){
                                    drawRoundRect(color,Offset((3+6*i)*u,3*u),Size(4*u,18*u),CornerRadius(1.3f*u))
                                    drawLine(cutout.copy(.65f),Offset((4+6*i)*u,7*u),Offset((6+6*i)*u,7*u),strokeWidth=u)
                                }
                            }
                        }else Icon(icons[index],null,Modifier.size(23.dp),tint=color)
                        Text(name,color=color,fontSize=11.sp,lineHeight=15.sp,fontWeight=FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun Shell(s: Session, activity: MainActivity) {
    Discovery(s)
    val saved=rememberSaveableStateHolder()
    val show=s.detail
    val adding=show!=null && show.id<0 && s.sourceDialog && s.library.shows.none {it.id==show.id}
    if(s.rulePage.isNotEmpty())RulePanel(s)
    BackHandler(!s.playing && (show!=null || s.tab!=0)){
        if(show!=null)s.popDetail() else s.switchTo(0)
    }
    if(show!=null && s.playing){
        KazumiTheme(activity.appearance,cinema=true){PlayerPage(s,show,activity)}
        return
    }
    val light = !Dark
    SideEffect {
        val bars=WindowCompat.getInsetsController(activity.window,activity.window.decorView)
        if(show==null || adding)bars.isAppearanceLightStatusBars=light
        bars.isAppearanceLightNavigationBars=light
    }
    val sheet=rememberGraphicsLayer()
    Box(Modifier.fillMaxSize().background(Paper)){
        Box(Modifier.fillMaxSize().drawWithContent {
            sheet.record { this@drawWithContent.drawContent() }
            drawLayer(sheet)
        }) {
        if(show!=null && !adding){
            saved.SaveableStateProvider("detail-"+s.tab+"-"+show.id){ DetailPage(s,show) }
            if(s.sourceDialog && s.rulePage.isEmpty())Sources(s,show)
        }else {
            Box(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding()){
                saved.SaveableStateProvider(s.tab) {
                    when(s.tab){
                        0 -> RefreshSurface(s){Home(s,activity.appearance)}
                        1 -> Shelf(s)
                        2 -> RefreshSurface(s){Schedule(s)}
                        3 -> SearchPage(s)
                    }
                }
            }
        }
        }
        if(adding)Sources(s,show)
        if(!WindowInsets.isImeVisible)TabBar(s,sheet,Modifier.align(Alignment.BottomCenter))
    }
}
