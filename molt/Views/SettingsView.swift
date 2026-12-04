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
                if let folder = store.options.outputFolder {
                    HStack {
                        Text(folder.path)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button("更改…") { store.chooseOutputFolder() }
                    }
                    .padding(.leading, 20)
                    Text("添加文件夹时按原有的子目录结构分类放入；单个添加的文件直接放在该文件夹下。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                } else {
                    HStack {
                        Text("添加文件夹时，结果集中放到该文件夹的子目录：")
                        TextField("已转换", text: $store.options.batchSubfolder)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                    }
                    .padding(.leading, 20)
                    Text("保留子目录结构（如 已转换/歌手/专辑/xxx.flac），原 .ncm 不动。留空则输出到每个 .ncm 旁；单个添加的文件始终输出在源文件旁。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                }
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
