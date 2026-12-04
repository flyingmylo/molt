# molt

把网易云音乐下载的 `.ncm` 文件解密成任意播放器都能播放的 **FLAC / MP3**，并把标题、艺术家、专辑和封面写进音频文件。原生 SwiftUI macOS 应用，无第三方依赖。

- 音频**不重编码**：只是解密 + 写标签，解码后的 PCM 与网易云内部原始音频逐字节一致。
- 支持拖入文件/文件夹、Finder 双击 `.ncm` 直接打开、批量转换。
- 转换后可选完整解码校验，确保输出文件可被正常播放。

## 使用

| 操作 | 方式 |
| --- | --- |
| 添加文件 | 拖入 `.ncm` 或包含它们的文件夹；工具栏「添加文件」/「添加文件夹」；菜单 文件 › 添加 NCM 文件…（⌘O） |
| 从 Finder 打开 | 右键 `.ncm` › 打开方式 › molt（文件夹也可以这样整包交给它）；或在「显示简介」里把它设为默认 |
| 开始转换 | 默认添加后自动开始；也可点右下角「开始转换」 |
| 停止 | 转换中右下角出现「停止」：当前文件转完后停下，其余保持「等待」，再点「开始转换」或拖入新文件可续 |
| 输出位置 | 统一放到 `~/Music/molt/`（访达里的「音乐 › molt」，没有则自动创建），文件名与源文件相同、扩展名 `.flac` / `.mp3`。以文件夹为单位添加时保留子目录结构（`molt/歌手/专辑/xxx.flac`），单个添加的文件直接放在 `molt/` 下；原 `.ncm` 不动。列表里显示相对于「音乐」的路径 |
| 重新转换 | 右键列表项 › 重新转换；对「已跳过」的条目选「重新转换（覆盖）」会直接覆盖同名文件 |
| 显示文件 | 右键列表项 › 在 Finder 中显示源文件 / 输出文件 |

同一时间只会有一个实例：再次打开（或双击 `.ncm`）只会激活已在运行的那个。注意 macOS 按「App 所在路径」区分程序——Xcode ⌘R 跑出来的、`build/` 里的、`/Applications` 里的副本被当成三个不同的 App，各自能同时运行；日常使用建议只保留 `/Applications` 里的一份，开发时用 Xcode 的那份。

### 设置（菜单 molt › 设置…，⌘,）

- **输出到指定文件夹**：不勾选则输出到默认的 `~/Music/molt/`；勾选后改放到你选的文件夹，规则相同（文件夹添加的保留子目录结构，单个添加的直接放在该文件夹下）。想让结果留在 `.ncm` 旁边，把输出文件夹选成 `.ncm` 所在的那个文件夹即可。
- 不同来源的文件会汇到同一个输出文件夹：子路径和文件名都相同的输出视为同名文件，默认跳过（「已跳过」），需要时右键「重新转换（覆盖）」。
- **覆盖已存在的同名文件**：默认跳过并标记为「已跳过」。
- **成功后把 .ncm 原文件移到废纸篓**：默认保留原文件。
- **添加后自动开始转换**。
- **写入标题 / 艺术家 / 专辑 / 封面**：标签来自 NCM 内嵌的元数据（网易云的 FLAC 本身不带标签，直接解密出来的文件在播放器里会显示「未知标题」，所以默认写入）。只替换标题 / 艺术家 / 专辑 / 封面 / 注释，音频内部已有的其他标签（音轨号、风格等）保留；NCM 里没有封面时保留音频内部原有的封面。
- **NCM 内无封面时联网下载封面**（默认关闭）：网易云 3.x 部分版本下载的 ncm 不再内嵌封面，只在元数据里留一个 `albumPic` 地址。开启后按该地址从网易服务器（`p*.music.126.net`）获取封面并写入；只接受 JPEG / PNG，最大 15 MB，超时 15 秒，失败不影响转换，结果行会提示原因。关闭时不访问网络。
- **转换后完整解码校验**：用 AVFoundation 把输出文件完整解码一遍，核对帧数；耗时约 1 秒/首。

容错：NCM 里的元数据解不出来（文件损坏）不影响音频，标题退回文件名并在列表里给出提示；NCM 既无元数据也无封面时不改动音频内部自带的标签。强制退出留下的临时文件会在下次启动时自动清理；转换中退出会先确认。

## 从源码构建

环境：macOS 14+，Xcode 16+（或 Command Line Tools）。

**方式一：Xcode**

```bash
open molt.xcodeproj      # 选中 molt scheme，⌘R 运行；⌘B 构建
```

首次使用 Xcode 需要装好附加组件（含许可）：`sudo xcodebuild -runFirstLaunch`。

**方式二：命令行脚本（不依赖 Xcode，仅 Command Line Tools）**

```bash
Scripts/build_app.sh --install   # 构建 + 安装到 /Applications/molt.app（会先退出正在运行的 molt）
```

脚本用 `swiftc` 直接编译 `molt/` 下的源码、组装 `.app`、生成图标并 ad-hoc 签名，约 30 秒，产物 `build/molt.app`。不加 `--install` 则只构建，可自行 `cp -R build/molt.app /Applications/`。产物是通用二进制（Apple Silicon + Intel），只构建本机架构可加 `TARGET=arm64-apple-macos14.0`。Xcode 的 Debug 构建只包含当前机器架构，Release 构建是通用二进制。

