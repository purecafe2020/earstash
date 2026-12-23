package com.lnjianlong.earstash

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Message
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 可见的官方登录页（YouTube 自己的账号登录用），镜像
 * ScreenBridge WebLoginActivity（无 Cookie 导出分支）。
 *
 * 用户在这里用自己的账号登录 YouTube 官方页面；登录态只
 * 留在 WebView 默认 Cookie 会话里（与隐藏解析桥共用同一
 * 会话），App 不读取、不导出 Cookie。点「登录完成」关闭
 * 并回传结果；按返回键视为取消。
 */
class WebLoginActivity : Activity() {

    private var webView: WebView? = null

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.getStringExtra(EXTRA_URL) ?: "https://www.youtube.com/"
        val userAgent = intent.getStringExtra(EXTRA_UA)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(32, 16, 16, 16)
        }
        val hint = TextView(this).apply {
            text = when {
                    url.contains("youtube.com") ->
                        "在 YouTube 官方页面登录后，点右侧「登录完成」"
                    url.contains("bilibili.com") ||
                        url.contains("xiaoyuzhoufm.com") ->
                        "短信/验证码或密码登录（扫码需另一台设备）后，点右侧「登录完成」"
                    else -> "在官方页面登录后，点右侧「登录完成」"
                }
            textSize = 14f
            layoutParams = LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f,
            )
        }
        val done = Button(this).apply {
            text = "登录完成"
            setOnClickListener {
                // 确保登录 Cookie 落盘，隐藏解析桥随后能带上同一会话。
                // 只 flush，不读取、不导出。
                CookieManager.getInstance().flush()
                setResult(RESULT_OK)
                finish()
            }
        }
        bar.addView(hint)
        bar.addView(done)
        root.addView(bar)

        val wv = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f,
            )
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.javaScriptCanOpenWindowsAutomatically = true
            // 登录流程常 window.open 弹窗（Google/B站/小宇宙）；
            // 不开多窗口支持时弹窗被静默丢弃，登录卡死。
            settings.setSupportMultipleWindows(true)
            // Google 登录跨 accounts.google.com/youtube.com
            // 域写 Cookie，必须放行第三方 Cookie，否则登录态
            // 落不了盘、隐藏解析桥带不上会话。
            CookieManager.getInstance().setAcceptCookie(true)
            CookieManager.getInstance()
                .setAcceptThirdPartyCookies(this, true)
            if (!userAgent.isNullOrEmpty()) settings.userAgentString = userAgent
            webViewClient = object : WebViewClient() {
                // 官方页常跳 App scheme（bilibili://、intent://
                // 等拉起自家 App）。WebView 直接加载会报
                // ERR_UNKNOWN_URL_SCHEME 并把登录页打成错误页；
                // 这里拦截：能拉起外部 App 就拉起，拉不起就
                // 留在当前页继续网页登录，绝不毁掉登录流程。
                override fun shouldOverrideUrlLoading(
                    view: WebView?,
                    request: WebResourceRequest?,
                ): Boolean {
                    val uri = request?.url ?: return false
                    val scheme = uri.scheme?.lowercase() ?: return false
                    if (scheme == "http" || scheme == "https" ||
                        scheme == "about" || scheme == "data" ||
                        scheme == "blob"
                    ) return false
                    try {
                        val intent = if (scheme == "intent") {
                            Intent.parseUri(uri.toString(),
                                Intent.URI_INTENT_SCHEME)
                        } else {
                            Intent(Intent.ACTION_VIEW, uri)
                        }
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                    } catch (_: Exception) {
                        // 没有能处理的应用：留在网页登录页。
                    }
                    return true
                }
            }
            webChromeClient = object : WebChromeClient() {
                // 弹窗在同一 WebView 里打开（共用 Cookie 会话），
                // 登录完成后的跳转自然回到同一页。
                override fun onCreateWindow(
                    view: WebView?,
                    isDialog: Boolean,
                    isUserGesture: Boolean,
                    resultMsg: Message?,
                ): Boolean {
                    val transport = resultMsg?.obj
                        as? WebView.WebViewTransport ?: return false
                    transport.webView = webView
                    resultMsg.sendToTarget()
                    return true
                }
            }
        }
        webView = wv
        root.addView(wv)
        setContentView(root)
        wv.loadUrl(url)
    }

    // 多步登录（验证码/二次验证）时返回键先退网页历史，
    // 不直接退出登录页丢掉已填进度。
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        val wv = webView
        if (wv != null && wv.canGoBack()) {
            wv.goBack()
        } else {
            @Suppress("DEPRECATION")
            super.onBackPressed()
        }
    }

    override fun onPause() {
        // 切后台/被杀前把登录 Cookie 落盘。
        CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun onDestroy() {
        CookieManager.getInstance().flush()
        webView?.destroy()
        webView = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_UA = "userAgent"
    }
}
