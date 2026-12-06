package com.hobcrew.app

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// local_auth shows the biometric prompt as a fragment, so it needs a
// FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    private var callAudio: CallAudio? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        callAudio = CallAudio(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        callAudio?.close()
        callAudio = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
