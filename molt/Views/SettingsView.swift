import SwiftUI

struct SettingsView: View {
    @Environment(ConversionStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section("输出") {
                Toggle("输出到指定文件夹", isOn: Binding(
                    get: { store.options.outputFolder != nil },
                    set: { on in
                        // 面板是模态的，不能在视图更新过程中直接弹；取消选择时 store 会重新赋值 nil 以刷新开关
                        if on {
                            DispatchQueue.main.async { store.chooseOutputFolder() }
                        } else {
                            store.options.outputFolder = nil
                        }
                    }
                ))
                HStack {
                    Text((store.options.outputFolder ?? ConversionOptions.defaultOutputFolder).path)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    if store.options.outputFolder != nil {
                        Button("更改…") { store.chooseOutputFolder() }
                    }
                }
                .padding(.leading, 20)
                Text("转换结果统一放到这个文件夹（默认是访达「音乐」下的 molt）。添加文件夹时，结果放到与该文件夹同名的子文件夹并保留内部目录结构（如 文件夹名/歌手/专辑/x.flac）；单个添加的文件直接放在文件夹下；原 .ncm 不动。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                Toggle("覆盖已存在的同名文件", isOn: $store.options.overwrite)
                Toggle("成功后把 .ncm 原文件移到废纸篓", isOn: $store.options.trashOriginal)
            }

            Section("处理") {
                Toggle("添加后自动开始转换", isOn: $store.options.autoStart)
                Toggle("写入标题 / 艺术家 / 专辑 / 封面", isOn: $store.options.embedTags)
                Toggle("NCM 内无封面时联网下载封面", isOn: $store.options.remoteCover)
                    .disabled(!store.options.embedTags)
                Text("网易云 3.x 部分版本下载的 ncm 不再内嵌封面，只剩元数据里的地址。开启后按该地址从网易服务器获取封面；下载失败不影响转换。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                Toggle("联网补全曲目序号", isOn: $store.options.remoteTrack)
                    .disabled(!store.options.embedTags)
                Text("NCM 元数据里没有曲目序号和碟号。开启后按专辑 ID 从网易云接口查询（同一专辑只查一次）并写入；查询失败不影响转换，结果行会提示原因。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                Toggle("转换后完整解码校验（更慢，更稳）", isOn: $store.options.deepVerify)
            }

            Section("关于") {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                Text("NCM 是网易云音乐的加密容器。本工具只做解密与打标签，音频数据不重编码；转换结果与原文件解码后逐字节一致。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
