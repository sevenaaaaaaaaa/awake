# 发版手册

> 这份文件定义「一次大版本收尾」要做什么、按什么顺序、产物放哪。
> 灵魂卡（`~/.dsh/prompt-inject.md`）里有同一条纪律的简版：**大版本做完自动发，不用提醒**。
> 这里是可以照着敲命令的版本。

> **发版范围（2026-12-27 用户定）**：大版本收尾**不用等用户说「要发布」**，直接走完整条链——
> 本地 app 更新、GitHub 发布全平台版本、IPA 与 APK 放 iCloud Drive。
> **1.0 大版本到来之前不做每日 nightly 预发布**（仓库里没有定时 workflow，也不要新建）。

## 1. 什么时候算一次大版本

- 一个批次里的一个完整步骤收尾（S1、S2、S3、S4），或一个独立的修复版本；
- 用户说「发一版」；
- 判定标准：**别人拿到这个包，能感知到一处真实变化**。单纯重构、补注释、改文档不算。

小改动照旧只提交，不发版。避免把 release 列表刷成一堆「改了个错别字」。

## 2. 版本号

- 形式 `0.9.X`，X 递增，一个版本一次，不跳号、不复用。
- 桌面与 iOS **用同一个号**。两端代码在同一棵树上，版本号是同一批的标记，不同步会让「哪版」说不清。
- 递增时五处一起改（见下），少一处前端的一致性测试会红。

## 3. 五处同步

| 文件 | 字段 |
| --- | --- |
| `rust/Cargo.toml` | `version` |
| `ui/package.json` | `version` |
| `ui/src/version.ts` | `APP_VERSION` |
| `rust/crates/awake-app/tauri.conf.json` | `version` |
| `ios/project.yml` | `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`（后者每次 +1） |

改完 iOS 那份要 `cd ios && xcodegen generate`，否则 `project.pbxproj` 里还是旧号。

## 4. 发布前检查（全绿才发）

```sh
cargo test --manifest-path rust/Cargo.toml -p awake-core -p awake-app --lib
npm test --prefix ui
(cd ui && npx vue-tsc --noEmit)     # 或 npm run build --prefix ui
```

> `npx --prefix ui vue-tsc --noEmit` **别用**：0.9.44 发版时它退出 1 却没有任何输出，
> 看起来像"类型检查失败"，其实什么都没检查（npx 的 `--prefix` 不做目录切换）。
> 必须在 `ui/` 里跑，或者用 `npm run build --prefix ui`。

iOS 至少 `xcodebuild ... build` 通过（不签名也能验编译）。有一条红就停下修，不带着红发布。

## 5. 本地一条链（CI 不可用时走这条）

```sh
# 桌面
AWAKE_ARCHS=arm64 bash Tools/build_rust_app.sh
defaults read dist-rust/Awake.app/Contents/Info.plist CFBundleShortVersionString
codesign --verify --deep --strict dist-rust/Awake.app

# 安装（先备份旧版）
ditto /Applications/Awake.app /tmp/Awake-<旧版本>-backup.app
rm -rf /Applications/Awake.app && ditto dist-rust/Awake.app /Applications/Awake.app
open -a /Applications/Awake.app

# iOS（unsigned，真机需重签）
bash Tools/build_ios_app.sh
unzip -p dist-ios/Awake-<版本>-ios-arm64-unsigned.ipa Payload/Awake.app/Info.plist > /tmp/ipa.plist
plutil -extract CFBundleShortVersionString raw /tmp/ipa.plist

# Android（签名 release APK，arm64；keystore 见「Android 签名」一节）
bash Tools/build_android_app.sh

# 送到 iCloud（IPA 与 APK 各带 .sha256）
cp dist-ios/Awake-<版本>-ios-arm64-unsigned.ipa* \
   dist-android/Awake-<版本>-android-arm64.apk* \
   "$HOME/Library/Mobile Documents/com~apple~CloudDocs/"
shasum -a 256 "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Awake-<版本>-ios-arm64-unsigned.ipa"
shasum -a 256 "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Awake-<版本>-android-arm64.apk"

# 挂到 GitHub Release（release.yml 只传 CI 产物，本地出的 IPA / APK 要自己传）
gh release upload v<版本> \
   dist-ios/Awake-<版本>-ios-arm64-unsigned.ipa* \
   dist-android/Awake-<版本>-android-arm64.apk* --clobber
```

`Tools/build_android_app.sh` 自己会验签名、打印包信息、算 `.sha256`；签名不过就不留产物。

### Android 签名

