package com.example.wardrobe_plus

import android.Manifest
import android.content.pm.PackageManager
import android.provider.CalendarContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    private val channelName = "wardrobe_plus/calendar"
    private val permissionRequestCode = 4801
    private var pendingConnect: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) ==
                            PackageManager.PERMISSION_GRANTED) {
                            readToday(result)
                        } else if (pendingConnect == null) {
                            pendingConnect = result
                            requestPermissions(
                                arrayOf(Manifest.permission.READ_CALENDAR), permissionRequestCode
                            )
                        } else {
                            result.success(mapOf("status" to "error"))
                        }
                    }
                    "readToday" -> {
                        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) ==
                            PackageManager.PERMISSION_GRANTED) {
                            readToday(result)
                        } else {
                            result.success(mapOf("status" to "denied"))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != permissionRequestCode) return
        val result = pendingConnect ?: return
        pendingConnect = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            readToday(result)
        } else {
            result.success(mapOf("status" to "denied"))
        }
    }

    private fun readToday(result: MethodChannel.Result) {
        // Instances expands recurring events. Querying runs off the UI thread.
        Thread {
            val response = try {
                val start = Calendar.getInstance().apply {
                    set(Calendar.HOUR_OF_DAY, 0)
                    set(Calendar.MINUTE, 0)
                    set(Calendar.SECOND, 0)
                    set(Calendar.MILLISECOND, 0)
                }
                val end = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }
                val startMs = start.timeInMillis
                val endMs = end.timeInMillis
                val today = dateKey(start)
                val projection = arrayOf(
                    CalendarContract.Events.TITLE,
                    CalendarContract.Instances.BEGIN,
                    CalendarContract.Instances.END,
                    CalendarContract.Events.ALL_DAY
                )
                val events = mutableListOf<Map<String, Any>>()
                val cursor = CalendarContract.Instances.query(
                    contentResolver, projection, startMs, endMs
                ) ?: throw IllegalStateException("Calendar provider unavailable")
                cursor.use { cursor ->
                        val titleIndex = cursor.getColumnIndexOrThrow(CalendarContract.Events.TITLE)
                        val beginIndex = cursor.getColumnIndexOrThrow(CalendarContract.Instances.BEGIN)
                        val endIndex = cursor.getColumnIndexOrThrow(CalendarContract.Instances.END)
                        val allDayIndex = cursor.getColumnIndexOrThrow(CalendarContract.Events.ALL_DAY)
                        while (cursor.moveToNext()) {
                            val begin = cursor.getLong(beginIndex)
                            val finish = cursor.getLong(endIndex)
                            val allDay = cursor.getInt(allDayIndex) == 1
                            val occursToday = if (allDay) {
                                utcDateKey(begin) <= today && today < utcDateKey(finish)
                            } else {
                                begin < endMs && finish > startMs
                            }
                            if (occursToday) {
                                events.add(mapOf(
                                    "title" to (cursor.getString(titleIndex) ?: "(Untitled event)"),
                                    "begin" to begin,
                                    "end" to finish,
                                    "allDay" to allDay
                                ))
                            }
                        }
                }
                events.sortWith(compareBy({ if (it["allDay"] == true) 0 else 1 },
                    { it["begin"] as Long }))
                mapOf("status" to "ok", "events" to events)
            } catch (_: Exception) {
                mapOf("status" to "error")
            }
            runOnUiThread { result.success(response) }
        }.start()
    }

    private fun dateKey(calendar: Calendar): Int =
        calendar.get(Calendar.YEAR) * 10000 +
            (calendar.get(Calendar.MONTH) + 1) * 100 + calendar.get(Calendar.DAY_OF_MONTH)

    private fun utcDateKey(millis: Long): Int = dateKey(
        Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { timeInMillis = millis }
    )
}
