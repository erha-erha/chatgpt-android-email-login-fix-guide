#!/usr/bin/env bash
set -euo pipefail

echo "=== 清除本地锁定覆写并恢复 enable_credential_manager=true ==="
adb shell "cmd device_config clear_override credential_manager enable_credential_manager"
adb shell "cmd device_config put credential_manager enable_credential_manager true"

echo "=== 核验恢复结果 ==="
echo -n "当前值: "
adb shell "cmd device_config get credential_manager enable_credential_manager"
echo "当前本地覆写列表（应为空）:"
adb shell "cmd device_config list_local_overrides"

echo ""
echo "已无损恢复配置！下次手机重启后，系统级 CredentialManager / Passkey 弹窗将自动恢复，已登录的 ChatGPT 不受影响。"
