# 待办灵动岛 · Notch Planner

**[下载 macOS 安装包（DMG）](https://github.com/Hao2048/notch-planner/releases/latest/download/NotchPlanner.dmg)** · [版本说明与校验文件](https://github.com/Hao2048/notch-planner/releases/latest)

支持 **macOS 14 及以上**，Apple 芯片和 Intel Mac 共用一个安装包。此版本采用本地签名，未经 Apple 公证。

在 Mac 屏幕顶部查看下一场会议、勾选待办、写便签和录音。用 SwiftUI 和 AppKit 构建，数据保存在本机。

把鼠标移到刘海左侧预览日程，移到右侧预览待办。点击预览展开面板，或按 **Control + Shift + 空格** 随时打开。没有刘海的 Mac 也可以使用，入口在主屏菜单栏下方正中央。

| 日程预览 | 待办预览 |
| --- | --- |
| ![悬停查看接下来的会议](预览/会议悬停.png) | ![悬停查看高优先级待办](预览/待办悬停.png) |

## 下载安装

1. 下载并打开 [NotchPlanner.dmg](https://github.com/Hao2048/notch-planner/releases/latest/download/NotchPlanner.dmg)。
2. 将「待办提醒.app」拖到旁边的 Applications（应用程序）文件夹，复制完成后推出磁盘映像。
3. 从「应用程序」打开「待办提醒」，按 **Control + Shift + 空格** 展开面板。应用平时隐藏在屏幕顶部，退出入口在面板左上角的「…」菜单。

**首次打开**时，macOS 可能提示无法验证开发者。请核对下载来源和校验值，参考 [Apple 关于未知开发者应用的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。如果不确定是否信任该文件，可以自行检查源码并编译。

<details>
<summary>核对 DMG 的 SHA-256</summary>

从同一版 Release 下载 `NotchPlanner.dmg` 和 [NotchPlanner.dmg.sha256](https://github.com/Hao2048/notch-planner/releases/latest/download/NotchPlanner.dmg.sha256)，在这两个文件所在的目录执行以下命令。校验成功会显示 `NotchPlanner.dmg: OK`。

```sh
shasum -a 256 -c NotchPlanner.dmg.sha256
```

</details>

## 从源码构建

仅自行构建时需要 Xcode Command Line Tools。首次安装编译工具时，在终端运行 `xcode-select --install`，完成后执行以下命令。

```sh
git clone https://github.com/Hao2048/notch-planner.git
cd notch-planner
./构建
open ./待办提醒.app
```

运行 `./打包` 可构建通用版磁盘映像及校验文件，输出到 `dist/`。

## 四个常用面板

面板随内容调整高度，长列表可以滚动。顶栏左侧显示下一场日程或当前时间，右侧随所选模块显示日程余量、待办进度、便签保存状态或录音条数。

| 日程 | 待办 |
| --- | --- |
| ![按日期查看会议时间](预览/日程.png) | ![查看待办、完成进度和导出入口](预览/灵动岛展开.png) |
| 输入 `明天 14:00-15:00 产品评审`，按回车添加。支持跨天日程、时间冲突提示和通知提醒。 | 输入普通文字即可添加待办。按优先级排序，勾选后记录完成时间。点「已完成」查看或恢复。 |

在「待办」中点击**导出**，选择 CSV 保存位置。文件包含所有未完成和已完成待办的标题、优先级、状态、提醒时间及完成时间，不含日程。旧记录缺少的完成时间标为「未记录」。

### 备忘录

点「新建便签」并输入名称，通过上方标签或左侧列表切换。正文自动保存，铅笔按钮可重命名。临时想记一句话时，按 **Control + Shift + M** 就能直接输入，第一行会作为未命名便签的标题。

<img src="预览/备忘录.png" alt="在多个便签间切换并独立书写" width="558">

### 录音

点击悬停区的「录音」直接开始，首次使用需要允许麦克风访问。录制时，灵动岛两侧显示录音状态与计时。点击状态条停止并保存。打开主面板的「录音」页，可以播放历史录音或在访达中定位文件。

<img src="预览/录音.png" alt="灵动岛录音计时和停止按钮示意" width="420">

录音只采集麦克风输入。日程和待办提醒需要另行允许通知。

## 快捷键与批量导入

| 快捷键 | 操作 |
| --- | --- |
| Control + Shift + 空格 | 展开或收起主面板 |
| Control + Shift + M | 新建随手记 |
| ⌘N | 在日程、待办或备忘录中创建新项目 |
| ⌘I | 打开批量导入 |
| Esc | 取消当前表单或收起面板 |

DMG 安装版的命令行工具位于 `/Applications/待办提醒.app/Contents/Resources/写入待办`。下方示例中的 `./写入待办` 可替换为该路径。

批量导入支持每行一项的文本和 JSON 数组。也可以在构建目录中通过命令行写入。下面的示例会直接添加一条待办和一项日程。

```sh
./写入待办 - <<'EOF_TASKS'
[高] 准备评审材料
明天 14:00-15:00 产品评审
EOF_TASKS
```

导入后直接按类型归入日程或待办。使用 AI 整理清单时，请在写入前核对内容。更多示例见[使用说明与 JSON 格式](使用说明.md)。

## 数据与升级

- **DMG 安装版**将数据保存在 `~/Library/Application Support/NotchPlanner/`。在访达按 ⇧⌘G 即可输入此路径。升级时退出应用并替换应用包即可。
- **源码构建版**沿用应用旁的 `数据/` 文件夹，应用所在目录需要可写。
- **从源码版迁移到 DMG 版**时，先退出应用并备份原目录。将原 `数据/` 内的内容复制到上面的安装版目录，保留文件夹结构。若目标已有数据，请先备份并避免覆盖同名文件。两个版本不会自动合并数据。

以下路径均相对于各自的数据目录。

| 路径 | 内容 |
| --- | --- |
| `待办.json` | 日程、待办、提醒与完成时间 |
| `备忘录/` | 每张便签的 TXT 正文和 `便签名称.json` |
| `录音/` | M4A 录音文件 |

从源码升级时，先备份数据，退出旧版，再在仓库目录执行 `git pull --ff-only` 和 `./构建`。若应用安装在其他目录，只替换其中的应用包，保留旁边的 `数据/`。旧版「待审核」事项会按未完成事项读取。

## 开发与反馈

在已登录图形桌面的 Mac 上运行 `./Tests/first-hover`。测试会打开独立窗口并使用临时数据，覆盖悬停动画、模块切换、完成与恢复、CSV 内容、便签切换及模拟录音状态。测试不会开启麦克风。

欢迎[提交问题](https://github.com/Hao2048/notch-planner/issues)或发起 Pull Request。请附上 macOS 版本、屏幕是否有刘海及复现步骤，分享截图前请遮挡个人信息。

[MIT 许可证](LICENSE)
