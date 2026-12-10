package com.kuaapi.sms.forwarder

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.widget.*
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal data class HomeState(
    val account: String? = null,
    val enabled: Boolean = false,
    val smsAllowed: Boolean = false,
    val batteryExempt: Boolean = false,
    val queued: Int = 0,
    val blocked: Int = 0,
    val sent: Long = 0,
    val receivedAt: Long = 0,
    val uploadedAt: Long = 0,
    val authError: Boolean = false,
    val storageError: Boolean = false,
    val error: String = "",
    val notice: String = "",
    val endpoint: String = ServerEndpoint.DEFAULT
) {
    val headline: String get() = when {
        authError -> "需要重新配对"
        !enabled -> "转发已关闭"
        !smsAllowed -> "等待短信授权"
        else -> "转发已开启"
    }
    val summary: String get() = when {
        authError -> "当前连接已失效，请重新连接这台手机。"
        !enabled -> "打开开关，开始同步此后收到的新短信。"
        !smsAllowed -> "允许接收短信后，才能自动转发。"
        else -> "新收到的 SMS 将自动同步到你的收件箱。"
    }
}

internal class PairingDraft(
    var code: String = "", var consent: Boolean = false, var endpoint: String = ServerEndpoint.DEFAULT,
    var manualExpanded: Boolean = false
) {
    fun fillFromScan(payload: PairingPayload.Decoded) {
        code = payload.code
        payload.endpoint?.let { endpoint = it }
        consent = false
        // Legacy QR codes have no server address, so it must be checked manually.
        manualExpanded = payload.endpoint == null
    }
}
internal data class ScreenActions(
    val pair: (String) -> Unit,
    val toggle: (Boolean) -> Unit,
    val permission: () -> Unit,
    val background: () -> Unit,
    val tools: () -> Unit,
    val privacy: () -> Unit,
    val disconnect: () -> Unit,
    val reset: () -> Unit,
    val scan: () -> Unit = {}
)

