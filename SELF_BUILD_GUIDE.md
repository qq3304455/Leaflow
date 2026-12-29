# Leaflow 自用加固版 · 云端编译打包与安装指南

本工程已在官方源码基础上完成了**自用安全加固**与 **GitHub Actions (`macos-26` + `Xcode 26.5`) 全自动打包 `.ipa`** 适配，无需本地拥有 Mac 即可编译并下载自签安装包。

---

## 一、 本次内置的自用安全加固项

1. **电子书与主题包路径穿越防护**：
   - 修复 `SimpleEpubParser` 解析 `content.opf` / `ncx` / `nav` 时的相对路径越界问题，强制所有引用文件必须位于临时解压目录内。
   - 修复 `ThemeFileManager`（`.qitheme`）与 `ReaderTheme`（`.qipreset`）导入时的 `theme.id` / `backgroundAssetFileName` 路径穿越风险，杜绝恶意主题包越界删除或读取沙盒文件。
   - 修复 `ZipUtility` 与 `ZipUtils.kt` 的兄弟目录前缀绕过问题，修正 `ZipUtility` 对 Apple Raw Deflate 解压接口的误用（消除每次解压必抛异常的双倍内存拷贝），补充 GB18030 中文文件名兼容与 512MB 防压缩炸弹上限。
2. **外部链接与备份文件二次确认**：
   - 外部或内置网页触发 `leaflow://` / `yuedu://` / `qireader://` 在线导入时，强制校验 `http/https` 协议并弹出原生确认框，展示目标 URL，经确认后才下载导入。
   - 外部打开 `.qibackup` 备份文件时弹出覆盖警示框，防止误触覆盖本地书源与书架。
3. **局域网 MCP 服务令牌鉴权**：
   - 移除 `Access-Control-Allow-Origin: *`，自动生成 32 位随机 `Bearer Token`（支持在「设置 -> MCP 服务」中查看、重置及一键复制含鉴权头的客户端 JSON 配置）。
4. **公网 WebDAV 严格 TLS 证书校验**：
   - 公网 HTTPS 网盘（如坚果云等）强制启用系统标准 TLS 证书链与域名校验，防止公共 Wi-Fi 中间人劫持网盘密码；局域网私有 IP / `.local` 自建 NAS 仍保留自签名证书兼容。
5. **章节标题离屏 WebView 脚本与网络隔离**：
   - 剥离模板中的 `<script>` 标签，关闭页面内容 JS 执行（`allowsContentJavaScript = false`），使用 `.defaultClient` 隔离世界测量高度，并阻断离屏截图 WebView 的一切外网请求。
6. **清理遗留第三方默认源与自签兼容性优化**：
   - 清空 `LegadoJvmEngine` 资源目录下遗留的上游第三方默认听书源与 RSS 源。
   - 打包 IPA 时自动剥离付费开发者专属的 iCloud Entitlements 并注入干净的 Ad-Hoc 签名，**同时兼容 TrollStore 直装与 AltStore / SideStore / Sideloadly / 爱思助手免费个人 Apple ID 自签（避免 `0xe8008016` 权限报错）**。

---

## 二、 三步获取 `.ipa` 安装包

### 第 1 步：在 GitHub 新建一个空仓库
1. 打开 <https://github.com/new> 登录你的 GitHub 账号。
2. 输入仓库名（如 `Leaflow-Build`），**不要**勾选 `Add a README file` / `.gitignore`。
   - **提示**：**Public（公开）** 仓库使用 GitHub Actions `macos-26` 完全免费且不限分钟数；**Private（私有）** 仓库会按 macOS 10 倍倍率消耗账号每月免费 Actions 额度（2000 分钟免费额度约折合 200 分钟 macOS 构建时长，也足够编译好几次）。

### 第 2 步：在当前 Windows 电脑一键推送代码
在本目录打开 PowerShell 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\push-to-github.ps1 -RepoUrl "https://github.com/你的用户名/你的仓库名.git"
```

（也可以不带 `-RepoUrl` 参数直接运行，按提示粘贴仓库地址；如弹出 GitHub 登录窗口，按提示完成浏览器授权即可。）

### 第 3 步：下载编译好的 `.ipa` 并安装到手机
1. 推送成功后，打开你的 GitHub 仓库 **`Actions`** 标签页，可以看到 `Build Leaflow IPA` 正在自动运行：
   - **首次构建**：需从零交叉编译 OpenJDK Mobile 与 `LegadoCoreEngine.xcframework`，耗时约 **20 ~ 25 分钟**。
   - **后续构建**：自动命中缓存，耗时仅约 **2 分钟**（你也可以随时在 `Actions -> Build Leaflow IPA -> Run workflow` 中手动填入自定义 `Bundle ID` 或桌面名称重新打包）。
2. 构建变成绿勾后，直接打开仓库首页右侧的 **`Releases`**（或在手机 Safari 打开该 Releases 页面），即可下载 `Leaflow-3.0(1)-sideload.ipa`。
3. 使用 **SideStore / AltStore / Sideloadly / 爱思助手 / 轻松签 / TrollStore** 安装到运行 **iOS / iPadOS 26.0+** 的 iPhone 或 iPad 即可使用。
