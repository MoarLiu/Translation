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

`ai-settings.json` 保存非敏感 provider 设置。API Key 保存到 `ai-credentials.json`，主配置只保存本地引用。

## 构建

```bash
swift build --product Translation
```

## 测试

```bash
swift test
./script/run-tests.sh
```

## 运行

```bash
./script/build_and_run.sh
```

## 发布

```bash
./script/package_dmg.sh
```

发布包会写入 `dist/Translation-1.0.0.dmg`，并生成对应的 SHA-256 checksum 文件。

当前版本：`1.0.0`。
