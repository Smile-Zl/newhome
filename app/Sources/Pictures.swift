import SwiftUI
import PhotosUI
import Vision

/// 图：她发的图存在 chats/pictures/，跟着备份走。发给模型前缩到长边 1600、JPEG
extension Home {
    var pictureDir: URL { shelf.home.appending(path: "pictures") }

    /// 存一张，回文件名；读不出、存不下就算了
    func keepPicture(_ data: Data) -> String? {
        guard let img = UIImage(data: data), let small = Home.shrink(img).jpegData(compressionQuality: 0.8) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
            try small.write(to: pictureDir.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch { return nil }
    }

    func picture(_ name: String) -> Data? {
        guard Hold.ok(String(name.dropLast(4))), name.hasSuffix(".jpg") else { return nil }      // 只认自己起的名字
        return try? Data(contentsOf: pictureDir.appending(path: name))
    }

    nonisolated static func shrink(_ img: UIImage, to side: CGFloat = 1600) -> UIImage {
        let s = img.size, long = max(s.width, s.height)
        guard long > side else { return img }
        let k = side / long, size = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// 还发着的图里还没认过字的，认一遍（手机自己认，不联网）
    func readPictures() async {
        for b in live() where b.mine && !b.pictures.isEmpty && b.sight.isEmpty {
            var got: [String] = []
            for (i, name) in b.pictures.enumerated() {
                guard let d = picture(name) else { continue }
                let t = await Task.detached { Home.letters(d) }.value
                got.append(b.pictures.count > 1 ? "第\(i + 1)张：" + (t.isEmpty ? "（没有字）" : t) : t)
            }
            b.sight = got.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if b.sight.isEmpty { b.sight = "（没认出字）" }
        }
    }

    nonisolated static func letters(_ data: Data) -> String {
        guard let cg = UIImage(data: data)?.cgImage else { return "" }
        let ask = VNRecognizeTextRequest()
        ask.recognitionLevel = .accurate
        ask.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        ask.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cg).perform([ask])
        return (ask.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").prefix(3000).description
    }

    /// 她说这句的时间，写在这句前面给 AI 看
    nonisolated static func stamp(_ d: Date) -> String {
        d.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().weekday(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

/// 聊天里她发的图：小方块排着，点开看大的
struct PictureStrip: View {
    @Environment(Home.self) private var home
    let names: [String]
    @State private var open: String?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(names, id: \.self) { n in
                if let d = home.picture(n), let img = UIImage(data: d) {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: names.count == 1 ? 180 : 96, height: names.count == 1 ? 180 : 96)
                        .clipShape(.rect(cornerRadius: 14))
                        .contentShape(.rect(cornerRadius: 14))
                        .onTapGesture { open = n }
                        .accessibilityLabel("图片")
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
        .fullScreenCover(item: Binding { open.map(Shown.init) } set: { open = $0?.id }) { s in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let d = home.picture(s.id), let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity) }
                Button(role: .close) { open = nil }.padding()
            }
        }
    }

    private struct Shown: Identifiable { let id: String }
}

/// 输入框上面待发的图
struct PendingPictures: View {
    @Binding var picked: [Data]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(picked.indices, id: \.self) { i in
                    if let img = UIImage(data: picked[i]) {
                        Image(uiImage: img).resizable().scaledToFill().frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 12))
                            .overlay(alignment: .topTrailing) {
                                Button { picked.remove(at: i) } label: { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6)) }
                                    .buttonStyle(.plain).padding(3).accessibilityLabel("不发这张")
                            }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10)
        }
        .scrollIndicators(.hidden)
    }
}