macOS 上 `.app` 本身就是可安装的程序，不需要再打包：复制到「应用程序」即完成安装。本机构建的产物没有 quarantine 标记，直接能打开；拷到别的 Mac 时首次需右键 → 打开（或 `xattr -dr com.apple.quarantine molt.app`）。要做成压缩包分发可以 `ditto -c -k --keepParent build/molt.app molt.zip` 或 `hdiutil create -volname molt -srcdir build/molt.app -ov -format UDZO molt.dmg`。建议只保留一份（/Applications 里的），Xcode ⌘R 跑的实例和 `build/` 里的副本在系统看来是不同的应用，同时开着会让「打开方式」和单实例判断混乱。

### 命令行 / 回归测试工具

```bash
DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun swiftc -O \
  molt/Core/*.swift molt/Model/*.swift Scripts/core-cli/main.swift -o build/ncmcli

build/ncmcli probe  a.ncm                      # 打印元数据、格式、音频参数
build/ncmcli convert --raw a.ncm /tmp/a.flac   # 仅解密，不写标签
build/ncmcli convert a.ncm /tmp/a-tagged.flac  # 完整流程（与 App 一致）
build/ncmcli convert --remote-cover a.ncm /tmp/a.flac  # NCM 无封面时联网下载封面（对应设置里的开关）
build/ncmcli batch --dry 音乐文件夹 文件.ncm     # 预览 App 的输出布局（默认 ~/Music/molt，文件或文件夹都可以）
build/ncmcli batch --out-dir=/tmp/out 音乐文件夹   # 指定输出文件夹；--overwrite 覆盖同名文件
CFFIXED_USER_HOME=/tmp/h build/ncmcli batch 音乐文件夹  # 把「 home」指到别处测试，不碰真实的 ~/Music
```

`Scripts/make_test_ncm.py` 可以把任意音频打包成 `.ncm`，用于生成 MP3/ID3 测试用例。

## 工作原理

NCM 容器布局（均为小端）：

```
"CTENFDAM" | 2 字节 | key_len u32 | key_data | meta_len u32 | meta_data | crc32 | 1 字节
| cover_frame_len u32 | image_len u32 | 封面图 | 填充 | 加密音频
```

1. `key_data` 逐字节 XOR `0x64` → AES-128-ECB（固定 core key）解密 → 去填充 → 去掉前缀 `neteasecloudmusic`，得到 RC4 密钥。
2. 用密钥生成 256 字节的 S-盒密钥流，对音频逐字节 XOR（网易云的"RC4"变体：密钥流固定、不滚动）。
3. `meta_data` 逐字节 XOR `0x63` → 去掉 `163 key(Don't modify):` 前缀 → base64 → AES-128-ECB（modify key）解密 → 去掉 `music:` 前缀 → JSON（标题、艺术家、专辑、格式、码率、时长…）。
4. 根据输出文件头（`fLaC` / `ID3` / `0xFF Ex`）判断真实格式，写到临时文件：
   - FLAC：重写元数据块，插入 `VORBIS_COMMENT`（TITLE / ARTIST / ALBUM / COMMENT）和 `PICTURE`（封面），音频帧原样复制。
   - MP3：解析已有 ID3v2 标签，替换 TIT2 / TPE1 / TALB / APIC / COMM 帧，保留其他帧，音频原样复制。
5. 校验后替换为目标文件名，清理临时文件；原 `.ncm` 默认保留。

实现与 `ncmdump` 的解密逻辑逐字节对齐（解密结果与 Python 参考实现输出完全一致）。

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
    Converter.swift         转换流程、选项、校验
  Model/
    ConversionItem.swift    单个任务的状态与展示信息
    ConversionStore.swift   任务列表、批量处理、选项持久化
  Views/
    ContentView.swift       主窗口、拖放、工具栏、底部栏
    ItemRow.swift           列表行
    SettingsView.swift      设置窗口
  Assets.xcassets/          图标、强调色
Configuration/Info.plist    文档类型（.ncm）、UTI 声明
Scripts/
  build_app.sh              命令行构建 .app（--install 安装到 /Applications）
  make_icon.swift           生成应用图标
  make_test_ncm.py          生成测试用 .ncm
  core-cli/main.swift       命令行工具
```

## 已知限制

- 只处理 `.ncm`（网易云客户端下载格式）；QQ 音乐的 `.qmc*`、`.mflac` 等不支持。
- 内部音频为 FLAC 或 MP3 时可写标签；其他格式（极少见）会原样解密输出，不加标签。
- 需要 macOS 14 或更高版本（唯一用到的新 API 是 Swift 的 `@Observable` / Observation 框架；要支持 macOS 13 得换回 `ObservableObject`）。Apple Silicon 与 Intel（含 Rosetta）都可用。
- 自行分发给他人的话需要 Developer ID 签名并公证，否则对方要在「隐私与安全性」里放行；自己本机使用没有这个问题。若将来开启 App Sandbox 分发，还需添加 `com.apple.security.network.client` 权限，远程封面才能联网。
- 远程封面依赖网易服务器（`albumPic` 地址可能失效，返回 404 时只提示、不中断）；参考实现 ncmdump-go 的做法，未做本地缓存。请求走独立的临时会话（不带 cookie、不写缓存），单个请求空闲超时 15 秒、总时长上限 30 秒。
