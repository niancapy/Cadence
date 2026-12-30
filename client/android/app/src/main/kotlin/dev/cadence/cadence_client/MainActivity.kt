package dev.cadence.cadence_client

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var siteResult: MethodChannel.Result? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 7321) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        fun respond() {
            val pending = siteResult
            siteResult = null
            pending?.success(mapOf("status" to (data?.getStringExtra("status") ?: "cancelled")))
        }
        // The next domain must start in a fresh WebView process.
        val process = data?.extras?.getBinder("siteProcess")
        if (process == null) {
            respond()
            return
        }
        try {
            process.linkToDeath({ runOnUiThread { respond() } }, 0)
        } catch (_: android.os.RemoteException) {
            respond() // Already exited.
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cadence/secret_box")
            .setMethodCallHandler(SecretBoxHandler)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cadence/site_webview")
            .setMethodCallHandler { call, result ->
                val clear = call.method == "clearSiteWebViewCookies"
                if (!clear && call.method != "openSiteSession") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val key = call.argument<String>("partitionKey")
                val url = call.argument<String>("url")
                when {
                    key == null || !key.matches(Regex("[a-f0-9]{64}")) ||
                        (!clear && (!isHttpsUrl(url) || url!!.contains('\''))) ->
                        result.success(mapOf("status" to "error", "errorCode" to "invalidRequest"))
                    siteResult != null ->
                        result.success(mapOf("status" to "error", "errorCode" to "busy"))
                    android.os.Build.VERSION.SDK_INT < 28 ->
                        result.success(mapOf("status" to "unavailable"))
                    else -> {
                        val intent = Intent(this, SiteWebViewActivity::class.java)
                            .putExtra("partitionKey", key)
                            .putExtra("clear", clear)
                            .putExtra("url", url)
                            .putExtra("title", call.argument<String>("title"))
                        startActivityForResult(intent, 7321)
                        siteResult = result
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cadence/external_url")
            .setMethodCallHandler { call, result ->
                if (call.method == "openUrl") {
                    result.success(openUrl(call.arguments as? String))
                } else {
                    result.notImplemented()
                }
            }
    }

    private val percentEncodedControl = Regex(
        "%(?:0[0-9a-f]|1[0-9a-f]|7f|c2%[89][0-9a-f])",
        RegexOption.IGNORE_CASE,
    )

    private fun isUnicodeWhitespace(code: Int): Boolean =
        code == 0x0020 ||
            code in 0x0009..0x000D ||
            code == 0x0085 ||
            code == 0x00A0 ||
            code == 0x1680 ||
            code in 0x2000..0x200A ||
            code == 0x2028 ||
            code == 0x2029 ||
            code == 0x202F ||
            code == 0x205F ||
            code == 0x3000 ||
            code == 0xFEFF

    private fun isUnsafeUrlChar(ch: Char): Boolean {
        val code = ch.code
        return code in 0x00..0x1F ||
            code == 0x7F ||
            code in 0x80..0x9F ||
            ch == '"' ||
            ch == '\\' ||
            isUnicodeWhitespace(code)
    }

    private fun isHttpsUrl(url: String?): Boolean {
        if (url == null ||
            !url.startsWith("https://") ||
            url.any(::isUnsafeUrlChar) ||
            percentEncodedControl.containsMatchIn(url)) {
            return false
        }
        val authority = url.substring(8)
            .substringBefore('/')
            .substringBefore('?')
            .substringBefore('#')
        if (authority.isEmpty() ||
            authority.startsWith(':') ||
            authority.contains('@') ||
            authority.contains('%')) {
            return false
        }
        val uri = Uri.parse(url)
        return !uri.host.isNullOrEmpty() && uri.userInfo == null
    }

    private fun openUrl(url: String?): Boolean {
        if (!isHttpsUrl(url)) return false
        val uri = Uri.parse(url)
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
