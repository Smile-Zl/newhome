import MediaPlayer

/// 控制音乐：放、停、下一首、上一首、现在放的是什么，从她的资料库里按歌手、歌名、专辑挑着放。
/// 用的是手机自带的「音乐」App（她资料库里的歌；Apple Music 订阅里加进资料库的也算）
extension Home {
    func music(_ d: [String: Any]) async -> String {
        let player = MPMusicPlayerController.systemMusicPlayer
        switch d["action"] as? String ?? "" {
        case "pause": player.pause(); return "停了"
        case "resume":
            guard player.nowPlayingItem != nil else { return "现在没有可以接着放的歌，可以说想听什么" }
            player.play(); return "接着放了：" + Home.playing(player)
        case "next", "previous":      // 等到真的换了再说：刚切的那一下，系统报的还是上一首，或者空着
            let next = d["action"] as? String == "next", was = Home.playing(player), spot = player.indexOfNowPlayingItem
            func moved() -> Bool { player.nowPlayingItem != nil && (Home.playing(player) != was || player.indexOfNowPlayingItem != spot) }
            if next { player.skipToNextItem() } else { player.skipToPreviousItem() }
            for _ in 0..<8 where player.nowPlayingItem == nil || Home.playing(player) == was { try? await Task.sleep(for: .milliseconds(200)) }
            guard player.nowPlayingItem != nil else { return next ? "没切成：后面没有歌了" : "没切成：前面没有歌了" }
            return (moved() ? next ? "下一首：" : "上一首：" : "没切成，还是：") + Home.playing(player)
        case "now": return player.playbackState == .playing ? "正在放：" + Home.playing(player) : "现在没在放歌" + (player.nowPlayingItem == nil ? "" : "（停在：\(Home.playing(player))）")
        case "play":
            let words = (d["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard await Home.libraryOK() else { return "对方没允许 Yowo 读取音乐资料库，可以在 设置 → 隐私与安全性 → 媒体与 Apple Music 里打开" }
            let items = Home.find(words)
            guard !items.isEmpty else { return words.isEmpty ? "资料库里没有歌" : "资料库里没找到「\(words)」相关的歌" }
            let list = (d["shuffle"] as? Bool ?? true) ? items.shuffled() : items
            player.shuffleMode = .off      // 顺序由这里定，不沿用音乐 App 里的随机
            player.setQueue(with: MPMediaItemCollection(items: Array(list.prefix(100))))
            let ready = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in player.prepareToPlay { @Sendable e in c.resume(returning: e == nil) } }
            guard ready else { return "没放成：这些歌暂时无法播放（可能需要先下载或联网）" }
            if Task.isCancelled { return "停下了" }
            player.play()
            return "放了 \(min(list.count, 100)) 首" + (words.isEmpty ? "" : "「\(words)」相关的") + "，第一首：" + Home.playing(player)
        default: return "action 只能是 play、pause、resume、next、previous、now"
        }
    }

    static func playing(_ p: MPMusicPlayerController) -> String {
        guard let i = p.nowPlayingItem else { return "（没有）" }
        return "《\(i.title ?? "未知")》" + (i.artist.map { " · " + $0 } ?? "")
    }

    static func libraryOK() async -> Bool {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized: return true
        case .notDetermined: return await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { @Sendable s in c.resume(returning: s == .authorized) } }
        default: return false
        }
    }

    /// 按歌手、歌名、专辑找；写了几个词（「周杰伦 晴天」）就要都对得上；不写就是全部
    static func find(_ words: String) -> [MPMediaItem] {
        let all = MPMediaQuery.songs().items ?? []
        return Home.wanted(words).isEmpty ? all : all.filter { i in Home.sings([i.artist, i.title, i.albumTitle, i.albumArtist, i.genre], words) }
    }

    nonisolated static func wanted(_ words: String) -> [String] {
        Home.plainly(words).split { $0.isWhitespace || "，,、《》-·".contains($0) }.map(String.init)
    }
    nonisolated static func sings(_ about: [String?], _ words: String) -> Bool {
        let all = Home.plainly(about.compactMap { $0 }.joined(separator: "\n"))
        return all.contains(Home.plainly(words)) || Home.wanted(words).allSatisfy { all.contains($0) }
    }
    /// 大小写、重音、全角半角都不计较
    nonisolated private static func plainly(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
}
