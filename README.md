<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

# Android ChatGPT Official App Email Login Stuck on Gray Spinning "Continue" Button — Root Cause, Pitfalls & Fix Guide

> **TL;DR**: On Android 14–16 devices with **5+ Google accounts** signed in, tapping **Email Login** in the official Google Play ChatGPT app causes the **"Continue"** button to stay stuck as a **gray spinning `ProgressBar`** (with all buttons below it disabled). This is **not** a network, VPN, WebView, or Play Integrity issue — it is a known **Android `CredentialManager` 500KB Binder `TransactionTooLargeException` deadlock**.
>
> **Zero-account-deletion, non-root, no-APK-mod fix**: Run one ADB `device_config override` command to skip `CredentialManagerService` at boot, **reboot once**, log into ChatGPT via email normally, and then restore the system default losslessly with one command.

---

## Table of Contents

- [1. Symptom & Tested Environment](#1-symptom--tested-environment)
- [2. Quick Fix (Copy-Paste Solution)](#2-quick-fix-copy-paste-solution)
- [3. Deep-Dive Root Cause (Device Logs & `services.jar` Proof)](#3-deep-dive-root-cause-device-logs--servicesjar-proof)
- [4. All 7 Pitfalls & Why Each Failed](#4-all-7-pitfalls--why-each-failed)
- [5. How to Reproduce & Verify You Hit the Same Bug](#5-how-to-reproduce--verify-you-hit-the-same-bug)
- [6. Safe Restoration & FAQ](#6-safe-restoration--faq)

---

## 1. Symptom & Tested Environment

### Symptom
1. Install official ChatGPT from Google Play, tap **Log in**, then tap **Log in or sign up** (email login screen).
2. The email `EditText` accepts typing normally, but the **"Continue"** button underneath never displays text — it permanently turns into a **gray spinning `ProgressBar`**.
3. Every button below it (**Sign up without email**, **Continue with Google**, **Continue with phone**) is simultaneously locked to `enabled="false"` (grayed out and unresponsive).
4. Switching VPN/proxy nodes, clearing app cache/data, updating WebView/Chrome, or reinstalling ChatGPT does **not** fix it.

![Simulated frozen ChatGPT email login screen with uiautomator node properties](assets/symptom-ui-state.en.svg)

### Verified Reproduction Environment
- **Device / OS**: iQOO Neo10 (OriginOS 6, Android 16 / API 36), **stock locked bootloader, non-rooted (`verifiedbootstate=green`)**
- **App Version**: Official Google Play `com.openai.chatgpt` `1.2026.328`
- **Trigger Condition**: **10 Google accounts** signed into the device (the Android Issue Tracker bug typically triggers once **5+ Google accounts** are present)
- **Scope**: Not specific to vivo/OriginOS — affects **AOSP Android 14/15/16, Pixel, Samsung One UI, HyperOS, and OriginOS** alike (confirmed by forcing fallback to stock AOSP `com.android.credentialmanager`, which crashes identically in 2ms).

---

## 2. Quick Fix (Copy-Paste Solution)

> Prerequisite: `adb` installed on your computer, with **USB Debugging** enabled and authorized on your phone.

### Option 1: Keep All Your Google Accounts (Recommended — Verified Working)

1. **Lock `enable_credential_manager` to `false` via `override`:**
   ```bash
   adb shell cmd device_config override credential_manager enable_credential_manager false
   ```
   > Why `override` instead of `put`? `override` prevents Google Play Services Phenotype sync from silently resetting the flag back to `true`.

2. **Verify the override is active:**
   ```bash
   adb shell cmd device_config list_local_overrides
   ```
   Confirm the output shows `credential_manager/enable_credential_manager=false`.

3. **Reboot your phone once (Mandatory — does NOT take effect without rebooting):**
   ```bash
   adb reboot
   ```
   (Or reboot manually on the phone.)

4. **Open ChatGPT after reboot → Log in → Email login**:
   The **"Continue"** button will immediately render and respond normally. Enter your email and complete sign-in.

5. **Losslessly restore the system default after logging in (does NOT log you out of ChatGPT):**
   ```bash
   adb shell cmd device_config clear_override credential_manager enable_credential_manager
   adb shell cmd device_config put credential_manager enable_credential_manager true
   ```
   On your next normal reboot, system-level `CredentialManager` (Passkeys) will automatically come back online.

> Helper scripts are included in [`scripts/apply-fix.sh`](scripts/apply-fix.sh) and [`scripts/restore.sh`](scripts/restore.sh).

### Option 2: No PC / No ADB (Requires Removing Some Google Accounts)
If you don't mind signing out of unused accounts, remove extra Google accounts in Android **Settings → Accounts** until **4–5 or fewer** remain, then force-stop and reopen ChatGPT.

---

## 3. Deep-Dive Root Cause (Device Logs & `services.jar` Proof)

![Root cause deadlock chain vs pitfalls vs working reboot fix](assets/root-cause-sequence.en.svg)

### 3.1 The Exact Deadlock Chain
1. **ChatGPT automatically triggers credential discovery on screen entry**:
   Inspecting `com.openai.chatgpt` DEX classes reveals `com.openai.feature.onboarding.impl.next.action.AutomaticCredentialDiscovery`. The moment the email login screen opens, ChatGPT invokes Jetpack `CredentialManager.getCredential()` (with `GetGoogleIdOption.setFilterByAuthorizedAccounts(false)`) and sets the UI to `isLoading=true` (locking all 4 buttons to `enabled="false"`).
2. **`CredentialManagerService` unconditionally queries system `GoogleIdService`**:
   Even when the user selects a third-party credential provider (such as Bitwarden) or clears user providers entirely, `CredentialManagerService` still queries system-level `CredentialProviderService` entries:
   ```text
   android.service.credentials.system.CredentialProviderService:
     com.google.android.gms/.auth.api.credentials.credman.service.GoogleIdService
   ```
3. **10 Google accounts overflow Android's 500KB Binder transaction limit**:
   `GoogleIdService` serializes all **10 Google accounts** (One-Tap entries + avatar icons) into the `Intent` extras passed to `CredentialSelectorActivity`, blowing past Android's **500KB** Binder IPC limit and triggering **`android.os.TransactionTooLargeException`**.
4. **`system_server` kills the selector in 2ms before `onCreate()` — callback never fires**:
   Sanitized `adb shell logcat -b events -d -v time` reproduced deterministically on every attempt:
   ```text
   20:26:16.572 I/wm_create_activity( 3366): [0,185065620,70937,com.vivo.credentialmanager/.CredentialSelectorActivity,...]
   20:26:16.594 I/am_proc_start     ( 3366): [0,15462,1000,com.vivo.credentialmanager,next-top-activity,{...CredentialSelectorActivity}]
   20:26:16.614 I/am_proc_bound     ( 3366): [0,15462,com.vivo.credentialmanager]
   20:26:16.658 I/wm_restart_activity(3366): [0,185065620,70937,com.vivo.credentialmanager/.CredentialSelectorActivity]
   20:26:16.660 I/am_kill           ( 3366): [0,15462,com.vivo.credentialmanager,0,error during init,93760]
   20:26:16.668 I/am_wtf            ( 3366): [0,3366,system_server,-1,ActivityManager,Exception thrown launching activities in ProcessRecord{... com.vivo.credentialmanager/1000}]
   ```
   When retried against an already-running process, Android hits a second 2ms failure:
   ```text
   20:30:50.468 I/wm_restart_activity(3366): [...,com.vivo.credentialmanager/.CredentialSelectorActivity]
   20:30:50.470 I/wm_finish_activity (3366): [...,com.vivo.credentialmanager/.CredentialSelectorActivity,2nd-crash]
   ```
   Because `CredentialSelectorActivity` dies before `onCreate()`, it never invokes its `ResultReceiver` back to `CredentialManagerService`. A windowless ghost record (`windows=[]`, `launchFailed=true`) remains stuck on top of ChatGPT's task stack, and ChatGPT's coroutine awaits forever — leaving the Continue button permanently stuck as a gray spinner.

### 3.2 Why Only `device_config override` + Reboot Works
Inspecting `/system/framework/services.jar` directly from the device (`SystemServer.startOtherServices()`, PC `5335–5377`) confirms the exact boot gate:
```java
// Verified from device /system/framework/services.jar -> SystemServer.startOtherServices()
if (mPackageManager.hasSystemFeature("android.software.credentials")
        && DeviceConfig.getBoolean("credential_manager", "enable_credential_manager", true)) {
    t.traceBegin("StartCredentialManagerService");
    mSystemServiceManager.startService(CredentialManagerService.class);
    t.traceEnd();
} else {
    Slog.d("SystemServer", "CredentialManager disabled.");
}
```
- When set to `false` and **rebooted**, `SystemServer` completely skips starting `CredentialManagerService`.
- ChatGPT's Jetpack `androidx.credentials` no longer routes through the 500KB cross-process `CredentialSelectorActivity` pipeline (falling back cleanly to Play Services or returning unsupported immediately), exiting loading in milliseconds and unlocking the **"Continue"** button.

---

## 4. All 7 Pitfalls & Why Each Failed

Every approach below was **actually tested on the device and confirmed NOT to work**. Recording them here explains *why* seemingly obvious shortcuts fail:

| # | Pitfall Tried | Initial Hypothesis | Result | Why It Failed (Technical Reality) |
|---|---|---|---|---|
| 1 | Debugging proxy / DNS / WebView / Play Integrity | Assumed email login was hanging on Cloudflare Turnstile or a blocked network call | **Failed** | Checked `/proc/net/tcp*` & `udp*` for ChatGPT's UID while spinning: **0 open sockets**, and no bound Play Integrity service. Not a network problem at all. |
| 2 | Switching or clearing 3rd-party credential provider (Bitwarden → Google / empty) | Bitwarden was the configured `credential_service`; suspected oversized Bitwarden data | **Failed** | Even with Google selected or `credential_service` completely cleared, the selector still died in 2ms. `GoogleIdService` is a **system** `CredentialProviderService`, queried unconditionally regardless of user provider settings. |
| 3 | Disabling OEM `VivoCredentialManager` to fall back to stock AOSP selector | Suspected an OriginOS 6 OEM UI bug in `com.vivo.credentialmanager` | **Failed** | Running `pm disable-user --user 0 com.vivo.credentialmanager` cleanly triggered fallback to `com.android.credentialmanager/.CredentialSelectorActivity` (via `config_fallbackCredentialManagerDialogComponent`), which **crashed identically in 2ms** (`am_wtf` + `error during init`). Meanwhile `PrimaryCredentialManagerSheetActivity` rendered fine with a small Intent — proving the payload size, not the OEM APK, is the culprit. |
| 4 | Turning off Google Account "Sign-in prompts" | Assumed disabling One-Tap prompts stops `GoogleIdService` from bundling accounts | **Failed** | (1) The toggle is per-account (tedious & slow to sync across 10 accounts); (2) ChatGPT requests `GetGoogleIdOption(filterByAuthorizedAccounts=false)`, and `logcat -b events` confirmed `CredentialSelectorActivity` still launched and crashed in 2ms afterward. |
| 5 | Setting `device_config put ... enable_credential_manager false` without rebooting | Assumed `DeviceConfig` takes effect dynamically at runtime | **Failed** | Bytecode inspection of `services.jar` proved `CredentialManagerServiceStub.executeGetCredential()` **never checks** `enable_credential_manager` at runtime — only `SystemServer.startOtherServices()` reads it **at boot**. |
| 6 | Freezing / disabling BOTH selector APKs (OEM + AOSP via ADB or Ice Box) | Assumed `startIntentSender()` would throw `SendIntentException` and unblock ChatGPT | **Failed** | Disabling both stopped the crash log, yet 20+ seconds later the UI **still showed the gray `ProgressBar` and 4 disabled buttons**. Because `CredentialManagerService` was still alive inside `system_server`, it still emitted a `PendingIntent`; Android silently dropped `START_CLASS_NOT_FOUND` **without throwing `SendIntentException`**, so ChatGPT still waited forever. **App freezers (Ice Box, etc.) fail for the exact same reason** (they cannot freeze services inside `system_server`, and freezing GMS breaks Play Integrity and all Google apps). |
| 7 | Tapping "Continue with phone" on the same screen | Hoped to bypass email login via another button on the page | **Failed** | `uiautomator` confirmed all 4 buttons on the page are locked to `enabled="false"` while awaiting `AutomaticCredentialDiscovery`. |

### Pitfall #4 Simulated UI: Why Turning Off Google "Sign-in prompts" Still Failed
Below is a simulated mockup of the Google Account **"Sign-in prompts"** screen (`https://myaccount.google.com/connections/settings`). Even though it explicitly mentions Android sign-in prompts, turning it off did not stop the 2ms `CredentialSelectorActivity` crash on multi-account devices:

![Simulated UI of Google Account Sign-in prompts setting](assets/pitfall-google-signin-prompt.en.svg)

---

## 5. How to Reproduce & Verify You Hit the Same Bug

You can verify in under 1 minute (read-only, zero changes to your device) whether your spinning Continue button is caused by this exact bug:

### Method A: Run the One-Click Diagnostic Script
- **Windows (PowerShell)**:
  ```powershell
  .\scripts\diagnose.ps1
  ```
- **macOS / Linux**:
  ```bash
  bash ./scripts/diagnose.sh
  ```

### Method B: Manual ADB Verification
1. **Count signed-in Google accounts**:
   ```bash
   adb shell "dumpsys account | grep -oE 'type=com\.google' | wc -l"
   ```
   A count of **>= 5** strongly indicates risk of hitting the 500KB Binder limit.

2. **Clear `events`, open ChatGPT → Log in → Email login until you see the gray spinner, then inspect**:
   ```bash
   adb shell "logcat -b events -c"
   # (Navigate to ChatGPT email login screen on your phone and wait 3 seconds)
   adb shell "logcat -b events -d -v time" | grep -E "CredentialSelectorActivity|am_wtf|error during init|2nd-crash"
   ```
   Seeing lines like these **100% confirms the exact deadlock**:
   ```text
   I/wm_restart_activity: [..., .../com.android.credentialmanager/.CredentialSelectorActivity]  # or OEM selector package
   I/am_wtf             : [..., ActivityManager, Exception thrown launching activities in ProcessRecord{...}]
   I/am_kill            : [..., error during init, ...]
   ```

3. **(Optional) Confirm UI button lockout via `uiautomator`**:
   ```bash
   adb shell "uiautomator dump /data/local/tmp/ui.xml && grep -oE 'class=\"android\.widget\.ProgressBar\"|enabled=\"false\"' /data/local/tmp/ui.xml && rm -f /data/local/tmp/ui.xml"
   ```

---

## 6. Safe Restoration & FAQ

### Q1: Can `device_config override` + reboot brick or bootloop my phone?
**No.**
- `enable_credential_manager` is Google's official AOSP kill-switch inside `SystemServer.startOtherServices()` (verified in `/system/framework/services.jar` with an explicit `else` branch and zero OEM boot dependencies).
- It modifies only a single boolean flag in `DeviceConfig` — it does **not** touch system partitions, app data, Google accounts, lockscreen/biometrics, banking apps, OTA updates, or Play Integrity.

### Q2: After logging in and restoring `true`, why is another reboot needed? What if I don't reboot right away?
- Because `SystemServer` only reads `enable_credential_manager` **during boot**. After running `clear_override` + `put ... true`, `CredentialManagerService` stays off until your next normal reboot.
- **Before your next reboot, everyday usage is unaffected**:
  - **Bitwarden classic username/password autofill works normally** (it uses Android's separate `AutofillService` bar above the keyboard, not `CredentialManagerService`);
  - Only system-level **Passkey** bottom sheets (passwordless fingerprint/face sign-in sheets powered by `CredentialManagerService`) remain paused until your next reboot.

### Q3: After restoring and rebooting, will ChatGPT log me out or spin again?
**No.** `AutomaticCredentialDiscovery` only runs on the logged-out email login screen. Once signed in, ChatGPT keeps its session across reboots. If you ever sign out and need to log into another email account later, simply repeat [Section 2](#2-quick-fix-copy-paste-solution).

### Q4: Why not patch/repack the ChatGPT APK permanently?
1. Official ChatGPT enforces Play Integrity and app signature checks — re-signing a modified APK immediately fails server attestation;
2. The actual deadlock lives in **Android's `CredentialManagerService` → 500KB Binder IPC limit**, so using the official `DeviceConfig` toggle is cleaner, safer, and 100% reversible.

---

## License & Contributions
- If this guide saved you hours of debugging, feel free to star the repo or open an issue with your device model, Android version, and Google account count.
- Reposting is welcome with attribution.
