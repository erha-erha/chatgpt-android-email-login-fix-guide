#!/usr/bin/env bash
set -euo pipefail

echo "=== 1. 检查 ADB 设备连接 ==="
adb devices -l
if ! adb devices | awk 'NR>1 && $2=="device" {found=1} END {exit !found}'; then
  echo "未检测到已授权的 ADB 设备，请先开启 USB 调试并在手机端允许授权。"
  exit 1
fi

echo ""
echo "=== 2. 检查手机基础信息与 Google 账号数量 ==="
MODEL=$(adb shell getprop ro.product.model | tr -d '\r')
REL=$(adb shell getprop ro.build.version.release | tr -d '\r')
SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
GOOGLE_CNT=$(adb shell "dumpsys account | grep -oE 'type=com\.google' | wc -l" | tr -d '\r ')
CRED_FLAG=$(adb shell "cmd device_config get credential_manager enable_credential_manager" | tr -d '\r')

echo "设备型号: ${MODEL} | Android ${REL} (API ${SDK})"
echo "已登录 Google 账号数量: ${GOOGLE_CNT}"
echo "enable_credential_manager 当前值: ${CRED_FLAG}"
if [ "${GOOGLE_CNT:-0}" -ge 5 ]; then
  echo "[高风险] Google 账号数量 >= 5，极易触发 Android CredentialManager 500KB Binder 溢出 Bug！"
fi

echo ""
echo "=== 3. 检查 events 日志中的 CredentialSelectorActivity 崩溃特征 ==="
HITS=$(adb shell "logcat -b events -d -v time" | grep -E "CredentialSelectorActivity|am_wtf.*credentialmanager|error during init|2nd-crash" | tail -n 30 || true)
if [ -n "$HITS" ]; then
  echo "$HITS"
  echo ""
  echo "[确诊] 检测到 CredentialSelectorActivity 启动异常/被杀日志，命中本指南所述同款死锁 Bug！"
else
  echo "当前 events 缓冲中未发现记录。请先在手机 ChatGPT 中点进「登录 -> 登录或注册」看到灰色转圈后，再重新运行本脚本。"
fi

echo ""
echo "=== 4. 检查当前任务栈中是否残留幽灵 CredentialSelectorActivity ==="
adb shell "dumpsys activity activities | grep -E 'CredentialSelectorActivity|launchFailed|com\.openai\.chatgpt/\.MainActivity' | head -n 12" || true
