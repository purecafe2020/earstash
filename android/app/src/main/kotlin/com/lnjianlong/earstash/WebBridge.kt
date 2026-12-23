package com.lnjianlong.earstash

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.webkit.WebSettings
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/**
 * WebView 桥（earstash/web）：YouTube 自己的账号登录用，
 * 镜像 ScreenBridge DouyinWebBridge 的 evalOnPage/openLoginPage。
 *
 * 用户在官方页面用自己的账号登录一次，登录态只留在 WebView
 * 默认 Cookie 会话里（可见登录页与隐藏求值共用同一会话）。
 * App 不读取、不导出、不落盘 Cookie；隐藏求值只在页面上下文
 * 以用户自己的登录态发请求，取回字符串结果。付费/私密内容
 * 不绕过。WebView 用完即销毁。
 */
class WebBridge(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val context: Context get() = activity.applicationContext
    private var loginResult: MethodChannel.Result? = null

    companion object {
        const val CHANNEL = "earstash/web"
        private const val LOGIN_REQUEST_CODE = 0xEA17
        private const val DEFAULT_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeWebView: WebView? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "evalOnPage" -> {
                // 在页面上下文执行 JS 取回字符串（YouTube 解析：
                // 以用户自己的登录态调 player 接口，Cookie 由
                // WebView 会话自动携带，不读取不导出）。
                val url = call.argument<String>("url") ?: ""
                val timeoutMs = call.argument<Int>("timeoutMs") ?: 30_000
                val userAgent = call.argument<String>("userAgent") ?: DEFAULT_UA
                val js = call.argument<String>("js") ?: ""
                if (!url.startsWith("http") || js.isEmpty()) {
                    result.error("BAD_ARGS", "url/js required", null)
                    return
                }
                evalOnPage(url, timeoutMs.toLong(), userAgent, js, result)
            }
            "openLoginPage" -> {
                // 可见的官方登录页：用户用自己的账号登录，登录态
                // 只留在 WebView 会话里（与隐藏桥共用）。
                val url = call.argument<String>("url") ?: ""
                val userAgent = call.argument<String>("userAgent") ?: DEFAULT_UA
                if (!url.startsWith("http")) {
                    result.error("BAD_URL", "url must be http(s)", null)
                    return
                }
                loginResult?.success(false)
                loginResult = result
                val intent = Intent(activity, WebLoginActivity::class.java)
                    .putExtra(WebLoginActivity.EXTRA_URL, url)
                    .putExtra(WebLoginActivity.EXTRA_UA, userAgent)
                activity.startActivityForResult(intent, LOGIN_REQUEST_CODE)
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int) {
        if (requestCode != LOGIN_REQUEST_CODE) return
        val r = loginResult ?: return
        loginResult = null
        r.success(resultCode == Activity.RESULT_OK)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun evalOnPage(
        url: String,
        timeoutMs: Long,
        userAgent: String,
        js: String,
        result: MethodChannel.Result,
    ) {
        destroyActive()
        val webView = WebView(context)
        activeWebView = webView
        var finished = false
        var started = false
        var polling = false
        val deadline = System.currentTimeMillis() + timeoutMs

        fun finish(text: String?, errorCode: String?, errorMsg: String?) {
            if (finished) return
            finished = true
            // 求值期间页面可能刷新登录 Cookie，落盘后再销毁，
            // 下次登录页/求值带得上同一会话。只 flush 不读取。
            CookieManager.getInstance().flush()
            mainHandler.post {
                if (activeWebView === webView) activeWebView = null
                try {
                    webView.stopLoading()
                    webView.webViewClient = WebViewClient()
                    webView.destroy()
                } catch (_: Exception) {
                }
                if (errorCode != null) result.error(errorCode, errorMsg, null)
                else result.success(text ?: "")
            }
        }

        // 与登录页一致放行第三方 Cookie，登录态跨域才带得上。
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance()
            .setAcceptThirdPartyCookies(webView, true)
        with(webView.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            userAgentString = userAgent
            loadsImagesAutomatically = false
            mediaPlaybackRequiresUserGesture = true
            cacheMode = WebSettings.LOAD_DEFAULT
        }

        fun poll() {
            if (finished || polling) return
            polling = true
            val script = if (!started) {
                // 页面就绪后注入表达式，结果存 window.__earEval。
                "(function(){if(document.readyState!=='interactive'&&" +
                    "document.readyState!=='complete')return 'wait';" +
                    "window.__earEval={done:false,text:'',error:''};" +
                    "Promise.resolve().then(function(){return ($js);})" +
                    ".then(function(v){window.__earEval={done:true," +
                    "text:String(v==null?'':v),error:''};})" +
                    ".catch(function(e){window.__earEval={done:true,text:''," +
                    "error:String(e&&e.message?e.message:e)};});" +
                    "return 'started';})()"
            } else {
                "JSON.stringify(window.__earEval||null)"
            }
            webView.evaluateJavascript(script) { raw ->
                polling = false
                if (finished) return@evaluateJavascript
                try {
                    if (raw != null && raw != "null") {
                        val decoded = JSONArray("[" + raw + "]").optString(0, "")
                        if (!started) {
                            if (decoded == "started") started = true
                        } else if (decoded.isNotEmpty()) {
                            val obj = JSONObject(decoded)
                            if (obj.optBoolean("done", false)) {
                                val err = obj.optString("error", "")
                                if (err.isNotEmpty()) {
                                    finish(null, "EVAL_FAILED", err)
                                } else {
                                    finish(obj.optString("text", ""), null, null)
                                }
                                return@evaluateJavascript
                            }
                        }
                    }
                } catch (_: Exception) {
                }
                if (System.currentTimeMillis() >= deadline) {
                    finish(null, "EVAL_TIMEOUT", "page eval timed out")
                } else {
                    mainHandler.postDelayed({ poll() }, 500)
                }
            }
        }

        webView.webViewClient = object : WebViewClient() {
            // 页面跳 App scheme 时别让隐藏 WebView 变成错误页
            // 把求值拖到超时；拦截非 http(s) 跳转留在原页。
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: android.webkit.WebResourceRequest?,
            ): Boolean {
                val scheme = request?.url?.scheme?.lowercase()
                return scheme != null && scheme != "http" &&
                    scheme != "https" && scheme != "about" &&
                    scheme != "data" && scheme != "blob"
            }

            override fun onPageFinished(view: WebView?, pageUrl: String?) {
                poll()
            }
        }
        fun tick() {
            if (finished) return
            poll()
            mainHandler.postDelayed({ tick() }, 1_500)
        }
        mainHandler.postDelayed({ tick() }, 1_500)
        webView.loadUrl(url)
    }

    private fun destroyActive() {
        val old = activeWebView ?: return
        activeWebView = null
        try {
            old.stopLoading()
            old.destroy()
        } catch (_: Exception) {
        }
    }
}
