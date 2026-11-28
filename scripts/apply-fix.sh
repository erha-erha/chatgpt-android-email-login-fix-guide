#!/usr/bin/env bash
set -euo pipefail

echo "=== 写入本地锁定覆写：禁用开机级 CredentialManagerService ==="
adb shell "cmd device_config override credential_manager enable_credential_manager false"

echo "=== 核验覆写结果 ==="
adb shell "cmd device_config list_local_overrides"

echo ""
echo "配置已写入！必须重启一次手机才能生效。"
read -r -p "是否现在立即执行 adb reboot 重启手机？[y/N] " ans
if [[ "${ans:-N}" =~ ^[Yy]$ ]]; then
  adb reboot
  echo "已发送重启指令。开机后直接打开 ChatGPT 进行邮箱登录即可；登录成功后运行 ./scripts/restore.sh 恢复默认。"
else
  echo "未自动重启，请稍后手动重启手机使配置生效。"
fi
