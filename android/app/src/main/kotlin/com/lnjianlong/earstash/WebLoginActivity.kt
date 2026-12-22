package com.lnjianlong.earstash

import android.annotation.SuppressLint
import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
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
            text = if (url.contains("youtube.com"))
                    "在 YouTube 官方页面登录后，点右侧「登录完成」"
                else "在官方页面登录后，点右侧「登录完成」"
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
            // Google 登录跨 accounts.google.com/youtube.com
            // 域写 Cookie，必须放行第三方 Cookie，否则登录态
            // 落不了盘、隐藏解析桥带不上会话。
            CookieManager.getInstance().setAcceptCookie(true)
            CookieManager.getInstance()
                .setAcceptThirdPartyCookies(this, true)
            if (!userAgent.isNullOrEmpty()) settings.userAgentString = userAgent
            webViewClient = WebViewClient()
            webChromeClient = WebChromeClient()
        }
        webView = wv
        root.addView(wv)
        setContentView(root)
        wv.loadUrl(url)
    }

    override fun onDestroy() {
        webView?.destroy()
        webView = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_UA = "userAgent"
    }
}
