package co.senas.senas

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.util.AtomicFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    private fun initTts() {
        if (tts != null) return
        lateinit var engine: TextToSpeech
        engine = TextToSpeech(this) { status ->
            if (status != TextToSpeech.SUCCESS) return@TextToSpeech
            val locales = listOf(
                Locale.forLanguageTag("es-CO"),
                Locale.forLanguageTag("es-ES"),
                Locale.forLanguageTag("es"),
            )
            for (locale in locales) {
                val res = engine.setLanguage(locale)
                if (res != TextToSpeech.LANG_MISSING_DATA &&
                    res != TextToSpeech.LANG_NOT_SUPPORTED
                ) {
                    break
                }
            }
            ttsReady = true
        }
        tts = engine
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        initTts()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "co.senas.senas/actions")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "readExamples" -> {
                        try {
                            val file = AtomicFile(File(filesDir, "examples.jsonl"))
                            result.success(if (file.baseFile.exists()) file.readFully().toString(Charsets.UTF_8) else "")
                        } catch (failure: Exception) {
                            result.error("read", failure.message, null)
                        }
                    }
                    "openSettings" -> {
                        startActivity(Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null)
                        ))
                        result.success(null)
                    }
                    "speak" -> {
                        val text = call.arguments as? String
                        if (!text.isNullOrBlank() && ttsReady) {
                            tts?.speak(
                                text,
                                TextToSpeech.QUEUE_FLUSH,
                                null,
                                "senas-${System.nanoTime()}"
                            )
                        }
                        result.success(null)
                    }
                    "saveExample" -> {
                        try {
                            val json = call.arguments as String
                            require(org.json.JSONObject(json).has("repetition"))
                            val file = AtomicFile(File(filesDir, "examples.jsonl"))
                            val previous = if (file.baseFile.exists()) file.readFully() else byteArrayOf()
                            val output = file.startWrite()
                            try {
                                output.write(previous)
                                output.write((json + "\n").toByteArray(Charsets.UTF_8))
                                file.finishWrite(output)
                            } catch (failure: Exception) {
                                file.failWrite(output)
                                throw failure
                            }
                            result.success(null)
                        } catch (failure: Exception) {
                            result.error("write", failure.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onPause() {
        tts?.stop()
        super.onPause()
    }

    override fun onDestroy() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ttsReady = false
        super.onDestroy()
    }
}
