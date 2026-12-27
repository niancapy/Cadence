package dev.cadence.cadence_client

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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

    private fun openUrl(url: String?): Boolean {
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
        if (uri.host.isNullOrEmpty() || uri.userInfo != null) return false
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
