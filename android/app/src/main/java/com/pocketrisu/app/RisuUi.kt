package com.pocketrisu.app

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

@Composable
internal fun RisuTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val dark = isSystemInDarkTheme()
    val scheme = when {
        Build.VERSION.SDK_INT >= 31 -> if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> darkColorScheme(primary = Color(0xFF73D9B5), onPrimary = Color(0xFF00382D),
            primaryContainer = Color(0xFF135140), onPrimaryContainer = Color(0xFFABF4D4))
        else -> lightColorScheme(primary = Color(0xFF006951), primaryContainer = Color(0xFFA9F4D5),
            onPrimaryContainer = Color(0xFF002118))
    }
    MaterialTheme(colorScheme = scheme) {
        Surface(Modifier.fillMaxSize(), color = scheme.surfaceContainerLow) { content() }
    }
}

@Composable
internal fun PhaseDots() {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        listOf(0xFF60A5FA, 0xFFDB2777, 0xFF34D399, 0xFF8B5CF6).forEach {
            Box(Modifier.size(10.dp).background(Color(it), CircleShape))
        }
    }
}

@Composable
internal fun ServerField(value: String, onValue: (String) -> Unit, submit: () -> Unit) {
    OutlinedTextField(
        value, onValue, Modifier.fillMaxWidth(), label = { Text("서버 주소") },
        placeholder = { Text("https://risu.example.com") }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { submit() }), shape = RoundedCornerShape(18.dp),
    )
}

@Composable
internal fun ConnectScreen(error: String?, settings: () -> Unit, connect: (String) -> Unit) {
    var address by rememberSaveable { mutableStateOf("") }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(22.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Column(Modifier.widthIn(max = 480.dp).fillMaxWidth().padding(vertical = 30.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp)) {
            PhaseDots()
            Text(if (error == null) "RisuLive 시작하기" else "연결할 수 없어요",
                style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
            Text(error ?: "내 PocketRisu 서버에 연결하거나 원본 RisuAI로 시작하세요.",
                style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Surface(shape = RoundedCornerShape(28.dp), color = MaterialTheme.colorScheme.surface) {
                Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    if (error == null) ServerField(address, { address = it }) { connect(address) }
                    Button({ connect(address) }, Modifier.fillMaxWidth().heightIn(min = 54.dp)) {
                        Text(if (error == null) "내 서버에 연결" else "다시 시도")
                    }
                    if (error == null) {
                        FilledTonalButton({ connect("https://risuai.xyz") }, Modifier.fillMaxWidth().heightIn(min = 54.dp)) {
                            Text("risuai.xyz 바로 연결")
                        }
                        Text("내부망에서는 http://192.168.0.10:6001처럼 포트까지 입력하세요.",
                            color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
            TextButton(settings, Modifier.align(Alignment.CenterHorizontally)) {
                Icon(Icons.Default.Settings, null, Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text("RisuLive 설정")
            }
        }
    }
}

@Composable
internal fun OptionGroup(title: String, content: @Composable ColumnScope.() -> Unit) {
    Text(title, Modifier.padding(start = 14.dp, top = 22.dp, bottom = 8.dp),
        style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surface) {
        Column(Modifier.padding(vertical = 4.dp), content = content)
    }
}

@Composable
internal fun OptionRow(icon: ImageVector, label: String, note: String = "", value: Boolean? = null,
                       enabled: Boolean = true, action: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val modifier = if (value == null) Modifier else Modifier.toggleable(
        value, enabled = enabled, role = Role.Switch, onValueChange = { action() })
    val row: @Composable () -> Unit = {
        Row(modifier.fillMaxWidth().heightIn(min = 62.dp).padding(horizontal = 18.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            val alpha = if (enabled) 1f else 0.42f
            Icon(icon, null, Modifier.size(22.dp), tint = colors.primary.copy(alpha = alpha))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(label, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium,
                    color = colors.onSurface.copy(alpha = alpha))
                if (note.isNotBlank()) Text(note, style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant.copy(alpha = alpha))
            }
            if (value != null) Switch(checked = value, onCheckedChange = null, enabled = enabled)
            else Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = colors.onSurfaceVariant)
        }
    }
    if (value == null) Surface(onClick = action, enabled = enabled, content = row) else row()
}

@Composable
internal fun NotificationSample(options: NotificationOptions) {
    var done by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Column(Modifier.padding(horizontal = 14.dp, vertical = 12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("알림 미리보기", Modifier.weight(1f), style = MaterialTheme.typography.labelLarge)
            TextButton(onClick = { done = !done }) { Text(if (done) "생성 중 보기" else "완료 보기") }
        }
        Surface(shape = RoundedCornerShape(20.dp), color = colors.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text("RisuLive", style = MaterialTheme.typography.labelMedium, color = colors.primary)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        val label = if (done) "응답 완료" else "응답 생성 중"
                        Text(if (options.statusOnly) label else "여울 · $label", style = MaterialTheme.typography.titleMedium)
                        if (options.allowPreview) Text("“여기서부터는 내가 길을 알려 줄게.”", style = MaterialTheme.typography.bodySmall)
                    }
                    if (options.allowAvatar) Text("🦊", Modifier.size(44.dp).background(colors.primaryContainer, CircleShape)
                        .padding(top = 6.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.titleLarge)
                }
                if (!done && !options.statusOnly) LinearProgressIndicator(progress = { 0.75f }, modifier = Modifier.fillMaxWidth())
                if (!options.statusOnly) Text(if (done) "1:32 · 1,840자 · 평균 20자/초" else "1:12 · 1,440자 · 20자/초",
                    style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
            }
        }
    }
}
