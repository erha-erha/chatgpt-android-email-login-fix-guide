<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

# 安卓 ChatGPT 官方客户端邮箱登录「继续」按钮一直灰色转圈——完整排查、踩坑复盘与永久修复指南

> **一句话结论（TL;DR）**：如果你在官方 Google Play 下载的安卓 ChatGPT 上使用**邮箱登录**，邮箱输入框下方的「继续」按钮永远变成**灰色转圈**、全页按钮置灰点不动，且手机里登录了 **5 个以上 Google 账号**，极大概率不是网络/代理/风控问题，而是 **Android 14–16 系统级 `CredentialManager` 的 500KB Binder 传输溢出死锁 Bug**。
>
> **不删任何 Google 账号、不 Root、不改 APK 的解决办法**：执行一行 ADB 命令锁定关闭 `enable_credential_manager` 并**重启一次手机**，进 ChatGPT 正常完成邮箱登录后，再一行命令无损恢复系统默认即可。

---

## 目录

- [1. 问题现象与实测环境](#1-问题现象与实测环境)
- [2. 快速修复（不想看排查直接抄作业）](#2-快速修复不想看排查直接抄作业)
- [3. 底层根因拆解（附实机日志与系统源码证据）](#3-底层根因拆解附实机日志与系统源码证据)
- [4. 踩过的 7 个坑（为什么这些办法都不行）](#4-踩过的-7-个坑为什么这些办法都不行)
- [5. 如何自己复现并确认是不是同款 Bug](#5-如何自己复现并确认是不是同款-bug)
- [6. 登录成功后的无损恢复与风险说明（FAQ）](#6-登录成功后的无损恢复与风险说明faq)

---

## 1. 问题现象与实测环境

### 问题现象
1. 从 Google Play 商店下载官方 ChatGPT，在首页点击右上角 **「登录」**，再点击 **「登录或注册」** 进入邮箱登录页。
2. 邮箱输入框本身可以正常输入，但下方的 **「继续」按钮永远不显示文字，一直显示灰色转圈（`ProgressBar`）**。
3. 同时页面底部的 **「不使用电子邮箱进行注册」「使用 Google 账户继续」「使用电话号码继续」全部一起被锁死置灰（`enabled="false"`）**，点任何按钮都毫无反应。
4. 切网络、换代理节点、清缓存、重装 App、更新 WebView 均无效。

![故障界面状态还原与 uiautomator 实测属性](assets/symptom-ui-state.svg)

### 实测复现环境
- **机型 / 系统**：iQOO Neo10（OriginOS 6，Android 16 / API 36），**未解锁 Bootloader、未 Root（`verifiedbootstate=green`）**
- **应用版本**：Google Play 官方 `com.openai.chatgpt` `1.2026.328`
- **关键触发条件**：手机系统里同时登录了 **10 个 Google 账号**（Android 官方 Issue Tracker 与社区反馈普遍在 **5 个以上 Google 账号**时开始触发）
- **通用性**：这不是某一家国产 ROM 的独有 Bug，**原生 Android 14/15/16、Pixel、Samsung One UI、HyperOS、OriginOS 均可能触发**（实测强制回退到 AOSP 原生凭据弹窗一样必崩）。

---

## 2. 快速修复（不想看排查直接抄作业）

> 前提：电脑已安装 `adb`，手机打开 **开发者选项 → USB 调试** 并连接电脑授权。

### 方案一：不删任何 Google 账号（推荐，实测一次成功）

1. **写入本地锁定覆写，关闭开机级 `CredentialManagerService`：**
   ```bash
   adb shell cmd device_config override credential_manager enable_credential_manager false
   ```
   > 说明：一定要用 `override` 而不是普通 `put`，`override` 可以防止 Google Play 服务云端同步（Phenotype）自动把开关改回 `true`。

2. **确认写入成功：**
   ```bash
   adb shell cmd device_config list_local_overrides
   ```
   看到输出 `credential_manager/enable_credential_manager=false` 即表示写入成功。

3. **必须重启手机一次（关键！不重启不生效）：**
   ```bash
   adb reboot
   ```
   （或直接在手机上手动重启。）

4. **重启开机后打开 ChatGPT → 登录 → 邮箱登录**：
   此时「继续」按钮会立刻正常显示且可点击，正常输入邮箱与密码/验证码完成登录即可。

5. **登录成功后，随时无损恢复系统默认（不影响已登录的 ChatGPT）：**
   ```bash
   adb shell cmd device_config clear_override credential_manager enable_credential_manager
   adb shell cmd device_config put credential_manager enable_credential_manager true
   ```
   下次你方便时重启一次手机，系统级 Credential Manager（Passkey 通行密钥弹窗）就会完全恢复原状。

> 本仓库也提供了现成脚本：[`scripts/apply-fix.sh`](scripts/apply-fix.sh) 和 [`scripts/restore.sh`](scripts/restore.sh)。

### 方案二：不用电脑/ADB（但需要减少手机上的 Google 账号）
如果你不介意退出不常用的账号，可以在手机 **系统设置 → 账号** 里把已登录的 Google 账号精简到 **4～5 个以内**，强停重开 ChatGPT 即可避免 Intent 超过 Binder 500KB 上限。

---

## 3. 底层根因拆解（附实机日志与系统源码证据）

![根因链路、踩坑路径与最终生效路径对比图](assets/root-cause-sequence.svg)

### 3.1 完整死锁链条
1. **ChatGPT 进邮箱登录页自动触发凭据发现**：
   反查 `com.openai.chatgpt` 安装包 DEX，确认其登录模块包含 `com.openai.feature.onboarding.impl.next.action.AutomaticCredentialDiscovery`。进入邮箱登录页瞬间，App 会自动调用 Jetpack `CredentialManager.getCredential()`（携带 `GetGoogleIdOption(setFilterByAuthorizedAccounts(false))`），同时把页面置于加载锁死状态（`ProgressBar` + 4 个按钮全部 `enabled="false"`），等待系统回调。
2. **系统服务强制查询系统级 `GoogleIdService`**：
   运行在 `system_server` 中的 `CredentialManagerService` 不仅查询用户选定的第三方凭据管理器（如 Bitwarden），还会强制查询系统级提供方：
   ```text
   android.service.credentials.system.CredentialProviderService:
     com.google.android.gms/.auth.api.credentials.credman.service.GoogleIdService
   ```
3. **10 个 Google 账号的数据撑爆 Android Binder 500KB 上限**：
   `GoogleIdService` 把设备上全部 **10 个 Google 账号** 的一键登录卡片与头像序列化打包进启动 `CredentialSelectorActivity` 的 Intent Extras，体积直接突破 Android Binder 跨进程事务 **500KB** 上限，触发 **`android.os.TransactionTooLargeException`**。
4. **弹窗进程在 2 毫秒内被 `system_server` 杀掉，回调永远丢失**：
   实机抓取 `adb shell logcat -b events -d -v time` 每次复现都能稳定看到下面这段毫秒级崩溃日志（已脱敏）：
   ```text
   20:26:16.572 I/wm_create_activity( 3366): [0,185065620,70937,com.vivo.credentialmanager/.CredentialSelectorActivity,...]
   20:26:16.594 I/am_proc_start     ( 3366): [0,15462,1000,com.vivo.credentialmanager,next-top-activity,{...CredentialSelectorActivity}]
   20:26:16.614 I/am_proc_bound     ( 3366): [0,15462,com.vivo.credentialmanager]
   20:26:16.658 I/wm_restart_activity(3366): [0,185065620,70937,com.vivo.credentialmanager/.CredentialSelectorActivity]
   20:26:16.660 I/am_kill           ( 3366): [0,15462,com.vivo.credentialmanager,0,error during init,93760]
   20:26:16.668 I/am_wtf            ( 3366): [0,3366,system_server,-1,ActivityManager,Exception thrown launching activities in ProcessRecord{... com.vivo.credentialmanager/1000}]
   ```
   二次重试时还会直接触发：
   ```text
   20:30:50.468 I/wm_restart_activity(3366): [...,com.vivo.credentialmanager/.CredentialSelectorActivity]
   20:30:50.470 I/wm_finish_activity (3366): [...,com.vivo.credentialmanager/.CredentialSelectorActivity,2nd-crash]
   ```
   因为弹窗进程还没来得及执行 `Activity.onCreate()` 就被系统杀掉，根本没有机会通过 `ResultReceiver` 给 `CredentialManagerService` 回传取消或失败信号；`dumpsys activity activities` 里能看到一个无窗口（`windows=[]`、`launchFailed=true`）的幽灵 `CredentialSelectorActivity` 僵在 ChatGPT 任务栈顶部，ChatGPT 协程永远等不到返回，于是「继续」按钮永远灰色转圈。

### 3.2 为什么最终只有 `device_config override + 重启` 生效？
直接从实机拉取 `/system/framework/services.jar` 反查字节码，确认了 `SystemServer.startOtherServices()`（PC `5335–5377`）的准确逻辑：
```java
// 从实机 /system/framework/services.jar 核实的 SystemServer.startOtherServices() 逻辑
if (mPackageManager.hasSystemFeature("android.software.credentials")
        && DeviceConfig.getBoolean("credential_manager", "enable_credential_manager", true)) {
    t.traceBegin("StartCredentialManagerService");
    mSystemServiceManager.startService(CredentialManagerService.class);
    t.traceEnd();
} else {
    Slog.d("SystemServer", "CredentialManager disabled.");
}
```
- 当设为 `false` 并**重启手机**后，系统在开机阶段直接跳过启动 `CredentialManagerService`。
- ChatGPT 的 Jetpack `androidx.credentials` 检测不到系统级 `credential` 服务，便直接绕过导致 500KB 跨进程溢出的系统弹窗流程（自动回退到 Play Services 通道或立即返回不支持），`AutomaticCredentialDiscovery` 瞬间结束加载状态，「继续」按钮立刻恢复可点。

---

## 4. 踩过的 7 个坑（为什么这些办法都不行）

这部分是排查全过程里**实测验证过全部无效**的方向，把每一步「当初为什么这么想 → 怎么测的 → 为什么不行」都记下来，帮你少走弯路：

| # | 踩过的坑 | 当初的猜想 | 实测结果 | 为什么不行（技术真相） |
|---|---|---|---|---|
| 1 | 排查代理 / DNS / WebView / Play Integrity | 以为邮箱登录卡在 Cloudflare Turnstile 或网络请求超时 | **无效** | 实测卡死期间 ChatGPT UID 打开的 TCP/UDP Socket 为 **0**，也未绑定任何 Play Integrity 服务，完全不是网络问题。 |
| 2 | 切换或清空第三方凭据服务（Bitwarden → Google / 清空） | 手机默认凭据服务是 Bitwarden，怀疑 Bitwarden 返回了异常数据 | **无效** | 改成 Google 或全部清空后，弹窗照样 2ms 崩溃。因为 `GoogleIdService` 是**系统级** `system.CredentialProviderService`，不受 `credential_service` 设置控制，依然会被强制查询。 |
| 3 | 停用 vivo 自带凭据弹窗，强行回退到原生 AOSP 弹窗 | 怀疑 OriginOS 6 的 `com.vivo.credentialmanager` 有兼容 Bug | **无效** | `pm disable-user --user 0 com.vivo.credentialmanager` 后，系统按 `config_fallbackCredentialManagerDialogComponent` 成功回退拉起原生 `com.android.credentialmanager/.CredentialSelectorActivity`，但**同样在 2ms 内报一模一样的 `am_wtf` + `error during init`**；而空参数拉起 `PrimaryCredentialManagerSheetActivity` 是正常的——彻底坐实是 Intent 数据超限，不是 vivo 弹窗本身坏了。 |
| 4 | 关闭 Google 账号的「“使用 Google 账号登录”提示」开关 | 以为关掉一键登录提示（Sign-in prompts）就能让 `GoogleIdService` 不再打包账号 | **无效** | ① 该开关按单个 Google 账号生效，多账号场景容易漏关或同步延迟；② ChatGPT 请求带 `filterByAuthorizedAccounts=false`，实测关闭后重进依然在 2ms 崩 `CredentialSelectorActivity`。 |
| 5 | 只执行 `device_config put ... false` 但不重启手机 | 以为改完 `DeviceConfig` 会动态生效 | **无效** | 反查 `services.jar` 确认：`CredentialManagerServiceStub.executeGetCredential()` **不检查** `enable_credential_manager`，只有开机时的 `SystemServer.startOtherServices()` 会检查它。不重启完全不起作用。 |
| 6 | 同时停用 / 用冰箱冻结两个凭据弹窗包（vivo + AOSP） | 以为把两个弹窗 App 都冻掉，`startIntentSender()` 会立刻抛 `SendIntentException` 结束转圈 | **无效** | 实测停用两者后确实不再出现弹窗崩溃日志，但等 20 秒界面**依然是灰色 `ProgressBar` + 全页按钮置灰**。原因是底层 `CredentialManagerService` 仍在 `system_server` 中运行并照常下发 `PendingIntent`；目标组件停用时系统只静默返回 `START_CLASS_NOT_FOUND`、**不抛 `SendIntentException`**，ChatGPT 还是永远收不到回调。**冰箱冻结同样无效**（冰箱冻不了 `system_server` 里的服务，也不能冻结 GMS）。 |
| 7 | 在当前页直接点底下的「使用电话号码继续」绕过 | 以为只是「继续」按钮坏了，换下面按钮就行 | **无效** | `uiautomator` 实测整页 4 个按钮全部处于 `enabled="false"` 锁定状态，点哪个都没反应。 |

### 坑 4 模拟界面说明：关闭「“使用 Google 账号登录”提示」为何仍无效
下面这张是 Google 账号设置中 **「“使用 Google 账号登录”提示」** 页面的模拟示意图（对应网页入口 `https://myaccount.google.com/connections/settings`）。虽然说明写着控制 Android 中的登录提示，但在多 Google 账号场景下，实测关掉它后重新打开 ChatGPT 邮箱登录页，日志里依然会触发 `CredentialSelectorActivity` 2ms 崩溃：

![关闭 Google 账号登录提示设置页模拟示意图](assets/pitfall-google-signin-prompt.svg)

---

## 5. 如何自己复现并确认是不是同款 Bug

如果你也遇到 ChatGPT 安卓版邮箱登录一直灰色转圈，可以按下面步骤 1 分钟确认是否命中同一个 Bug（不会修改手机任何设置）：

### 方法 A：直接运行本仓库的一键诊断脚本
- **Windows (PowerShell)**：
  ```powershell
  .\scripts\diagnose.ps1
  ```
- **macOS / Linux**：
  ```bash
  bash ./scripts/diagnose.sh
  ```

### 方法 B：手动用 ADB 命令核验
1. **查看手机已登录的 Google 账号数量**：
   ```bash
   adb shell "dumpsys account | grep -oE 'type=com\.google' | wc -l"
   ```
   如果数量 **>= 5**，高度疑似命中此 Bug。

2. **清空 `events` 日志，在手机上点进 ChatGPT → 登录 → 登录或注册（邮箱页），等 3 秒后抓取**：
   ```bash
   adb shell "logcat -b events -c"
   # （此时在手机上操作进入 ChatGPT 邮箱登录页，看到灰色转圈）
   adb shell "logcat -b events -d -v time" | grep -E "CredentialSelectorActivity|am_wtf|error during init|2nd-crash"
   ```
   如果看到类似下面两行，**100% 确诊就是本指南解决的同款 Bug**：
   ```text
   I/wm_restart_activity: [..., .../com.android.credentialmanager/.CredentialSelectorActivity]  # 或 com.vivo.credentialmanager
   I/am_wtf             : [..., ActivityManager, Exception thrown launching activities in ProcessRecord{...}]
   I/am_kill            : [..., error during init, ...]
   ```

3. **（可选）用 `uiautomator` 确认按钮全部被锁死**：
   ```bash
   adb shell "uiautomator dump /data/local/tmp/ui.xml && grep -oE 'class=\"android\.widget\.ProgressBar\"|enabled=\"false\"' /data/local/tmp/ui.xml && rm -f /data/local/tmp/ui.xml"
   ```

---

## 6. 登录成功后的无损恢复与风险说明（FAQ）

### Q1：执行 `device_config override` 并重启会不会导致变砖 / 卡开机？
**不会。**
- `enable_credential_manager` 是 AOSP 官方在 `SystemServer.startOtherServices()` 中预留的标准特性总开关（已在本机 `/system/framework/services.jar` 中核实没有第三方/厂商开机强依赖）。
- 仅修改 `DeviceConfig` 中的单个布尔配置，**不改系统分区、不动任何应用数据、不动任何 Google 账号、不影响锁屏/指纹/微信支付宝/OTA/Play Integrity**。

### Q2：登录完恢复 `true` 之后，为什么还需要重启才能恢复？不马上重启会怎样？
- 因为 `SystemServer` 只在**开机阶段**读取一次 `enable_credential_manager`。改回 `true` 后，当前这次开机不会自动把 `CredentialManagerService` 拉起来，要等**下次重启**才会恢复。
- **在下次重启前，平时使用几乎无感**：
  - **Bitwarden 的常规账号密码自动填充不受影响**（走独立的 `AutofillService`，输入法上方/输入框旁照常弹出 Bitwarden 填充条）；
  - 只有依赖系统级 `CredentialManagerService` 的 **Passkey（通行密钥，底部弹出的指纹/人脸免密登录半屏卡片）** 会暂时不可用，等下次正常重启后即自动恢复。

### Q3：恢复并重启后，已登录的 ChatGPT 会不会掉登录或再次转圈？
**不会。** `AutomaticCredentialDiscovery` 只在未登录状态进入邮箱登录页时触发；一旦登录成功拿到会话 Token，之后正常使用和重启手机都不会再触发该死锁。如果以后退出登录要重登另一个邮箱号，再按[第 2 节](#2-快速修复不想看排查直接抄作业)临时关一次即可。

### Q4：为什么不直接给 ChatGPT 打永久修改补丁（改 APK）？
1. 官方 ChatGPT 启用了 Play Integrity 与签名校验，重打包签名会直接导致无法通过服务端校验；
2. 真正卡死的位置在 **Android 系统 `CredentialManagerService` → Binder 500KB 事务上限**，并非单一客户端逻辑，用系统级官方开关处理更干净、安全且可随时无损还原。

---

## 许可与致谢
- 如果这份排查指南帮到了你，欢迎 Star 或在 Issue 中补充你的机型 / Android 版本 / 账号数量。
- 欢迎转载，请保留出处。
