package com.codebyruman.learnmateai

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val shareChannel = "com.learnmate.ai/share"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "shareText") {
                    val text = call.argument<String>("text")
                    val subject = call.argument<String>("subject") ?: "LearnMate AI Study Notes"

                    if (text.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Cannot share empty notes.", null)
                        return@setMethodCallHandler
                    }

                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_SUBJECT, subject)
                        putExtra(Intent.EXTRA_TEXT, text)
                    }

                    startActivity(Intent.createChooser(sendIntent, "Share Study Notes"))
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }
}
