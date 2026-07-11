# Translation

Translation 是一个独立的 macOS 菜单栏 AI 翻译应用。这个项目只保留翻译相关功能：AI provider 设置、剪贴板翻译、选中文本翻译、手动翻译窗口和本地翻译历史。

## 功能

- 中英 / 简体中文方向的 AI 翻译。
- OpenAI-compatible provider 设置。
- 剪贴板翻译弹窗。
- 选中文本翻译弹窗，使用 macOS 辅助功能权限读取选区。
- 菜单栏手动翻译窗口。
- 本地翻译历史。

## 数据目录

Translation 默认把本地数据写入：

```text
~/Library/Application Support/Translation
```

`ai-settings.json` 保存非敏感 provider 设置。API Key 按设计以明文保存在本地 JSON 文件 `ai-credentials.json` 中，主配置只保存本地引用。Translation 会尽力设置仅所有者可读写的 `0600` 权限；此设计不使用 Keychain。

## 构建

要求：

- 在 macOS 上构建，并使用 Swift 6 或更高版本。
- Apple 开发工具需要提供 `swift`、`xcrun`、`vtool`、`lipo`、`codesign`、`hdiutil`、`plutil` 和 `ditto`。
- 推荐使用完整 Xcode 制作 universal 发布包。能力完整的 Command Line Tools 也可构建，但部分版本无法交叉编译非宿主架构。

脚本遵循 `DEVELOPER_DIR`。可以只为当前 shell 选择完整 Xcode，不修改系统全局设置：

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift --version
```

Package manifest 需要 Swift 6，应用与测试 target 仍使用 Swift 5 language mode。普通开发构建面向宿主架构及 macOS 12.0：

```bash
swift build --product Translation
```

## 测试

```bash
swift test
./script/run-tests.sh
```

`run-tests.sh` 会动态定位生成的 `.xctest` bundle 并检查架构，不再写死 arm64 输出路径。测试宿主的最低系统由所选 Swift Testing runtime 决定，可能高于应用目标；应用的 macOS 12.0 最低版本改为在暂存 release binary 和挂载后的 DMG 上严格验证。

## 运行

```bash
./script/build_and_run.sh
```

运行脚本会先校验 mode，完整构建并暂存新 bundle，然后只结束当前仓库 `dist/Translation.app` 精确路径下的旧进程；不会结束其他同名进程。支持 `run`、`--debug`、`--logs`、`--telemetry` 和 `--verify`。需要时可覆盖开发 triple：

```bash
SWIFTC_TARGET=x86_64-apple-macosx12.0 ./script/build_and_run.sh --verify
```

## 发布

```bash
./script/release_preflight.sh
```

发布 preflight 会先运行测试，再分别构建 `arm64-apple-macosx12.0` 和 `x86_64-apple-macosx12.0` release binary，通过 `lipo` 合并，并生成：

```text
dist/Translation-1.1.0-macos-universal.dmg
dist/Translation-1.1.0-macos-universal.dmg.sha256
```

随后脚本会验证 checksum，以只读方式挂载 DMG，并检查版本号、build number、bundle identifier、最低系统版本、精确架构集合和代码签名。打包过程不会结束正在运行的应用。`./script/package_dmg.sh` 默认同样先运行测试；`./script/verify_dmg.sh <DMG 路径>` 可单独复验已有产物。

如明确需要单架构本地产物，可设置 `RELEASE_ARCHS=arm64` 或 `RELEASE_ARCHS=x86_64`；正式发布默认使用 universal。

### 签名与公证

默认使用 ad-hoc 签名（`CODE_SIGN_IDENTITY=-`），适合本地验证，但没有公证，不属于受系统信任的公开分发包。

公开分发时，先保存公证凭据，再传入 Developer ID Application identity 和 keychain profile：

```bash
xcrun notarytool store-credentials translation-notary \
  --apple-id "you@example.com" \
  --team-id "TEAMID" \
  --password "app-specific-password"

CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARYTOOL_PROFILE="translation-notary" \
./script/release_preflight.sh
```

Developer ID 构建会启用 hardened runtime，并签入 `script/Translation.entitlements`。其中包含 `com.apple.security.automation.apple-events`，保证现有 Chrome Apple Events 选区读取能力不因 hardened runtime 被禁用。脚本会通过 `notarytool` 提交并等待结果，然后 staple、验证 ticket 并运行 Gatekeeper 检查。若只提供 `CODE_SIGN_IDENTITY`，得到的是启用 hardened runtime、但尚未公证的 Developer ID 产物。

GitHub Actions 会使用 ad-hoc 签名执行完整 universal preflight；在没有仓库签名密钥时，CI 不会尝试公证。

当前版本：`1.1.0`。
