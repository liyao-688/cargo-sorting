# 货到分拣（iOS 离线 App）

一款完全离线的货到分拣工具 App，用 iPhone 记录当日目录（货名 + 分拣口 + 数量），
说出货名即可离线语音查询并播报对应分拣口和件数。

## 功能
- **每日录入**：按日期录入 / 编辑 / 删除 / 搜索记录，左滑删除，点按编辑，可一键复制昨日数据；顶部按钮带文字：右上「新增」「导入」、左上「复制昨日」
- **导入文档 / 粘贴表格**：
  - 手机里直接导入 `.xlsx`、`.xls`（Excel 97-2003）、`.json`、`.csv` 或制表符 / 逗号分隔的文本文件；
  - 文件读取与解析全部在后台线程执行，界面显示「正在解析表格…」进度，大表不卡界面；
  - 也可把表格内容复制后，在「粘贴表格文字录入」里粘贴，自动拆成菜品 × 档口；
  - 导入前预览日期、菜品数、档口数、条目数和合计斤数，确认后覆盖当天数据；新菜品 / 新档口自动收录。
- **语音查询**：微信式按住麦克风说话、松开即查询（支持“苹果在哪”这类口语），离线识别 → 匹配 → 屏幕显示 + 语音播报；播报中可随时「停止播报」，支持“再听一遍”；也可打字查询
- **统计**：当日总斤数、有货菜品 / 档口数、各档口与各菜品斤数排行
- **数据分析**：近 7 天 / 近 30 天 / 全部；总斤数、日均、有货天数、峰值日；最近两个有货日环比（涨绿跌红）；每日趋势柱状图（点柱子看当天数值）；档口占比前 15、菜品占比前 20
- **数据**：全部保存在手机本地 JSON 文件，无任何联网行为

## 导入格式说明
- App 可直接读取：`.xlsx`（新版 Excel，内置 ZIP/DEFLATE/XML 纯 Swift 解析）、`.xls`（Excel 97-2003 二进制格式）、`.json`（本工程 `tools` 生成的导入文件）、`.csv`、`.txt`（制表符或逗号分隔；UTF-8 与中文 GBK/GB18030 编码均可）。全程离线，无需联网。
- `.xls` / `.xlsx` 自动跳过空工作表，选第一个有数据的可见表（可见表全空时兜底读隐藏表）；加密或损坏的文件会给出明确提示，可另存为 CSV 后导入。
- 表头档口与 App 内名称严格同步：认识的用标准名，不认识的新档口按表内名称自动新增（去空格/换行），确认页列出新增明细；合计、备注、公司名、日期行等不会误收。
- 单元格里数量取第一个数字，“补 / 粉 / 换粉 / 超 / 个 / 包 / 箱”等字样记入备注；包装单位（包、箱、袋…）不计斤数。

## 技术
- SwiftUI，iOS 15.0+
- 语音识别：Speech 框架 `requiresOnDeviceRecognition = true`（强制本机离线识别）
- 语音播报：AVSpeechSynthesizer 系统中文语音（离线）
- 工程由 XcodeGen 从 `project.yml` 生成，无需手写 xcodeproj

## 目录结构
```
Sources/                 Swift 源码
  TableParser.swift      表格文档 → 菜品×档口 解析器
  XlsReader.swift        .xls（Excel 97-2003）纯 Swift 离线解析器
  XlsxReader.swift       .xlsx 纯 Swift 离线解析器（ZIP + DEFLATE + XML）
  AnalysisView.swift     数据分析页（趋势 / 环比 / 占比排行）
  SpeechManager.swift     离线语音识别与播报
project.yml              XcodeGen 工程配置
codemagic.yaml           Codemagic 云端编译配置（推荐，约 2 分钟出 IPA）
tools/convert_xls.py     （可选·电脑端）把每日 .xls/.xlsx/.csv 转成 App 可导入的 .json
tools/12.22.import.json  样例导入文件（2026-12-22 分拣表）
.github/workflows/build.yml   GitHub Actions 云端编译（macOS 编译机自动出 IPA）
安装教程.md               没有 Mac 的完整安装教程（Windows + iPhone）
```

## 没有 Mac 怎么装到 iPhone？
看 `安装教程.md`：云端 Mac 免费编译（推荐 Codemagic，GitHub Actions 备用）→ 下载 IPA → Windows 用 Sideloadly 签名安装。

## 有 Mac 的话（可选）
```bash
brew install xcodegen
xcodegen generate
open CargoSorting.xcodeproj   # Xcode 里选自己的签名后直接运行到手机
```

## 电脑端转换工具（可选）
```bash
python tools/convert_xls.py 每日分拣表.xls -o 导入文件.json
```
生成的 `.json` 传到手机后，在 App「每日录入 → 导入文档」选择即可。
