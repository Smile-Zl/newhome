import MediaPlayer

/// 控制音乐：放、停、下一首、上一首、现在放的是什么，从她的资料库里按歌手、歌名、专辑挑着放。
/// 用的是手机自带的「音乐」App（她资料库里的歌；Apple Music 订阅里加进资料库的也算）
extension Home {
    func music(_ d: [String: Any]) async -> String {
        let player = MPMusicPlayerController.systemMusicPlayer
        switch d["action"] as? String ?? "" {
        case "pause": player.pause(); return "停了"
        case "resume": player.play(); return "接着放了"
        case "next": player.skipToNextItem(); return "下一首：" + Home.playing(player)
        case "previous": player.skipToPreviousItem(); return "上一首：" + Home.playing(player)
        case "now": return player.playbackState == .playing ? "正在放：" + Home.playing(player) : "现在没在放歌" + (player.nowPlayingItem == nil ? "" : "（停在：\(Home.playing(player))）")
        case "play":
            let words = (d["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard await Home.libraryOK() else { return "对方没允许新家读取音乐资料库，可以在 设置 → 隐私与安全性 → 媒体与 Apple Music 里打开" }
            let items = Home.find(words)
            guard !items.isEmpty else { return words.isEmpty ? "资料库里没有歌" : "资料库里没找到「\(words)」相关的歌" }
            let list = (d["shuffle"] as? Bool ?? true) ? items.shuffled() : items
            player.setQueue(with: MPMediaItemCollection(items: Array(list.prefix(100))))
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
        case .notDetermined: return await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        default: return false
        }
    }

    /// 按歌手、歌名、专辑找；不写就是全部
    static func find(_ words: String) -> [MPMediaItem] {
        let all = MPMediaQuery.songs().items ?? []
        guard !words.isEmpty else { return all }
        let w = words.lowercased()
        return all.filter { i in [i.artist, i.title, i.albumTitle, i.albumArtist, i.genre].contains { ($0 ?? "").lowercased().contains(w) } }
    }
}