/** UI only: never reads credentials, stores SMS, or performs network requests. */
internal class Screens(private val context: Context, private val actions: ScreenActions) {
    private val ink = Color.rgb(25, 37, 59)
    private val muted = Color.rgb(103, 115, 137)
    private val primary = Color.rgb(60, 83, 216)
    private val line = Color.rgb(232, 236, 243)
    private val surface = Color.rgb(245, 247, 251)
    private val green = Color.rgb(27, 118, 91)
    private fun dp(n: Int) = (context.resources.displayMetrics.density * n).toInt()
    private fun shape(color: Int, radius: Int = 20, stroke: Int? = null) = GradientDrawable().apply {
        setColor(color); cornerRadius = dp(radius).toFloat(); stroke?.let { setStroke(dp(1), it) }
    }
    private fun text(value: String, size: Float = 15f, color: Int = ink, bold: Boolean = false) = TextView(context).apply {
        this.text = value; textSize = size; setTextColor(color); includeFontPadding = false
        setLineSpacing(dp(4).toFloat(), 1f)
        if (bold) setTypeface(null, Typeface.BOLD)
    }
    private fun column() = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
    private fun space(parent: LinearLayout, height: Int) { parent.addView(View(context), LinearLayout.LayoutParams(1, dp(height))) }
    private fun card(parent: LinearLayout): LinearLayout = column().apply {
        setPadding(dp(20), dp(22), dp(20), dp(22)); background = shape(Color.WHITE)
        parent.addView(this, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(16) })
    }
    private fun button(parent: LinearLayout, label: String, filled: Boolean = false, enabled: Boolean = true, action: () -> Unit): Button = Button(context).apply {
        text = label; textSize = 15f; isAllCaps = false; minHeight = dp(52); minimumHeight = dp(52)
        setPadding(dp(16), dp(12), dp(16), dp(12)); stateListAnimator = null
        setTextColor(if (filled) Color.WHITE else primary)
        background = RippleDrawable(ColorStateList.valueOf(0x223C53D8), shape(if (filled) primary else surface, 14), null)
        isEnabled = enabled; alpha = if (enabled) 1f else .6f
        parent.addView(this, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(14) })
        setOnClickListener { action() }
    }
    private fun link(parent: LinearLayout, label: String, action: () -> Unit) = button(parent, label, action = action)
    private fun header(root: LinearLayout) {
        val row = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL }
        row.addView(ImageView(context).apply { setImageResource(R.drawable.ic_app); importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }, LinearLayout.LayoutParams(dp(32), dp(32)))
        row.addView(text("private-sms-client", 23f, bold = true), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(10) })
        root.addView(row); space(root, 26)
    }
    fun render(state: HomeState, draft: PairingDraft, busy: String?): LinearLayout {
        val root = column().apply { setPadding(dp(22), dp(24), dp(22), dp(24)) }
        header(root)
        if (state.storageError) {
            root.addView(text("本地数据暂不可用", 26f, bold = true)); space(root, 12)
            root.addView(text("请先重启手机。如果仍无法恢复，可以清除本机数据并重新配对。", color = muted))
            button(root, "清除本地数据", enabled = busy == null, action = actions.reset)
        } else if (state.account == null) {
            pairing(root, draft, busy)
        } else {
            home(root, state, busy)
        }
        if (busy != null) {
            val row = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL; setPadding(0, dp(18), 0, 0) }
            row.addView(ProgressBar(context), LinearLayout.LayoutParams(dp(20), dp(20)))
            row.addView(text(busy, 14f, muted), LinearLayout.LayoutParams(-1, -2).apply { marginStart = dp(10) })
            root.addView(row)
        }
        space(root, 20)
        val footer = text("private-sms-client  ${BuildConfig.VERSION_NAME}  ·  隐私与帮助", 12f, muted).apply {
            gravity = Gravity.CENTER; minHeight = dp(48); setOnClickListener { actions.privacy() }
            isFocusable = true; contentDescription = "版本 ${BuildConfig.VERSION_NAME}，查看隐私与帮助"
        }
        root.addView(footer)
        return root
    }
    private fun pairing(root: LinearLayout, draft: PairingDraft, busy: String?) {
        root.addView(text("扫码连接你的收件箱", 28f, bold = true)); space(root, 10)
        root.addView(text("先在接收端连接账户，再打开“设置 → 发送端设备与配对”生成二维码。", color = muted))
        val card = card(root)
        button(card, "扫描接收端配对二维码", filled = true, enabled = busy == null, action = actions.scan).tag = "scan_pairing"
        space(card, 12)
        card.addView(text("新版二维码会填入服务地址和配对码。扫描只填表，确认前不会连接服务器。", 13f, muted))
        val summary = text("", 14f, ink)
        space(card, 16); card.addView(summary)
        val manual = column()
        val manualToggle = button(card, if (draft.manualExpanded) "收起手动输入" else "手动输入或修改", enabled = busy == null, action = {}).apply { tag = "manual_pairing" }
        manualToggle.setOnClickListener {
            draft.manualExpanded = !draft.manualExpanded
            manual.visibility = if (draft.manualExpanded) View.VISIBLE else View.GONE
            manualToggle.text = if (draft.manualExpanded) "收起手动输入" else "手动输入或修改"
        }
        card.addView(manual)
        manual.visibility = if (draft.manualExpanded) View.VISIBLE else View.GONE
        space(manual, 14)
        manual.addView(text("服务器地址", 13f, muted))
        val server = EditText(context).apply {
            tag = "server_endpoint"
            contentDescription = "服务器地址"; hint = "https://sms.example.com"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            isSingleLine = true; textSize = 14f; setText(draft.endpoint); isEnabled = busy == null
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
        manual.addView(server, LinearLayout.LayoutParams(-1, -2))
        manual.addView(text("与接收端使用同一个服务地址。旧版二维码不含地址，需要在此核对。", 12f, muted))
        space(manual, 18)
        val input = EditText(context).apply {
            id = R.id.pairing_code
            hint = "XXXX-XXXX-XXXX-XXXX"; textSize = 17f; typeface = Typeface.MONOSPACE
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            isSingleLine = true; setSelectAllOnFocus(false)
            setPadding(dp(12), dp(14), dp(12), dp(14)); background = shape(surface, 12, line)
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
            contentDescription = "配对码"; setText(draft.code); setSelection(text.length); isEnabled = busy == null
        }
        manual.addView(input, LinearLayout.LayoutParams(-1, -2)); space(manual, 8)
        manual.addView(text("16 位字符，横线和空格可以省略。不要填接收端的读取令牌。", 12f, muted))
        val confirmation = column()
        card.addView(confirmation); space(confirmation, 20)
        val uploadNotice = text("", 13f, muted)
        confirmation.addView(uploadNotice)
        val consent = CheckBox(context).apply {
            id = R.id.pairing_consent; text = "我确认服务地址，并同意短信上传"; textSize = 13f; setTextColor(ink)
            minHeight = dp(48); isChecked = draft.consent; isEnabled = busy == null
            setOnCheckedChangeListener { _, checked -> draft.consent = checked; error = null }
        }
        confirmation.addView(consent)
        fun updateSummary() {
            summary.text = if (draft.code.isBlank()) "还没有配对信息，请先扫码或展开手动输入。" else
                "确认连接\n${draft.endpoint}\n配对码：${MessageIdentity.normalizeCode(draft.code).chunked(4).joinToString("-")}"
            uploadNotice.text = "开启转发后，所有 SIM 卡的新 SMS（可能含验证码）会上传到 ${draft.endpoint}，供已配对的接收端查看。服务器运营者可解密短信；当前不是端到端加密。"
            confirmation.visibility = if (draft.code.isBlank()) View.GONE else View.VISIBLE
        }
        fun expandManual() {
            draft.manualExpanded = true; manual.visibility = View.VISIBLE; manualToggle.text = "收起手动输入"
        }
        input.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                draft.code = s.toString(); input.error = null
                consent.isChecked = false; draft.consent = false
                updateSummary()
            }
            override fun afterTextChanged(s: Editable?) = Unit
        })
        server.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                draft.endpoint = s.toString(); server.error = null
                consent.isChecked = false; draft.consent = false
                updateSummary()
            }
            override fun afterTextChanged(s: Editable?) = Unit
        })
        button(confirmation, if (busy == null) "确认并配对这台手机" else "正在连接…", filled = true, enabled = busy == null) {
            val normalized = MessageIdentity.normalizeCode(input.text.toString())
            when {
                runCatching { ServerEndpoint.normalize(draft.endpoint) }.isFailure -> { expandManual(); server.error = "请输入 HTTPS 服务地址，不含路径、参数或密码"; server.requestFocus() }
                !MessageIdentity.validCode(normalized) -> { expandManual(); input.error = "请输入完整的 16 位配对码（字母或数字 2–7）"; input.requestFocus() }
                !consent.isChecked -> { consent.error = "请先确认服务地址并同意短信上传"; consent.requestFocus() }
                else -> actions.pair(normalized)
            }
        }.id = R.id.pairing_submit
        updateSummary()
        space(root, 18)
        root.addView(text("配对成功后：允许短信权限 → 手动开启转发 → 设置后台运行。\n不需要开启本机通知权限；不读取历史短信，也不发送运营商短信。", 13f, muted))
        link(root, "如何获取配对码？") { actions.tools() }
    }
    private fun home(root: LinearLayout, state: HomeState, busy: String?) {
        root.addView(text("你的短信，在这里连接。", 15f, muted))
        space(root, 8)
        root.addView(text("服务器：${state.endpoint}", 12f, muted))
        val hero = card(root)
        val row = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL }
        val info = column()
        info.addView(text("短信转发", 21f, bold = true)); space(info, 8)
        val statusColor = if (state.authError || (state.enabled && !state.smsAllowed)) Color.rgb(156, 85, 20) else if (state.enabled) green else muted
        info.addView(text(state.headline, 13f, statusColor))
        row.addView(info, LinearLayout.LayoutParams(0, -2, 1f))
        row.addView(Switch(context).apply {
            id = R.id.forwarding_switch; contentDescription = "短信转发"
            isChecked = state.enabled; isEnabled = busy == null
            minHeight = dp(48); minWidth = dp(56)
            thumbTintList = ColorStateList(arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf(android.R.attr.state_checked), intArrayOf()), intArrayOf(Color.LTGRAY, primary, Color.rgb(154, 165, 184)))
            trackTintList = ColorStateList(arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()), intArrayOf(Color.rgb(203, 210, 249), line))
            jumpDrawablesToCurrentState()
            setOnCheckedChangeListener { _, checked -> if (checked != state.enabled) actions.toggle(checked) }
        })
        hero.addView(row); space(hero, 20)
        hero.addView(text(state.summary, 14f, muted))
        space(hero, 14)
        hero.addView(text("1. 短信权限：${if (state.smsAllowed) "已允许" else "尚未允许"}\n2. 转发开关：${if (state.enabled) "已开启" else "尚未开启"}\n3. 后台运行：${if (state.batteryExempt) "已获电池优化豁免，仍需核对厂商设置" else "需要检查省电与后台限制"}", 13f, muted))
        when {
            !state.smsAllowed -> button(hero, "第 1 步：允许接收短信", filled = true, enabled = busy == null, action = actions.permission)
            !state.enabled && !state.authError -> button(hero, "第 2 步：开启短信转发", filled = true, enabled = busy == null) { actions.toggle(true) }
            !state.batteryExempt -> button(hero, "第 3 步：设置后台运行", enabled = busy == null, action = actions.background)
        }
        space(hero, 10)
        hero.addView(text("本机不需要通知权限。接收提醒需在接收端允许通知。", 12f, muted))
        val stats = card(root)
        stats.addView(text("同步概况", 17f, bold = true)); space(stats, 20)
        val numbers = LinearLayout(context)
        fun metric(number: String, label: String, color: Int = ink) {
            val item = column(); item.addView(text(number, 28f, color, true)); space(item, 6); item.addView(text(label, 12f, muted))
            numbers.addView(item, LinearLayout.LayoutParams(0, -2, 1f))
        }
        metric((state.queued - state.blocked).toString(), "待发送")
        metric(state.sent.toString(), "已上传")
        metric(state.blocked.toString(), "需处理", if (state.blocked > 0) Color.rgb(156, 85, 20) else ink)
        stats.addView(numbers); space(stats, 20)
        stats.addView(View(context).apply { setBackgroundColor(line) }, LinearLayout.LayoutParams(-1, dp(1)))
        space(stats, 16)
        stats.addView(text("最近收到     ${time(state.receivedAt)}", 13f, muted)); space(stats, 10)
        stats.addView(text("最近上传     ${time(state.uploadedAt)}", 13f, muted)); space(stats, 14)
        stats.addView(text("上传成功表示服务器已接收，接收端提醒需另行确认。", 12f, muted))
        if (state.error.isNotBlank() || state.notice.isNotBlank()) {
            val issue = card(root); issue.addView(text("需要留意", 16f, bold = true)); space(issue, 10)
            issue.addView(text(listOf(state.error, state.notice).filter { it.isNotBlank() }.joinToString("\n\n"), 14f, muted))
        }
        val settings = card(root)
        settings.addView(text("设备与连接", 17f, bold = true)); space(settings, 8)
        settings.addView(text("已连接 · ${state.account?.ifBlank { "我的收件箱" }}", 13f, green))
        button(settings, "后台运行设置", enabled = busy == null, action = actions.background)
        button(settings, "连接检查与测试", enabled = busy == null, action = actions.tools)
        space(settings, 12)
        settings.addView(text(if (state.batteryExempt) "已获系统电池优化豁免，仍需留意厂商后台限制。" else "建议允许后台运行，让锁屏时的转发更稳定。", 12f, muted))
        button(root, "解除配对", enabled = busy == null, action = actions.disconnect)
    }
    private fun time(value: Long): String = if (value == 0L) "暂无记录" else SimpleDateFormat("MM-dd HH:mm:ss", Locale.getDefault()).format(Date(value))
}
