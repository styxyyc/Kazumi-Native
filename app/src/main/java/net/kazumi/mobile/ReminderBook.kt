package net.kazumi.mobile

import android.Manifest
import android.app.*
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings

private const val CHANNEL = "airings"
private const val FIRE = "net.kazumi.mobile.AIRING"
private const val OPEN = "net.kazumi.mobile.OPEN_AIRING"
private const val SUBJECT = "subject"
private const val IMMUTABLE_UPDATE = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

internal class ReminderBook(private val context:Context) {
    private val prefs=context.getSharedPreferences("reminders",Context.MODE_PRIVATE)
    private val alarms=context.getSystemService(AlarmManager::class.java)
    private val notifications=context.getSystemService(NotificationManager::class.java)
    fun all()=prefs.all.mapNotNull { (key,value) ->
        (value as? String)?.let(Airing::read)?.takeIf{it.show.id.toString()==key}
    }
    fun find(id:Int)=prefs.getString(id.toString(),null)?.let(Airing::read)?.takeIf{it.show.id==id}

    private fun alarmIntent(id:Int)=Intent(context,AiringReceiver::class.java).setAction(FIRE).putExtra(SUBJECT,id)
    private fun pending(id:Int)=PendingIntent.getBroadcast(context,id,alarmIntent(id),IMMUTABLE_UPDATE)
    private fun hasAlarm(id:Int)=PendingIntent.getBroadcast(context,id,alarmIntent(id),
        PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)!=null
    private fun plan(item:Airing) {
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,item.next().toInstant().toEpochMilli(),pending(item.show.id))
    }
    fun enabled()=notifications.areNotificationsEnabled() &&
        notifications.getNotificationChannel(CHANNEL)?.importance!=NotificationManager.IMPORTANCE_NONE

    fun save(item:Airing) {
        val channel=NotificationChannel(CHANNEL,"放送提醒",NotificationManager.IMPORTANCE_DEFAULT)
        notifications.createNotificationChannel(channel)
        check(enabled())
        plan(item)
        prefs.edit().putString(item.show.id.toString(),item.encode()).apply()
    }

    fun remove(id:Int) {
        prefs.edit().remove(id.toString()).apply()
        pending(id).also { alarms.cancel(it);it.cancel() }
        notifications.cancel(id)
    }

    fun settings():Intent {
        val app=Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        if(notifications.areNotificationsEnabled() && notifications.getNotificationChannel(CHANNEL)!=null) {
            app.action=Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS
            app.putExtra(Settings.EXTRA_CHANNEL_ID,CHANNEL)
        }
        return app.putExtra(Settings.EXTRA_APP_PACKAGE,context.packageName)
    }

    fun fromIntent(intent:Intent):Show? {
        if(intent.action!=OPEN)return null
        return find(intent.getIntExtra(SUBJECT,0))?.show
    }

    // A force-stop may cancel the system alarm but leave our settings intact.
    // Preserve queued inexact alarms when returning to the app just after their scheduled time.
    fun restore(onlyMissing:Boolean=false) {
        val items=all()
        if(items.isEmpty() || !enabled())return
        items.forEach { item->
            if(!onlyMissing || !hasAlarm(item.show.id))runCatching {plan(item)}
        }
    }

    fun fire(id:Int) {
        val item=find(id) ?: return
        if(context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED || !enabled()){
            pending(id).cancel()
            return
        }
        plan(item)
        val intent=Intent(context,MainActivity::class.java).setAction(OPEN).putExtra(SUBJECT,id)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open=PendingIntent.getActivity(context,id,intent,IMMUTABLE_UPDATE)
        val card=Notification.Builder(context,CHANNEL)
            .setSmallIcon(R.drawable.ic_airing)
            .setContentTitle(item.show.title)
            .setContentText("到放送提醒时间了，点按查看剧集")
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(open).setAutoCancel(true).setTimeoutAfter(12*60*60*1000L).build()
        notifications.notify(id,card)
    }
}

class AiringReceiver:BroadcastReceiver() {
    override fun onReceive(context:Context,intent:Intent) {
        val book=ReminderBook(context.applicationContext)
        when(intent.action) {
            FIRE -> runCatching {book.fire(intent.getIntExtra(SUBJECT,0))}
            Intent.ACTION_BOOT_COMPLETED,Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,Intent.ACTION_TIMEZONE_CHANGED -> book.restore()
        }
    }
}
