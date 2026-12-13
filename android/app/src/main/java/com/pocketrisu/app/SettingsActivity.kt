package com.pocketrisu.app

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat

/** 설정: server address, strong keep-alive, app lock, notifications, battery, and updates. */
class SettingsActivity : ComponentActivity() {
    companion object {
        private const val STATE_UNLOCKED = "settings_unlocked"
    }

    private lateinit var rootFrame: FrameLayout
    private var server by mutableStateOf("")
    private var strong by mutableStateOf(true)
    private var options by mutableStateOf(NotificationOptions(false, true, true))
    private var lockEnabled by mutableStateOf(false)
    private var biometric by mutableStateOf(false)
    private var hideOnLock by mutableStateOf(false)
    private var notifyStatus by mutableStateOf("")
    private var promoteStatus by mutableStateOf("")
    private var batteryStatus by mutableStateOf("")
    private var updateStatus by mutableStateOf("v${BuildConfig.VERSION_NAME}")
    private var activePinOverlay: PinLockView? = null
    private var settingsUnlocked = false

    private fun changeOption(key: String, value: Boolean) {
        AppSettings.prefs(this).edit().putBoolean(key, value).apply()
        options = NotificationOptions.load(this)
        GenerationTracker.refreshOptions()
    }

    @Composable
    private fun SettingsScreen() {
        val ctx = this
        val colors = MaterialTheme.colorScheme
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.widthIn(max = 600.dp).fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                IconButton({ finish() }) { Icon(Icons.Default.Close, "닫기") }
                Text("RisuLive 설정", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                Button({ save() }) { Text("저장") }
            }
            Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, bottom = 32.dp)) {
                OptionGroup("서버") {
                    Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                        ServerField(server, { server = it }) { save() }
                        TextButton({ server = "https://risuai.xyz" }) { Text("risuai.xyz 주소 입력") }
                        Text("서버 주소와 강력 유지 모드는 저장할 때 적용됩니다.", style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant)
                    }
                }
                OptionGroup("생성 알림") {
                    OptionRow(Icons.Default.Lock, "생성 상태만 표시",
                        if (hideOnLock) "앱 잠금 보호가 켜져 있어요" else "이름, 이미지, 본문, 시간과 통계를 숨겨요",
                        options.statusOnly, !hideOnLock) { changeOption(NotificationOptions.STATUS, !options.statusOnly) }
                    OptionRow(Icons.Default.AccountCircle, "캐릭터 아바타", value = options.avatar, enabled = !options.statusOnly) {
                        changeOption(NotificationOptions.AVATAR, !options.avatar)
                    }
                    OptionRow(Icons.Default.MailOutline, "응답 미리보기", value = options.preview, enabled = !options.statusOnly) {
                        changeOption(NotificationOptions.PREVIEW, !options.preview)
                    }
                    NotificationSample(options)
                }
                OptionGroup("백그라운드") {
                    OptionRow(Icons.Default.PlayArrow, "강력 유지 모드",
                        "생성 중에만 다른 앱의 음악과 함께 무음에 가까운 웹 오디오를 재생해요. 음악이 끊기면 꺼도 백그라운드 서비스는 유지돼요.", strong) { strong = !strong }
                    OptionRow(Icons.Default.Settings, "배터리 최적화 제외", batteryStatus) { askBatteryExemption() }
                }
                OptionGroup("앱 잠금") {
                    OptionRow(Icons.Default.Lock, "PIN으로 잠금", "앱으로 돌아올 때 4자리 PIN을 확인해요", lockEnabled) {
                        if (lockEnabled) beginPinVerifyToDisable() else beginPinSetup(false)
                    }
                    if (lockEnabled) {
                        if (AppLock.canUseBiometric(ctx)) OptionRow(Icons.Default.Face, "생체인식 사용", value = biometric) {
                            AppLock.setBiometricEnabled(ctx, !biometric)
                            refreshLockUi()
                        }
                        OptionRow(Icons.Default.Notifications, "앱 잠금 시 알림 보호", "잠금을 사용하면 생성 상태만 표시해요", hideOnLock) {
                            AppLock.setHideNotificationPreview(ctx, !hideOnLock)
                            refreshLockUi()
                        }
                        OptionRow(Icons.Default.Edit, "PIN 변경") { beginPinVerifyToChange() }
                    }
                }
                OptionGroup("시스템 설정") {
                    val notifications = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    OptionRow(Icons.Default.Notifications, "알림 권한", notifyStatus) { startActivity(notifications) }
                    if (Build.VERSION.SDK_INT >= 36) OptionRow(Icons.Default.Star, "실시간 알림과 Now Bar", promoteStatus) {
                        openOr(Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName), notifications)
                    }
                }
                OptionGroup("앱 정보") {
                    OptionRow(Icons.Default.Refresh, "업데이트 확인", updateStatus) {
                        UpdateChecker.checkManually(ctx) { updateStatus = it }
                    }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        AppLock.applySecureFlag(this)
        server = savedInstanceState?.getString("server") ?: AppSettings.rawServer(this)
        strong = savedInstanceState?.getBoolean("strong") ?: AppSettings.load(this).strongKeepAlive
        options = NotificationOptions.load(this)
        refreshLockUi()
        rootFrame = FrameLayout(this).apply {
            addView(ComposeView(context).apply { setContent { RisuTheme { SettingsScreen() } } })
        }
        ViewCompat.setOnApplyWindowInsetsListener(rootFrame) { v, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime()
            )
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsetsCompat.CONSUMED
        }
        setContentView(rootFrame)

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (activePinOverlay != null) {
                    if (!settingsUnlocked && AppLock.isEnabled(this@SettingsActivity)) {
                        finish()
                    } else {
                        dismissPinOverlay()
                        refreshLockUi()
                    }
                    return
                }
                isEnabled = false
                onBackPressedDispatcher.onBackPressed()
            }
        })

        // Consume the pass even when the lock is off, so it can't linger for a later launch.
        // savedInstanceState comes from the system, not from the launching app, so it is
        // safe to trust: it keeps the screen unlocked across rotation and theme changes.
        val passed = AppLock.consumeInternalPass()
        settingsUnlocked = !AppLock.isEnabled(this) || passed ||
            savedInstanceState?.getBoolean(STATE_UNLOCKED, false) == true
        if (!settingsUnlocked) {
            showSettingsEntryLock()
        }
    }

    override fun onResume() {
        super.onResume()
        UpdateChecker.resumePendingInstallIfPermitted(this)
        AppLock.applySecureFlag(this)
        val notifications = NotificationManagerCompat.from(this).areNotificationsEnabled()
        notifyStatus = if (notifications) "알림: 켜짐" else "알림: 꺼짐 — 진행 상황과 완료 알림이 보이지 않습니다."

        promoteStatus = if (Build.VERSION.SDK_INT >= 36) {
            val nm = getSystemService(NotificationManager::class.java)
            val allowed = nm.canPostPromotedNotifications()
            val promotable = GenerationTracker.hasPromotableCharacteristics()
            when {
                allowed && promotable == true -> "실시간 알림: 허용됨 (Live Update 규격 통과)"
                allowed && promotable == false -> "실시간 알림: 허용됨 (알림 규격 미충족 — 채널/스타일 확인 필요)"
                allowed -> "실시간 알림: 허용됨"
                else -> "실시간 알림: 꺼짐 — 아래에서 켜 주세요."
            }
        } else {
            "실시간 알림: Android 16부터 지원합니다. 이 기기에서는 일반 진행 알림으로 보입니다."
        }

        val pm = getSystemService(PowerManager::class.java)
        batteryStatus = if (pm.isIgnoringBatteryOptimizations(packageName)) "배터리 최적화: 제외됨" else "배터리 최적화: 적용 중"
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(STATE_UNLOCKED, settingsUnlocked)
        outState.putString("server", server)
        outState.putBoolean("strong", strong)
    }

    override fun onStop() {
        activePinOverlay?.cancelBiometric()
        super.onStop()
    }

    private fun showSettingsEntryLock() {
        val overlay = PinLockView(
            activity = this,
            mode = PinLockView.Mode.UNLOCK,
            titleText = "설정 잠금 해제",
            subtitleText = "설정을 열려면 PIN 4자리를 입력하세요.",
            allowBiometric = AppLock.isBiometricEnabled(this),
            allowCancel = true,
            onUnlocked = {
                settingsUnlocked = true
                dismissPinOverlay()
            },
            onCancel = { finish() },
        )
        showPinOverlay(overlay)
        overlay.triggerBiometricIfAllowed()
    }

    private fun beginPinSetup(isChange: Boolean) {
        val overlay = PinLockView(
            activity = this,
            mode = PinLockView.Mode.SETUP,
            titleText = if (isChange) "새 PIN 설정" else "앱 잠금 PIN 설정",
            subtitleText = "잠금 해제에 사용할 4자리 숫자를 입력하세요.",
            allowCancel = true,
            onPinCreated = { pin ->
                dismissPinOverlay()
                if (isChange) {
                    AppLock.updatePin(this, pin)
                    Toast.makeText(this, "PIN 번호를 변경했어요.", Toast.LENGTH_SHORT).show()
                    refreshLockUi()
                } else {
                    AppLock.enableWithPin(this, pin)
                    AppLock.applySecureFlag(this)
                    refreshLockUi()
                    askBiometricUsageIfSupported()
                }
            },
            onCancel = {
                dismissPinOverlay()
                refreshLockUi()
            },
        )
        showPinOverlay(overlay)
    }

    private fun askBiometricUsageIfSupported() {
        if (!AppLock.canUseBiometric(this)) {
            Toast.makeText(this, "앱 잠금을 켰어요.", Toast.LENGTH_SHORT).show()
            return
        }
        AlertDialog.Builder(this)
            .setTitle("생체인식도 사용할까요?")
            .setMessage("앱 잠금을 해제할 때 PIN 대신 지문이나 얼굴 인식을 함께 사용할 수 있습니다.")
            .setCancelable(false)
            .setPositiveButton("생체인식 사용") { _, _ ->
                AppLock.setBiometricEnabled(this, true)
                refreshLockUi()
                Toast.makeText(this, "PIN과 생체인식 잠금을 켰어요.", Toast.LENGTH_SHORT).show()
            }
            .setNegativeButton("PIN만 사용") { _, _ ->
                AppLock.setBiometricEnabled(this, false)
                refreshLockUi()
                Toast.makeText(this, "PIN 잠금을 켰어요.", Toast.LENGTH_SHORT).show()
            }
            .show()
    }

    private fun beginPinVerifyToDisable() {
        val overlay = PinLockView(
            activity = this,
            mode = PinLockView.Mode.UNLOCK,
            titleText = "앱 잠금 해제 확인",
            subtitleText = "잠금을 끄려면 현재 PIN을 입력하세요.",
            allowBiometric = AppLock.isBiometricEnabled(this),
            allowCancel = true,
            onUnlocked = {
                dismissPinOverlay()
                AppLock.disable(this)
                AppLock.applySecureFlag(this)
                refreshLockUi()
                Toast.makeText(this, "앱 잠금을 껐어요.", Toast.LENGTH_SHORT).show()
            },
            onCancel = {
                dismissPinOverlay()
                refreshLockUi()
            },
        )
        showPinOverlay(overlay)
        overlay.triggerBiometricIfAllowed()
    }

    private fun beginPinVerifyToChange() {
        val overlay = PinLockView(
            activity = this,
            mode = PinLockView.Mode.UNLOCK,
            titleText = "현재 PIN 확인",
            subtitleText = "PIN을 변경하려면 현재 PIN을 먼저 입력하세요.",
            allowBiometric = AppLock.isBiometricEnabled(this),
            allowCancel = true,
            onUnlocked = {
                dismissPinOverlay()
                beginPinSetup(isChange = true)
            },
            onCancel = {
                dismissPinOverlay()
            },
        )
        showPinOverlay(overlay)
        overlay.triggerBiometricIfAllowed()
    }

    private fun showPinOverlay(view: PinLockView) {
        dismissPinOverlay()
        activePinOverlay = view
        rootFrame.addView(
            view,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
    }

    private fun dismissPinOverlay() {
        activePinOverlay?.let {
            it.cancelBiometric()
            rootFrame.removeView(it)
        }
        activePinOverlay = null
    }

    private fun refreshLockUi() {
        lockEnabled = AppLock.isEnabled(this)
        biometric = AppLock.isBiometricEnabled(this)
        hideOnLock = AppLock.shouldHideNotificationPreview(this)
        val updated = NotificationOptions.load(this)
        if (options != updated) {
            options = updated
            GenerationTracker.refreshOptions()
        }
    }

    private fun save() {
        val raw = server.trim()
        if (AppSettings.parseServer(raw) == null) {
            Toast.makeText(this, "주소가 올바르지 않습니다.", Toast.LENGTH_SHORT).show()
            return
        }
        AppSettings.prefs(this).edit()
            .putString(AppSettings.KEY_SERVER, raw)
            .putBoolean(AppSettings.KEY_STRONG, strong)
            .apply()
        Toast.makeText(this, "저장했어요.", Toast.LENGTH_SHORT).show()
        // Only reachable after the settings PIN check (or with the lock off).
        AppLock.grantInternalPass()
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        finish()
    }

    @SuppressLint("BatteryLife") // sideloaded; the user asks for it here
    private fun askBatteryExemption() {
        openOr(
            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")),
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
        )
    }

    private fun openOr(first: Intent, fallback: Intent) {
        try {
            startActivity(first)
        } catch (e: Exception) {
            try { startActivity(fallback) } catch (_: Exception) {}
        }
    }

}
