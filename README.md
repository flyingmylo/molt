# molt

把网易云音乐下载的 `.ncm` 文件解密成任意播放器都能播放的 **FLAC / MP3**，并把标题、艺术家、专辑和封面写进音频文件。原生 SwiftUI macOS 应用，无第三方依赖。

- **不重编码**：只解密 + 写标签，音频帧原样保留，解码后的 PCM 与网易云内部原始音频逐字节一致。
- 拖入文件或文件夹即可批量转换，开始前可在列表里确认输出位置；也可以在 Finder 里直接用 molt 打开 `.ncm`。
- 转换后默认完整解码校验一遍，确保输出文件能正常播放。

系统要求：macOS 14 或更高版本，Apple Silicon 与 Intel 均可。

## 快速开始

```bash
git clone https://github.com/flyingmylo/molt.git && cd molt
Scripts/build_app.sh --install     # 构建并安装到 /Applications/molt.app
```

把 `.ncm` 文件或包含它们的文件夹拖进窗口，核对列表里的预计输出位置后点「开始转换」，结果在 `~/Music/molt/`。想让双击 `.ncm` 时用 molt 打开：Finder 里右键任意 `.ncm` › 显示简介 › 打开方式 › molt › 全部更改。

## 使用

- **添加**：拖入 `.ncm` 或文件夹；工具栏「添加文件」「添加文件夹」；菜单 文件 › 添加 NCM 文件…（⌘O）/ 添加文件夹…（⇧⌘O）；Finder 里右键 › 打开方式 › molt
- **列表**：以文件夹为单位添加时按树形回显：所选文件夹 → 子目录 → 文件，文件夹行以文件夹图标开头，显示文件数、进度汇总（成功 / 等待 / 失败）和预计输出目录，点图标展开 / 折叠；单个添加的文件直接列在顶层。选中文件夹后「移除所选」（或 Delete）会把其下所有文件一起移出列表
- **开始 / 停止**：添加后先不转换，列表里回显每个文件的格式、有无封面和预计输出位置；可以继续添加多个文件/文件夹，最后点右下角「开始转换」一次处理（设置里可改为添加后自动开始）。「停止」是当前文件转完后停下，其余保持「等待」，可再次开始
- **输出位置**：`~/Music/molt/`（访达「音乐」，英文系统显示 Music；没有则自动创建）。以文件夹为单位添加时，结果放到 `molt/` 下与该文件夹同名的子文件夹，并保留内部目录结构：例如选择文件夹「梁博」→ `molt/梁博/专辑/xxx.flac`；单个文件直接放在 `molt/` 下。输出文件夹就是所选文件夹本身（或位于其中）时不分组，结果直接放在源文件旁。文件名与源文件相同，扩展名改为 `.flac` / `.mp3`；原 `.ncm` 不动
- **同名文件**：已存在时标记「已跳过」；右键 › 重新转换（覆盖同名文件）可覆盖
- **清空**：底栏「清空已处理」把已处理（成功 / 已跳过 / 失败）的条目移出列表，不动任何文件
- **右键菜单**：文件：重新转换（覆盖同名文件）/ 重试（失败的项）/ 在 Finder 中显示源文件或输出文件 / 从列表移除；文件夹：在 Finder 中显示 / 移除此文件夹（含全部文件）

同一时间只会有一个实例：再次打开（或双击 `.ncm`）只是激活已运行的那个。macOS 按 App 所在路径区分程序，Xcode ⌘R 跑出来的、`build/` 里的、`/Applications` 里的副本被视为不同的 App，各自能同时运行——日常使用只保留 `/Applications` 里的一份。

### 设置（菜单 molt › 设置…，⌘,）

