// 命令行测试工具：编译 Core 代码并直接驱动，方便回归测试。
//   ncmcli probe <file.ncm>
//   ncmcli cover <file.ncm> <out.jpg>
//   ncmcli convert --raw <file.ncm> <out.flac|mp3>
//   ncmcli convert [--no-tags] [--no-verify] [--overwrite] [--no-remote-cover] [--no-remote-track] <file.ncm> <output-file>
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

var flags: Set<String> = []
var positional: [String] = []
/// 可接受的选项（--out-dir=<dir> 按等号前的部分判断）。拼错直接退出：联网默认开启后，
/// 一个被静默忽略的 --no-remote-xxx 会让「想离线」变成「照样联网」
let knownFlags: Set<String> = ["--raw", "--no-tags", "--no-verify", "--overwrite", "--no-remote-cover", "--no-remote-track", "--dry", "--out-dir"]
for a in CommandLine.arguments.dropFirst() {
    if a.hasPrefix("--") {
        let key = String(a.prefix(while: { $0 != "=" }))
        guard knownFlags.contains(key) else { fputs("error: unknown option \(a)\n", stderr); usage() }
        flags.insert(a)
    } else { positional.append(a) }
}

func usage() -> Never {
    print("""
    usage:
      ncmcli probe <file.ncm>
      ncmcli cover <file.ncm> <out.jpg>
      ncmcli convert --raw <file.ncm> <out.flac|mp3>
      ncmcli convert [--no-tags] [--no-verify] [--overwrite] [--no-remote-cover] [--no-remote-track] <file.ncm> <output-file>
      ncmcli batch [--dry] [--overwrite] [--out-dir=<dir>] <folder|file>...   # 模拟 App 的输出布局（默认 ~/Music/molt）
    """)
    exit(2)
}

func fileURL(_ p: String) -> URL { URL(filePath: p, directoryHint: .notDirectory) }

func printProbe(_ url: URL) throws {
    let reader = try NCMReader(url: url)
    let info = reader.info
    print("file: \(url.lastPathComponent)")
    print("format: \(reader.detectedFormat) (metadata says: \(info.format))")
    print("title: \(info.title)")
    print("artist: \(info.artistLine)")
    print("album: \(info.album)")
    print("bitrate: \(info.bitrate.map(String.init) ?? "-")  durationMS: \(info.durationMS.map(String.init) ?? "-")")
    print("musicId: \(info.musicID.map(String.init) ?? "-")  albumId: \(info.albumID.map(String.init) ?? "-")")
    print("audioLength: \(reader.audioLength)  cover: \(reader.cover?.count ?? 0) bytes  metadataFailed: \(reader.metadataFailed)")
    if let p = reader.properties {
        print("streamInfo: \(p.sampleRate) Hz, \(p.channels) ch, \(p.bitsPerSample) bit, \(p.totalSamples) samples, \(p.duration ?? 0) s")
    }
}

