# 货到分拣（iOS 离线 App）

一款完全离线的货到分拣工具 App，用 iPhone 记录当日目录（货名 + 分拣口 + 数量），
说出货名即可离线语音查询并播报对应分拣口和件数。

## 功能
- **当日目录**：按日期录入 / 编辑 / 删除 / 搜索记录，左滑删除，点按编辑，可一键分享当日清单文本
- **语音查询**：点麦克风说货名（支持“苹果在哪”这类口语），离线识别 → 匹配 → 屏幕显示 + 语音播报；也可打字查询
- **统计**：当日记录数、总件数、各分拣口件数排行
- **数据**：全部保存在手机本地 JSON 文件，无任何联网行为

## 技术
- SwiftUI，iOS 15.0+
- 语音识别：Speech 框架 `requiresOnDeviceRecognition = true`（强制本机离线识别）
- 语音播报：AVSpeechSynthesizer 系统中文语音（离线）
- 工程由 XcodeGen 从 `project.yml` 生成，无需手写 xcodeproj

## 目录结构
```
Sources/                 Swift 源码
project.yml              XcodeGen 工程配置
.github/workflows/build.yml   GitHub Actions 云端编译（macOS 编译机自动出 IPA）
安装教程.md               没有 Mac 的完整安装教程（Windows + iPhone）
```

## 没有 Mac 怎么装到 iPhone？
看 `安装教程.md`：GitHub 云端免费编译 → 下载 IPA → Windows 用 Sideloadly 签名安装。

## 有 Mac 的话（可选）
```bash
brew install xcodegen
xcodegen generate
open CargoSorting.xcodeproj   # Xcode 里选自己的签名后直接运行到手机
```