- **输出到指定文件夹**（默认关）：关闭时输出到 `~/Music/molt/`；开启后放到你选的文件夹，规则相同（文件夹添加的放到同名子文件夹并保留目录结构，单个文件直接放入）。想让结果留在 `.ncm` 旁边，把输出文件夹选成 `.ncm` 所在的文件夹即可
- **覆盖已存在的同名文件**（默认关）：关闭时跳过并标记「已跳过」
- **成功后把 .ncm 原文件移到废纸篓**（默认关）：关闭时保留原文件
- **添加后自动开始转换**（默认关）：添加后先在列表里确认，点「开始转换」才开始
- **写入标题 / 艺术家 / 专辑 / 封面**（默认开）：网易云的 FLAC 本身不带标签，不写入的话播放器里显示「未知标题」。只替换标题 / 艺术家 / 专辑 / 封面，音频内部已有的其他标签（音轨号、风格、注释等）保留；NCM 里没有封面时保留音频内部原有的封面。关闭后下面两个联网选项不可选
- **NCM 内无封面时联网下载封面**（默认开）：网易云 3.x 部分版本下载的 ncm 不再内嵌封面，只在元数据里留 `albumPic` 地址。开启后按该地址从网易服务器获取封面并写入：只接受 JPEG / PNG，最大 15 MB，单请求空闲超时 15 秒、总时长上限 30 秒，失败不影响转换，结果行会提示原因。关闭时不访问网络
- **联网补全曲目序号**（默认开）：NCM 元数据里没有曲目序号 / 碟号，网易云内部音频的标签也已清空。开启后用元数据里的 `albumId` 查询网易云专辑接口（匿名可用，同一专辑一批只查一次），按 `musicId` 匹配出序号并写入：FLAC 写 TRACKNUMBER / TRACKTOTAL / DISCNUMBER / DISCTOTAL，MP3 写 TRCK `n/m`、TPOS `d/nd`（单曲专辑序号为 0 时按 1/1 写；序号有缺号时总数不小于序号）；有值时替换音频内部原有的对应字段，关闭或查询失败时保留原值。单请求空闲超时 15 秒，失败不影响转换，结果行会提示原因
- **转换后完整解码校验**（默认开）：用 AVFoundation 完整解码一遍并核对帧数，约 1 秒/首

从旧版升级时，两项联网设置会重置为开启一次（旧版分不清「没动过」和「主动关闭」）；之后再手动关掉会被记住。

容错：NCM 元数据解不出来（文件损坏）不影响音频：有封面（内嵌或联网下载到的）时只写入封面、不改动音频内部自带的标题 / 歌手 / 专辑，结果行会提示「元数据解析失败」；既无元数据也无封面时不改动音频内部自带的标签。输出先写临时文件，校验通过后才改成目标名；强制退出留下的临时文件下次启动时自动清理；转换中退出会先确认。

### 常见问题

- **输出在哪里？** `~/Music/molt/`。中文系统里访达显示为「音乐」，英文系统显示 Music，是同一个目录；列表里显示相对于它的路径（`molt/…`）。
- **音质有损失吗？** 没有。NCM 里的音频本身就是 FLAC / MP3，molt 只做解密和写标签，不重新编码。
- **文件名为什么不变成歌名？** 输出沿用源文件名（网易云下载时通常已是「歌名 - 歌手」）。
- **为什么显示「已跳过」？** 输出位置已有同名文件。确认要替换就右键 › 重新转换（覆盖同名文件），或在设置里打开覆盖。
- **为什么 Finder 里看不到 FLAC 的封面？** 封面已经写进文件（`ffprobe` 可看到 `attached_pic`），但 macOS 的 Finder / 快速预览只显示 MP3、M4A 等格式的内嵌封面，不解析 FLAC 的 `PICTURE` 块——用任何工具打的 FLAC 标签都一样。VLC、IINA、Swinsian 等播放器能正常显示；MP3 的封面 Finder 能直接看到。
- **转换后的 .ncm 还在吗？** 默认保留；设置里可以改成成功后移到废纸篓。
- **能一次开多个窗口 / 多个 molt 吗？** 不能，也不需要：往已运行的窗口里继续拖就行。

