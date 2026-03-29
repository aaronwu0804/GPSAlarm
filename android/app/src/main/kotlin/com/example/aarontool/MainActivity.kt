package com.example.aarontool

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
	private val audioRouteChannel = "aarontool/audio_route"
	private var headsetAlarmPlayer: MediaPlayer? = null

	override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
		super.configureFlutterEngine(flutterEngine)

		MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioRouteChannel)
			.setMethodCallHandler { call, result ->
				when (call.method) {
					"isHeadsetConnected" -> result.success(isHeadsetConnected())
					"startHeadsetAlarm" -> {
						startHeadsetAlarm()
						result.success(null)
					}
					"stopHeadsetAlarm" -> {
						stopHeadsetAlarm()
						result.success(null)
					}
					else -> result.notImplemented()
				}
			}
	}

	override fun onDestroy() {
		stopHeadsetAlarm()
		super.onDestroy()
	}

	private fun isHeadsetConnected(): Boolean {
		val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager

		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
			return audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { device ->
				when (device.type) {
					AudioDeviceInfo.TYPE_WIRED_HEADSET,
					AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
					AudioDeviceInfo.TYPE_USB_HEADSET,
					AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
					AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
					AudioDeviceInfo.TYPE_HEARING_AID,
					AudioDeviceInfo.TYPE_BLE_HEADSET,
					AudioDeviceInfo.TYPE_BLE_SPEAKER -> true
					else -> false
				}
			}
		}

		@Suppress("DEPRECATION")
		return audioManager.isWiredHeadsetOn ||
			audioManager.isBluetoothA2dpOn ||
			audioManager.isBluetoothScoOn
	}

	private fun startHeadsetAlarm() {
		stopHeadsetAlarm()

		val alarmUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
			?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
			?: return

		headsetAlarmPlayer = MediaPlayer().apply {
			setDataSource(this@MainActivity, alarmUri)
			setAudioAttributes(
				AudioAttributes.Builder()
					.setUsage(AudioAttributes.USAGE_MEDIA)
					.setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
					.build()
			)
			isLooping = true
			prepare()
			start()
		}
	}

	private fun stopHeadsetAlarm() {
		headsetAlarmPlayer?.apply {
			if (isPlaying) {
				stop()
			}
			release()
		}
		headsetAlarmPlayer = null
	}
}