- keystore 在仓库外：`~/.awake/android/awake-release.jks`（RSA 4096，alias `awake`，自签名）。
- 口令与路径只写在本机 `rust/crates/awake-app/gen/android/app/key.properties`（已 gitignore，权限 600）。
- **keystore 和 key.properties 永远不进仓库、不进 iCloud**。keystore 丢了就再也装不上覆盖升级
  （签名不一致），只能让用户卸载重装 —— 换 keystore 是破坏性变更，要先说清楚。
- 没有 `key.properties` 时脚本直接退出，不会出一个未签名的包冒充 release。

最后一步必须**重算哈希并与 `.sha256` 比对**，不能"拷过去就算数"。

## 6. 线上打包（推荐，省本机资源）

`.github/workflows/release.yml` 同时出 **macOS** 与 **Windows** 桌面产物：
- macOS：`Awake-<ver>-macos-arm64.zip` + `.sha256`
- Windows：`Awake-<ver>-windows-x64-setup.exe`（NSIS 安装包）与 `Awake-<ver>-windows-x64-portable.zip`（便携包）及 `.sha256`

本地在 Windows 机器上构建可执行：
```powershell
pwsh -File Tools/build_windows_app.ps1 -WithInstaller
```

iOS 的 IPA 仍由本地 `Tools/build_ios_app.sh` 出，再复制到 iCloud。
Android 的 APK 同样只在本地出（`Tools/build_android_app.sh`，需要 SDK / NDK / JDK 17 和签名 keystore），
再复制到 iCloud 并 `gh release upload` 挂到 Release。

- 触发：推送 `v<ver>` tag，或在 Actions 页面手动运行并填版本号。
- 计费：仓库是公开的，GitHub-hosted macOS runner 不额外计费；私有仓库会烧分钟数。

**为什么 iOS 不在 CI（两次实测，别重走）**

| 镜像 | 结果 |
| --- | --- |
| `macos-15` | Xcode **16.4**；`Glass.swift` 的 `glassEffect`、`Views.swift` 的 `tabViewBottomAccessory` 是 iOS 26 API，编译 **exit 65** |
| `macos-26` | Xcode 26.6，但 `xcodebuild -version` 在这台镜像上**直接崩溃**（`XcodebuildPreIDEHandler`），job 在检查步骤就死 |

run 45207790417 / 45208937945。iOS 26 SDK 是项目的硬依赖，不是 workflow 能绕过的。
真要线上出 IPA，只有自托管 runner（装本机这套 Xcode），那就不省资源了。

**另一个 CI 专属坑**：`Tools/build_rust_app.sh` 原来用 `lipo -verify_arch` 验架构，
Xcode 16.4 的 lipo 在 CI 上把文件路径当成架构名（`unknown architecture specification flag`）。
已改成 `lipo -archs` + 逐行比对，两边行为一致。
- CI 红**不发布**：先修，再从头走。

## 7. 产物与位置

| 产物 | 本地位置 | 线上位置 |
| --- | --- | --- |
| macOS App | `dist-rust/Awake.app` → `/Applications/Awake.app` | Release 附件 `Awake-<ver>-macos-arm64.zip` |
| Windows App | `dist-windows/Awake-<ver>-windows-x64-setup.exe` 与 `portable.zip` | Release 附件 `Awake-<ver>-windows-x64-setup.exe` / `portable.zip` |
| iOS IPA | `dist-ios/Awake-<ver>-ios-arm64-unsigned.ipa` | Release 附件 + iCloud Drive 根目录 |
| Android APK | `dist-android/Awake-<ver>-android-arm64.apk`（已签名） | Release 附件 + iCloud Drive 根目录 |
| 发布说明 | `docs/releases/v<ver>.md` | Release 正文 |

iCloud 目录：`~/Library/Mobile Documents/com~apple~CloudDocs/`。

## 8. 失败与回滚

- 构建失败：不提交、不打 tag。现有版本不受影响。
- 已推送但安装的 app 有问题：`ditto /tmp/Awake-<旧版本>-backup.app /Applications/Awake.app` 回退。
- 已发布的 tag 有问题：**不删 tag、不改历史**（除非用户明确要求）。补一个 `0.9.X+1` 修掉，
  在 release note 里写清上一版哪里不对。
- IPA 未签名装不上：这是预期行为，走重签流程，不是发版失败。
- Android keystore 丢失 / 换了：已装的应用无法覆盖升级，只能卸载重装；不要悄悄换。

## 9. 不自动化的事

- 真机上装 IPA、点一遍验收；
- 真机上装 APK、点一遍验收（目前只在模拟器上验过）；
- App Store 上架与审核；
- 含密钥的产物（本仓库不发带凭据的包）。

这三件事写进每次的汇报里，不假装已经做了。
