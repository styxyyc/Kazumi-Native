package net.kazumi.mobile

import android.content.SharedPreferences
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*

internal val LocalPosterColumns=compositionLocalOf {3}
internal val NightInk=Color(0xFF15171A)
internal val Ink: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurface
internal val Paper: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surface
internal val Teal: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.primary
internal val OnAccent: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onPrimary
internal val Muted: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant
internal val Mist: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainer
internal val Dark: Boolean @Composable @ReadOnlyComposable get() = Paper != Color.White

private data class Swatch(val name:String,val light:Color,val dark:Color)
private val palette=listOf(
    Swatch("湖蓝",Color(0xFF007487),Color(0xFF77DCE6)),
    Swatch("靛蓝",Color(0xFF3457C9),Color(0xFFA9C1FF)),
    Swatch("紫罗兰",Color(0xFF7645B1),Color(0xFFD0B0FF)),
    Swatch("蔷薇",Color(0xFFB02F59),Color(0xFFFF9AB4)),
    Swatch("松绿",Color(0xFF18734D),Color(0xFF89DEAF))
)

internal val homeSections=listOf("继续观看","精选推荐","今日放送","正在追番","最新上架","当季新番","本地视频","热门动画","我的喜爱","高分作品","接下来放送","口碑回顾","往季精选")
internal fun orderedSections(order:List<String>)=((if("动画精选" in order && "精选推荐" !in order)homeSections.take(2) else emptyList())+order.filter{it in homeSections}+homeSections).distinct()

internal class Appearance(private val prefs:SharedPreferences){
    var columns by mutableIntStateOf(if(prefs.getInt("columns",3)==4)4 else 3)
        private set
    fun chooseColumns(count:Int){
        require(count in 3..4)
        columns=count
        prefs.edit().putInt("columns",count).apply()
    }
    var mode by mutableIntStateOf(prefs.getInt("mode",0).coerceIn(0,2))
        private set
    var color by mutableIntStateOf(prefs.getInt("accent",0).takeIf{it in palette.indices} ?: 0)
        private set
    var order by mutableStateOf(orderedSections(prefs.getString("order","").orEmpty().split(',')))
        private set
    var hidden by mutableStateOf(prefs.getStringSet("hidden",emptySet()).orEmpty().intersect(homeSections.toSet()))
        private set
    fun chooseMode(i:Int){mode=i; prefs.edit().putInt("mode",i).apply()}
    fun chooseAccent(i:Int){color=i; prefs.edit().putInt("accent",i).apply()}
    fun shift(i:Int){
        if(i !in 1 until order.size)return
        order=order.toMutableList().apply {add(i-1,removeAt(i))}
        prefs.edit().putString("order",order.joinToString(",")).apply()
    }
    fun toggle(name:String){
        hidden=if(name in hidden)hidden-name else hidden+name
        prefs.edit().putStringSet("hidden",hidden).apply()
    }
    fun resetSections(){
        order=homeSections
        hidden=emptySet()
        prefs.edit().remove("order").remove("hidden").apply()
    }
}

@Composable
internal fun KazumiTheme(style:Appearance,cinema:Boolean=false,content:@Composable ()->Unit){
    val dark=cinema || style.mode==2 || (style.mode==0 && isSystemInDarkTheme())
    val swatch=palette[style.color]
    val ink=if(dark)Color(0xFFF5F6F8) else NightInk
    val paper=if(dark) Color(0xFF0D0F12) else Color.White
    val panel=if(dark) Color(0xFF1D2025) else Color(0xFFF3F5F7)
    val soft=if(dark) Color(0xFFADB2BC) else Color(0xFF626970)
    val primary=if(dark)swatch.dark else swatch.light
    val container=primary.copy(alpha=if(dark).26f else .12f)
    val base=if(dark)darkColorScheme() else lightColorScheme()
    val colors=base.copy(
        background=paper, surface=paper, onBackground=ink, onSurface=ink, surfaceTint=primary,
        onSurfaceVariant=soft, primary=primary, onPrimary=paper, secondary=primary, onSecondary=paper,
        secondaryContainer=container, onSecondaryContainer=ink, primaryContainer=container,
        onPrimaryContainer=ink, surfaceContainerLow=panel, surfaceContainer=panel,
        surfaceContainerHigh=if(dark)Color(0xFF24272C) else paper, surfaceContainerHighest=panel,
        surfaceVariant=panel, outline=soft, outlineVariant=soft.copy(.25f)
    )
    MaterialTheme(colorScheme=colors,content=content)
}

@Composable
internal fun StylePanel(style:Appearance,dismiss:()->Unit){
    MediaSheet(onDismissRequest=dismiss,title={Text("外观与首页")},
        confirmButton={TextButton(dismiss){Text("完成")}},text={
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())){
                Spacer(Modifier.height(7.dp))
                Segments(listOf("跟随系统","浅色","深色"),style.mode,choose=style::chooseMode)
                Spacer(Modifier.height(20.dp))
                Text("每行封面",fontWeight=FontWeight.Bold,fontSize=17.sp)
                Spacer(Modifier.height(8.dp))
                Segments(listOf("3 张","4 张"),style.columns-3){style.chooseColumns(it+3)}
                Spacer(Modifier.height(18.dp))
                Text("强调色",fontWeight=FontWeight.Bold,fontSize=17.sp)
                Row(Modifier.fillMaxWidth().padding(vertical=9.dp),horizontalArrangement=Arrangement.SpaceBetween){
                    palette.forEachIndexed {i,tone->
                        val active=style.color==i
                        val fill=if(Dark)tone.dark else tone.light
                        Box(Modifier.size(48.dp).clip(CircleShape)
                            .semantics {selected=active;contentDescription=tone.name}
                            .clickable {style.chooseAccent(i)}
                            .border(2.dp,if(active)fill else Color.Transparent,CircleShape)
                            .padding(5.dp).background(fill,CircleShape),contentAlignment=Alignment.Center){
                            if(active)Icon(Icons.Default.Check,null,tint=Paper,modifier=Modifier.size(21.dp))
                        }
                    }
                }
                Row(verticalAlignment=Alignment.CenterVertically){
                    Text("首页栏目",Modifier.weight(1f),fontWeight=FontWeight.Bold,fontSize=17.sp)
                    TextButton(style::resetSections){Text("恢复默认")}
                }
                style.order.forEachIndexed {i,name->key(name){
                    Row(Modifier.fillMaxWidth().heightIn(min=51.dp),verticalAlignment=Alignment.CenterVertically){
                        Text(name,Modifier.weight(1f),color=if(name in style.hidden)Muted else Ink)
                        IconButton({style.shift(i)},enabled=i>0){
                            Icon(Icons.Default.KeyboardArrowUp,"上移"+name,tint=if(i>0)Teal else Muted.copy(.22f))
                        }
                        Switch(name !in style.hidden,{style.toggle(name)},Modifier.semantics {contentDescription="显示"+name})
                    }
                }}
            }
        })
}
