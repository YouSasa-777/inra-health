# Inra iOS 壳

打开 App → 读 HealthKit → 推到 `https://health-why.pages.dev/api/ingest` → 网页刷新就有数据。

只在 App 打开的那一下同步（iOS 不允许随便后台跑），所以每天点一次图标就够。

## 一、把它编译成 ipa（不需要 Mac）

编译交给 GitHub 的免费 macOS 机器。

1. 装 **GitHub Desktop**（Windows 版），登录你的 GitHub 账号。
2. File → New repository，名字 `inra-health`，本地路径随便，创建。
3. 把本文件夹（`ios-shell`）里的**全部内容**复制进那个仓库目录，注意 `.github` 是隐藏文件夹，要在资源管理器里勾上「显示隐藏项目」才看得到。
4. GitHub Desktop 里填一句提交说明，Commit → Publish repository（Private 也完全可以）。
5. 打开 github.com 进这个仓库 → Settings → Secrets and variables → Actions → **New repository secret**
   - Name：`INRA_KEY`
   - Secret：`bngdpxv43jtcrq6ha5ew10my8lfu2i9o`
6. 仓库顶部 **Actions** → 左边 `build-ipa` → 右边 **Run workflow** → 绿色按钮。
7. 等 8～12 分钟，跑完点进那次运行，最下面 **Artifacts** 下载 `Inra-ipa.zip`，解压得 `Inra.ipa`。

失败的话把红色那一步的日志发我，我改。

## 二、装到手机上（免费 Apple ID 就行）

1. 电脑装 **iTunes**（必须是 Apple 官网下载的版本，不要 Microsoft Store 那个）和 **Sideloadly**（sideloadly.io）。
2. 数据线连 iPhone，手机上点「信任」。
3. 把 `Inra.ipa` 拖进 Sideloadly，Apple ID 填你的，Start。
4. 手机 设置 → 通用 → VPN与设备管理 → 信任你的开发者证书。
5. 打开 **Inra**，弹出健康权限时全部允许。

打开后 App 会自己上传，回到浏览器刷新 `health-why.pages.dev` 就能看到当天数据。

## 三、这件事的两个硬限制

- **7 天过期**：免费签名只有 7 天，到期 App 打不开，得用 Sideloadly 重签一次（ipa 留着，两分钟的事）。
- **HealthKit 权限能不能拿到，要先试**：Apple 官方能力表里 HealthKit 对免费账号是开放的（Expo 文档也这么写），但也有不少资料说这类 entitlement 必须 $99/年开发者账号。真实情况只能编译签名后见分晓——如果 Sideloadly 报 entitlement 不支持，那就只有两条路：买 $99 开发者账号，或者退回去用导出文件。

## 目录说明

| 文件 | 作用 |
| --- | --- |
| `capacitor.config.json` | 壳直接加载线上页面 `health-why.pages.dev` |
| `tools/InraHealth.swift` | 读健康数据的全部逻辑 |
| `tools/patch.py` | 把上面那段代码注入 Capacitor 生成的工程、补权限说明、生成 entitlements |
| `.github/workflows/build.yml` | macOS 上编译并导出未签名 ipa |

## 现在会上传哪些字段

`rhr`（静息心率）、`hrv`、`resp`（呼吸频率）、`steps`、`active_kcal`、`weight`、`bodyfat`、`sleep_h` 以及 `sleep_core` / `sleep_deep` / `sleep_rem`。

后三个睡眠分期前端目前不显示，先存着，等要画睡眠结构图时再开。