## 从源码构建

环境：macOS 14+，Xcode 16+（或仅 Command Line Tools）。首次使用 Xcode 要先装附加组件并接受许可：`sudo xcodebuild -runFirstLaunch`。

**方式一：Xcode**

```bash
open molt.xcodeproj      # scheme 选 molt，⌘R 运行，⌘B 构建
```

**方式二：命令行脚本（不打开 Xcode）**

```bash
Scripts/build_app.sh             # 产物 build/molt.app
Scripts/build_app.sh --install   # 构建并安装到 /Applications/molt.app（不可写时装到 ~/Applications；会先退出正在运行的 molt）
```

脚本用 `swiftc` 编译 `molt/` 下的源码、组装 `.app`、生成图标并 ad-hoc 签名，约 30 秒；也可在参数里指定输出目录（如 `Scripts/build_app.sh /tmp/out`）。产物是通用二进制（Apple Silicon + Intel）；只构建本机架构可加 `TARGET=arm64-apple-macos14.0`，调试构建加 `CONFIG=Debug`。Xcode 的 Debug 构建只含当前机器架构，Release 构建是通用二进制。

**安装与分发**：macOS 上 `.app` 本身就是可安装的程序，复制到「应用程序」即完成安装。本机构建的产物没有 quarantine 标记，直接能打开；拷到别的 Mac 首次需右键 › 打开（或 `xattr -dr com.apple.quarantine molt.app`）。打包给别人可用 `ditto -c -k --keepParent build/molt.app molt.zip` 或 `hdiutil create -volname molt -srcdir build/molt.app -ov -format UDZO molt.dmg`；要免右键直接打开需要 Developer ID 签名 + 公证（付费开发者账号）。

### 命令行 / 回归测试工具

```bash
mkdir -p build && xcrun swiftc -O molt/Core/*.swift molt/Model/*.swift Scripts/core-cli/main.swift -o build/ncmcli

build/ncmcli probe a.ncm                               # 元数据、格式、音频参数
build/ncmcli cover a.ncm /tmp/cover.jpg                 # 导出 NCM 内嵌的封面
build/ncmcli convert --raw a.ncm /tmp/a.flac            # 仅解密，不写标签
build/ncmcli convert a.ncm /tmp/a-tagged.flac           # 完整流程（与 App 一致）
build/ncmcli convert --no-tags --no-verify a.ncm /tmp/a.flac   # 不写标签、不做完整解码校验
build/ncmcli convert --no-remote-cover a.ncm /tmp/a.flac   # 关闭「联网下载封面」（默认开，同 App）
build/ncmcli convert --no-remote-track a.ncm /tmp/a.mp3    # 关闭「联网补全曲目序号」（默认开）
build/ncmcli batch --dry 音乐文件夹 文件.ncm              # 预览 App 的输出布局（文件或文件夹均可）
build/ncmcli batch --out-dir=/tmp/out --overwrite 音乐文件夹   # 实际转换；不联网（不补曲号、不下载封面）
CFFIXED_USER_HOME=/tmp/h build/ncmcli batch 音乐文件夹   # 把 home 指到别处测试，不碰真实的 ~/Music
```

`Scripts/make_test_ncm.py` 可以把任意音频打包成 `.ncm`，用来生成 MP3 / ID3 测试用例。

## 工作原理

NCM 容器布局（均为小端）：

```
"CTENFDAM" | 2 字节 | key_len u32 | key_data | meta_len u32 | meta_data | crc32 | 1 字节
| cover_frame_len u32 | image_len u32 | 封面图 | 填充 | 加密音频
```

