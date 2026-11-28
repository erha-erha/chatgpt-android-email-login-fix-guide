<#
.SYNOPSIS
  诊断 Android ChatGPT 邮箱登录「继续」按钮一直灰色转圈是否为 CredentialManager 500KB Binder 溢出死锁。
#>

$ErrorActionPreference = "Continue"

Write-Host "=== 1. 检查 ADB 设备连接 ===" -ForegroundColor Cyan
$devices = adb devices -l
$devices
if ($devices -notmatch '\sdevice\s') {
  Write-Host "未检测到已授权的 ADB 设备，请先开启 USB 调试并在手机端允许授权。" -ForegroundColor Red
  exit 1
}

Write-Host "`n=== 2. 检查手机基础信息与 Google 账号数量 ===" -ForegroundColor Cyan
$model = (adb shell getprop ro.product.model).Trim()
$rel = (adb shell getprop ro.build.version.release).Trim()
$sdk = (adb shell getprop ro.build.version.sdk).Trim()
$googleCount = (adb shell "dumpsys account | grep -oE 'type=com\.google' | wc -l").Trim()
$credFlag = (adb shell "cmd device_config get credential_manager enable_credential_manager").Trim()
Write-Host "设备型号: $model | Android $rel (API $sdk)"
Write-Host "已登录 Google 账号数量: $googleCount"
Write-Host "enable_credential_manager 当前值: $credFlag"
if ([int]$googleCount -ge 5) {
  Write-Host "[高风险] Google 账号数量 >= 5，极易触发 Android CredentialManager 500KB Binder 溢出 Bug！" -ForegroundColor Yellow
}

Write-Host "`n=== 3. 检查历史 events 日志中的 CredentialSelectorActivity 崩溃特征 ===" -ForegroundColor Cyan
$hits = adb shell "logcat -b events -d -v time" | Select-String -Pattern 'CredentialSelectorActivity|am_wtf.*credentialmanager|error during init|2nd-crash' | Select-Object -Last 30
if ($hits) {
  $hits
  Write-Host "`n[确诊] 检测到 CredentialSelectorActivity 启动异常/被杀日志，命中本指南所述同款死锁 Bug！" -ForegroundColor Green
} else {
  Write-Host "当前 events 缓冲中未发现记录。请保持手机连接，在 ChatGPT 中点击「登录 -> 登录或注册」看到灰色转圈后，重新运行本脚本。" -ForegroundColor Yellow
}

Write-Host "`n=== 4. 检查当前前台任务栈中是否残留无窗口幽灵 Activity ===" -ForegroundColor Cyan
adb shell "dumpsys activity activities | grep -E 'CredentialSelectorActivity|launchFailed|com\.openai\.chatgpt/\.MainActivity' | head -n 12"
