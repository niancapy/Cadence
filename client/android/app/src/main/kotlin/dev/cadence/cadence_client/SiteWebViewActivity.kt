package dev.cadence.cadence_client

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

class SiteWebViewActivity : Activity() {
    private val processToken = android.os.Binder()
    private var browser: WebView? = null

    companion object {
        private var profile: String? = null
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setResult(RESULT_CANCELED, response("cancelled"))
        val key = intent.getStringExtra("partitionKey")!!
        if (android.os.Build.VERSION.SDK_INT < 28 ||
            WebView.getCurrentWebViewPackage() == null) {
            complete("unavailable")
            return
        }
        if (profile == null) {
            WebView.setDataDirectorySuffix(key)
            profile = key
        } else if (profile != key) {
            complete("error")
            return
        }
        val web = WebView(this)
        browser = web
        if (intent.getBooleanExtra("clear", false)) {
            clearSite(web) { complete("completed") }
            return
        }
        val url = intent.getStringExtra("url")!!
        val heading = TextView(this)
        val layout = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        layout.fitsSystemWindows = true
        layout.addView(heading)
        val actions = LinearLayout(this)
        fun button(label: String, action: () -> Unit) {
            actions.addView(Button(this).apply {
                text = label
                setOnClickListener { action() }
            }, LinearLayout.LayoutParams(0, -2, 1f))
        }
        button("??") { web.reload() }
        button("??????") { clearSite(web) { if (!isFinishing) web.loadUrl(url) } }
        button("?????") { complete("completed") }
        layout.addView(actions)
        layout.addView(web, LinearLayout.LayoutParams(-1, 0, 1f))
        setContentView(layout)
        web.settings.apply {
            allowFileAccess = false
            allowContentAccess = false
            javaScriptEnabled = true
            domStorageEnabled = true
            setSupportMultipleWindows(true)
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                request.url.scheme != "https" && request.url.scheme != "http"

            override fun onPageStarted(view: WebView, url: String, icon: android.graphics.Bitmap?) {
                heading.text = listOf(intent.getStringExtra("title"), Uri.parse(url).host)
                    .joinToString(" ? ")
            }
        }
        web.loadUrl(url)
    }

    private fun clearSite(web: WebView, done: () -> Unit) {
        web.stopLoading()
        web.clearCache(true)
        web.clearHistory()
        WebStorage.getInstance().deleteAllData()
        CookieManager.getInstance().removeAllCookies {
            CookieManager.getInstance().flush()
            done()
        }
    }

    private fun response(status: String) = Intent().putExtras(Bundle().apply {
        putString("status", status)
        putBinder("siteProcess", processToken)
    })

    private fun complete(status: String) {
        setResult(RESULT_OK, response(status))
        finish()
    }

    override fun onDestroy() {
        browser?.let {
            CookieManager.getInstance().flush()
            (it.parent as? LinearLayout)?.removeView(it)
            it.destroy()
        }
        super.onDestroy()
        // WebView's data directory is immutable for the lifetime of this private process.
        if (isFinishing) android.os.Process.killProcess(android.os.Process.myPid())
    }
}
