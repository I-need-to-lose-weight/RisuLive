package com.pocketrisu.app

import android.app.Activity
import android.os.CancellationSignal
import android.widget.FrameLayout
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/**
 * Full-screen native 4-digit PIN pad overlay supporting:
 *  - UNLOCK: verify existing PIN (+ optional BiometricPrompt trigger)
 *  - SETUP: enter a new 4-digit PIN twice and confirm
 */
class PinLockView(
    private val activity: Activity,
    private val mode: Mode,
    private val titleText: String,
    private val subtitleText: String,
    private val allowBiometric: Boolean = false,
    private val allowCancel: Boolean = false,
    private val onUnlocked: () -> Unit = {},
    private val onPinCreated: (String) -> Unit = {},
    private val onCancel: () -> Unit = {},
) : FrameLayout(activity) {

    enum class Mode { UNLOCK, SETUP }

    private val entered = StringBuilder()
    private var firstPin: String? = null
    private var count by mutableIntStateOf(0)
    private var heading by mutableStateOf(titleText)
    private var hint by mutableStateOf(subtitleText)
    private var error by mutableStateOf("")
    private var biometricCancel: CancellationSignal? = null

    init {
        isClickable = true
        isFocusable = true
        setBackgroundColor(android.graphics.Color.BLACK)
        addView(ComposeView(activity).apply { setContent { RisuTheme { Pad() } } })
    }

    @Composable
    private fun Pad() {
        val colors = MaterialTheme.colorScheme
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            if (allowCancel) TextButton({ cancelBiometric(); onCancel() }, Modifier.align(Alignment.End)) { Text("취소") }
            Icon(Icons.Default.Lock, null, Modifier.size(38.dp), tint = colors.primary)
            Spacer(Modifier.height(16.dp))
            Text(heading, style = MaterialTheme.typography.headlineSmall)
            Text(hint, Modifier.padding(vertical = 10.dp), textAlign = TextAlign.Center, color = colors.onSurfaceVariant)
            Row(Modifier.padding(top = 14.dp).semantics { contentDescription = "4자리 중 ${count}자리 입력" },
                horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                repeat(4) {
                    Box(Modifier.size(16.dp).background(if (it < count) colors.primary else colors.outlineVariant, CircleShape))
                }
            }
            Text(error, Modifier.padding(vertical = 14.dp), color = colors.error, style = MaterialTheme.typography.bodySmall)
            for (row in listOf("123", "456", "789", "B0D")) {
                Row(Modifier.widthIn(max = 324.dp).fillMaxWidth().padding(vertical = 5.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (key in row) {
                        val m = Modifier.weight(1f).heightIn(min = 62.dp)
                        when (key) {
                            'B' -> if (allowBiometric && mode == Mode.UNLOCK) {
                                TextButton(::triggerBiometricIfAllowed, m) { Icon(Icons.Default.Face, "생체인식") }
                            } else Spacer(m)
                            'D' -> TextButton(::onBackspace, m) { Icon(Icons.Default.Clear, "한 자리 지우기") }
                            else -> FilledTonalButton({ onDigit(key) }, m) {
                                Text(key.toString(), style = MaterialTheme.typography.headlineSmall)
                            }
                        }
                    }
                }
            }
        }
    }

    fun triggerBiometricIfAllowed() {
        if (mode != Mode.UNLOCK || !allowBiometric) return
        cancelBiometric()
        biometricCancel = AppLock.promptBiometric(
            activity = activity,
            onSuccess = {
                biometricCancel = null
                onUnlocked()
            },
            onFallbackToPin = {
                biometricCancel = null
            },
        )
    }

    fun cancelBiometric() {
        try { biometricCancel?.cancel() } catch (_: Exception) {}
        biometricCancel = null
    }

    private fun onDigit(c: Char) {
        if (entered.length >= 4) return
        if (mode == Mode.UNLOCK) {
            val wait = AppLock.remainingCooldownSeconds(activity)
            if (wait > 0) {
                error = "잠시 후 다시 시도해 주세요 (${wait}초)"
                return
            }
        }
        error = ""
        entered.append(c)
        refreshDots()
        if (entered.length == 4) {
            val pin = entered.toString()
            postDelayed({ if (isAttachedToWindow && entered.toString() == pin) handleCompletePin(pin) }, 80)
        }
    }

    private fun onBackspace() {
        if (entered.length in 1..3) {
            entered.deleteCharAt(entered.length - 1)
            refreshDots()
        }
    }

    private fun handleCompletePin(pin: String) {
        when (mode) {
            Mode.UNLOCK -> {
                if (AppLock.verifyPin(activity, pin)) {
                    cancelBiometric()
                    onUnlocked()
                } else {
                    entered.clear()
                    refreshDots()
                    val wait = AppLock.remainingCooldownSeconds(activity)
                    error = if (wait > 0) {
                        "PIN을 여러 번 틀렸습니다. ${wait}초 후 다시 시도하세요."
                    } else {
                        "PIN 번호가 일치하지 않습니다."
                    }
                }
            }
            Mode.SETUP -> {
                val first = firstPin
                if (first == null) {
                    firstPin = pin
                    entered.clear()
                    refreshDots()
                    heading = "PIN 한 번 더 입력"
                    hint = "확인을 위해 같은 4자리 번호를 다시 입력하세요."
                } else if (first == pin) {
                    onPinCreated(pin)
                } else {
                    firstPin = null
                    entered.clear()
                    refreshDots()
                    heading = titleText
                    hint = subtitleText
                    error = "PIN이 서로 다릅니다. 처음부터 다시 입력하세요."
                }
            }
        }
    }

    private fun refreshDots() { count = entered.length }
}