1. `key_data` 逐字节 XOR `0x64` → AES-128-ECB（固定 core key）解密 → 去填充 → 去掉前缀 `neteasecloudmusic`，得到 RC4 密钥。
2. 用密钥生成 256 字节的 S-盒密钥流，对音频逐字节 XOR（网易云的"RC4"变体：密钥流固定、不滚动）。
3. `meta_data` 逐字节 XOR `0x63` → 去掉 `163 key(Don't modify):` 前缀 → base64 → AES-128-ECB（modify key）解密 → 去掉 `music:` 前缀 → JSON（标题、艺术家、专辑、格式、码率、时长、封面地址…）。
4. 按输出文件头（`fLaC` / `ID3` / `0xFF Ex`）判断真实格式，解密到临时文件：
   - FLAC：重写元数据块，插入 `VORBIS_COMMENT`（TITLE / ARTIST / ALBUM，开启联网补全时再加曲目序号 / 碟号）和 `PICTURE`（封面），音频帧原样复制。
   - MP3：解析已有 ID3v2 标签，替换 TIT2 / TPE1 / TALB / APIC 帧（开启联网补全时还有 TRCK / TPOS），保留其他帧，音频原样复制。
5. 校验后改为目标文件名，清理临时文件；原 `.ncm` 默认保留。

解密算法与 [taurusxin/ncmdump](https://github.com/taurusxin/ncmdump) 的实现逐字节对齐；回归基准是解密输出的 PCM MD5 与直接解码网易云内部音频一致。

## 目录结构

```
molt/
  App.swift                 应用入口、菜单命令、文件打开回调
  Core/
    NCMCrypto.swift         AES-128-ECB 解密（CommonCrypto）
    KeyBox.swift            S-盒密钥流生成
    NCMReader.swift         容器解析、元数据解密、音频流解密
    AudioInfo.swift         FLAC STREAMINFO 解析
    TagWriter.swift         FLAC / ID3v2 标签与封面写入
    CoverFetcher.swift      NCM 无封面时按元数据地址联网下载封面
    TrackFetcher.swift      按专辑 ID 联网查询曲目序号 / 碟号
    Converter.swift         转换流程、选项、校验
  Model/
    ConversionItem.swift    单个任务的状态与展示信息
    ConversionStore.swift   任务列表、批量处理、选项持久化
    FileNode.swift          列表的文件夹树结构
  Views/
    ContentView.swift       主窗口、拖放、工具栏、底部栏
    NodeRow.swift           列表行（文件夹 / 文件）
    ItemRow.swift           文件行
    SettingsView.swift      设置窗口
  Assets.xcassets/          图标、强调色
Configuration/Info.plist    文档类型（.ncm、文件夹）、UTI 声明
Scripts/
  build_app.sh              命令行构建 .app（--install 安装到 /Applications）
  make_icon.swift           生成应用图标
  make_test_ncm.py          生成测试用 .ncm
  core-cli/main.swift       命令行工具
```

## 已知限制

- 只处理 `.ncm`（网易云客户端下载格式）；QQ 音乐的 `.qmc*`、`.mflac` 等不支持。
- 只识别内部音频为 FLAC 或 MP3 的 NCM（网易云目前只提供这两种）；其他格式会报「无法识别解密后的音频格式」并停止，不会产出文件。
- 需要 macOS 14+：唯一用到的新 API 是 Swift 的 `@Observable`，要支持 macOS 13 得换回 `ObservableObject`。
- 远程封面与曲目序号都依赖网易服务器：`albumPic` 地址可能失效（404 时只提示、不中断），没有本地缓存，同一专辑多首会各下载一次；曲目序号接口（`api/v1/album/{id}`）查询失败同样只提示、不中断，一批内同一专辑只查一次。
- 不同位置的同名文件夹（如两位歌手下各有一个「专辑1」）分别作为顶层文件夹添加时，会归到同一个子文件夹下，同名文件按「已跳过」处理。
- 若将来开启 App Sandbox 分发，需添加 `com.apple.security.network.client` 权限，远程封面和曲目序号查询才能联网。

## 许可证

[MIT](LICENSE)