do {
    switch positional.first {
    case "probe":
        guard positional.count == 2 else { usage() }
        try printProbe(fileURL(positional[1]))
        // 旁边有同名 flac 时顺便完整解码一次（开发期自检用）
        let flac = fileURL(positional[1]).deletingPathExtension().appendingPathExtension("flac")
        if FileManager.default.fileExists(atPath: flac.path) {
            let t0 = Date()
            let frames = try AudioVerifier.decodedFrameCount(at: flac)
            print("decodedFrames(同名 flac): \(frames) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
        }

    case "cover":
        guard positional.count == 3 else { usage() }
        let reader = try NCMReader(url: fileURL(positional[1]))
        guard let cover = reader.cover else { print("no cover"); exit(1) }
        try cover.write(to: fileURL(positional[2]))
        print("wrote \(cover.count) bytes")

    case "convert":
        guard positional.count == 3 else { usage() }
        let src = fileURL(positional[1])
        let dst = fileURL(positional[2])
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        let reader = try NCMReader(url: src)
        let progress: (Double) -> Void = { p in
            print(String(format: "\r  %.0f%%", p * 100), terminator: "")
            fflush(stdout)
        }
        if flags.contains("--raw") {
            try reader.writeDecryptedAudio(to: dst, progress: progress)
            print("\nraw audio written: \(dst.path)")
            exit(0)
        }
        let options = ConversionOptions(
            outputFolder: dst.deletingLastPathComponent(),
            overwrite: true,
            embedTags: !flags.contains("--no-tags"),
            deepVerify: !flags.contains("--no-verify"),
            trashOriginal: false,
            autoStart: false,
            remoteCover: !flags.contains("--no-remote-cover"),
            remoteTrack: !flags.contains("--no-remote-track")
        )
        // NCM 没有内嵌封面时按元数据地址下载（模拟 App 的「联网下载封面」开关）
        var remoteCover: Data? = nil
        if options.embedTags, options.remoteCover, reader.cover == nil, let pic = reader.info.albumPicURL {
            let t0 = Date()
            do {
                remoteCover = try CoverFetcher.fetchSync(pic)
                print("cover: downloaded \(remoteCover!.count) bytes from \(pic.absoluteString) in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
            } catch {
                print("cover: download FAILED from \(pic.absoluteString): \(error.localizedDescription)")
            }
        }
        // 模拟 App 的「联网补全曲目序号」开关：按 albumId 查一次，按 musicId 取序号
        var remoteTrack: TrackNumber? = nil
        if options.embedTags, options.remoteTrack, let albumID = reader.info.albumID, let musicID = reader.info.musicID {
            let t0 = Date()
            do {
                remoteTrack = try TrackFetcher.fetchSync(albumID: albumID)[musicID]
                print("track: \(remoteTrack.map(String.init(describing:)) ?? "musicId \(musicID) not in album \(albumID)") in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
            } catch {
                print("track: query FAILED for album \(albumID): \(error.localizedDescription)")
            }
        }
        let expected = Converter.outputURL(for: src, format: reader.detectedFormat, options: options)
        if expected.standardizedFileURL != dst.standardizedFileURL, fm.fileExists(atPath: expected.path) {
            try fm.removeItem(at: expected)
        }
        let outcome = try Converter.convert(url: src, options: options, remoteCover: remoteCover, remoteTrack: remoteTrack, progress: progress)
        print("")
        switch outcome {
        case .done(let out, let tagsEmbedded, let warning):
            var finalURL = out
            if out.standardizedFileURL != dst.standardizedFileURL {
                try fm.moveItem(at: out, to: dst)
                finalURL = dst
            }
            let size = (try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            print("done tags=\(tagsEmbedded) size=\(size) → \(dst.path)" + (warning.map { "  ⚠︎ \($0)" } ?? ""))
        case .skipped(let reason):
            print("skipped: \(reason)")
            exit(1)
        }

    case "batch":
        // batch [--dry] [--overwrite] [--out-dir=<dir>] <folder|file>...：模拟 App 里「添加文件夹 / 添加文件」的输出布局；不联网
        guard positional.count >= 2 else { usage() }
        func flagValue(_ key: String) -> String? {
            guard let f = flags.first(where: { $0.hasPrefix(key + "=") }) else { return nil }
            return String(f.dropFirst(key.count + 1))
        }
        let bopts = ConversionOptions(outputFolder: flagValue("--out-dir").map { URL(filePath: $0, directoryHint: .isDirectory) },
                                      overwrite: flags.contains("--overwrite"), embedTags: true, deepVerify: false,
                                      trashOriginal: false, autoStart: false, remoteCover: false, remoteTrack: false)   // 下面不传 remote 数据，显式写 false 免得看起来会联网
        print("output folder: \(bopts.resolvedOutputFolder.path)")
        let files = positional.dropFirst().map(fileURL).flatMap { ConversionStore.expand($0) }.sorted { $0.url.path < $1.url.path }
        for f in files {
            let r = try NCMReader(url: f.url)
            let out = Converter.outputURL(for: f.url, format: r.detectedFormat, root: f.root, options: bopts)
            print("  \(f.url.path)  →  \(Converter.displayPath(output: out, source: f.url, root: f.root, options: bopts))")
            if !flags.contains("--dry") {
                let o = try Converter.convert(url: f.url, root: f.root, options: bopts) { _ in }
                if case .skipped(let reason) = o { print("    skipped: \(reason)") }
            }
        }
        print("\(files.count) file(s)")

    default:
        usage()
    }
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
