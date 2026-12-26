# GitHub 自动编译出 IPA 步骤（Windows + iPhone，无需 Mac）

工程已带 GitHub Actions 配置（`.github/workflows/build.yml`）：推送到仓库后，云端 Mac 自动编译并打包出未签名的 `CargoSorting.ipa`，下载后用 Sideloadly 签名安装到手机。

## 一、准备
- 一个 GitHub 账号（免费）：https://github.com
- 把 `货到分拣App源码-v1.5.zip` 解压到电脑上，里面是全部工程文件。

## 二、上传源码到 GitHub（二选一）

### 方式 A：网页上传（不用装 git，适合文件不多时）
1. 登录 GitHub，点右上角 **+ → New repository**：
   - 仓库名填 `cargosorting`（或任意名）
   - 选 **Private**（私有）或 **Public**（公开）
   - 不要勾选 “Add a README file”
   - 点 **Create repository**
2. 进入仓库，点 **Add file → Upload files**。
3. 把解压出来的**工程里的所有文件和文件夹**拖进去（保持目录结构：`Sources/`、`Assets.xcassets/`、`.github/`、`tools/`、`project.yml` 等）。
4. 页面底部点 **Commit changes**。

### 方式 B：git 命令行（文件多时更稳）
在工程根目录打开 PowerShell：
```bash
git init
git add .
git commit -m "货到分拣 v1.5"
git branch -M main
git remote add origin https://github.com/<你的账号>/<仓库名>.git
git push -u origin main
```

## 三、等待云端编译

> 推荐用 Codemagic（https://codemagic.io）：登录后 Add application 选本仓库，它会自动识别根目录 `codemagic.yaml`，点 Start new build 选 main 分支即可，约 2 分钟出 IPA，在构建页 Artifacts 下载 `CargoSorting.ipa`。GitHub Actions 作为备用（偶尔因 macOS 编译机排队超时失败，与代码无关）。

1. 推送后进入仓库顶部 **Actions** 标签页，会看到 “Build iOS IPA” 正在运行（绿色勾表示成功，红色叉表示失败）。
2. 首次若 Actions 没自动触发：打开 **Actions → Build iOS IPA → Run workflow** 手动跑一次。
3. 编译约 3–6 分钟。

## 四、下载 IPA
1. 点进成功的那次构建记录，拉到底部 **Artifacts** 区域。
2. 下载 `CargoSorting-IPA`，解压得到 `CargoSorting.ipa`（即安装包）。

## 五、安装到 iPhone
按 `安装教程.md`：用 Sideloadly 把 `CargoSorting.ipa` 签名装到手机（免费 Apple ID 即可，7 天到期覆盖重装，数据不丢）。

## 常见问题
- **Actions 页面没有工作流**：确认 `.github/workflows/build.yml` 已上传到仓库根目录，且文件在默认分支 `main`/`master`。
- **构建红叉**：点开失败的步骤看报错信息，把日志发回排查；常见为编译错误或依赖拉取失败。
- **私有仓库 Actions 额度**：GitHub 免费账号私有仓库每月有一定分钟数额度，本工程单次构建几分钟，日常迭代够用。
- **改完如何更新**：以后改了源码，重新上传/推送，Actions 会自动再出一个新 IPA，覆盖安装即可。
