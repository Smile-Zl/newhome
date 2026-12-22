import SwiftUI

/// 便签那块的样子：卡片（跟别的块一样的底）、便利贴、横线、方格、撕边、活页。纸能换颜色，上边能贴一条胶带
struct NoteFace: View {
    nonisolated static let styles: [(key: String, name: String)] = [("card", "卡片"), ("sticky", "便利贴"), ("lined", "横线"), ("grid", "方格"), ("torn", "撕边"), ("loose", "活页")]
    let slab: Slab
    @Environment(\.dynamicTypeSize) private var size
    @State private var one: CGFloat = 0      // 一行字多高、两行字多高：横线照着真排出来的行距画，字才落在线上
    @State private var two: CGFloat = 0
    static let gap: CGFloat = 5

    var body: some View {
        if slab.style == nil {
            words.padding(.horizontal, 16).padding(.vertical, tight ? 8 : 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
                .modifier(Plate(on: Slabs.plated(slab)))
                .overlay { GeometryReader { g in TapeStrip(color: slab.tape, size: g.size) }.allowsHitTesting(false) }
        } else {
            let sheet = NoteFace.sheet(slab)
            GeometryReader { g in
                let tall = g.size.height > 110, pad = NoteFace.pad(slab.style, tall: tall)
                ZStack(alignment: .topLeading) {
                    NotePaper(style: slab.style ?? "", sheet: sheet, size: g.size, top: pad.top + one, pitch: two - one)
                    words.foregroundStyle(PhotoFace.pen(sheet).color)
                        .padding(pad)
                        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                        .clipped()
                }
                .overlay(alignment: .topLeading) { TapeStrip(color: slab.tape, size: g.size) }
            }
            .background { ruler }
        }
    }

    /// 字离纸边多远：横线让开左边那道红线，活页让开上面的孔，便利贴让开上面涂胶的那一截
    nonisolated static func pad(_ style: String?, tall: Bool) -> EdgeInsets {
        switch style ?? "" {
        // 一格高的：上下留白收到最少，字调大了也放得下一行
        case "lined": EdgeInsets(top: tall ? 13 : 8, leading: 36, bottom: tall ? 8 : 0, trailing: 12)
        case "loose": EdgeInsets(top: tall ? 32 : 22, leading: 16, bottom: tall ? 8 : 0, trailing: 14)
        case "sticky": EdgeInsets(top: tall ? 32 : 10, leading: 16, bottom: tall ? 16 : 4, trailing: 14)
        case "torn": EdgeInsets(top: tall ? 15 : 9, leading: 16, bottom: tall ? 14 : 4, trailing: 14)
        default: EdgeInsets(top: tall ? 15 : 9, leading: 16, bottom: tall ? 10 : 2, trailing: 14)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s).font(.ui(.body)).lineSpacing(NoteFace.gap).typesettingLanguage(Locale.Language(identifier: "zh-Hans"))      // 按中文排：一行里只有数字、英文时行距也不变
    }

    /// 一格高的，字号又开到了辅助功能那几档：一行都放不下，留白收一收、字缩到放得下
    private var tight: Bool { slab.h == 1 && size.isAccessibilitySize }

    private var words: some View {
        Group { if let t = slab.text, !t.isEmpty { line(t) } else { line(String(localized: "便签")).opacity(0.35) } }
            .minimumScaleFactor(tight ? 0.4 : 1)
    }

    /// 看不见的一行、两行字：量出行高和行距
    private var ruler: some View {
        ZStack {
            line("国").fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { one = $0 }
            line("国\n国").fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { two = $0 }
        }
        .hidden().accessibilityHidden(true)
    }

    /// 纸的颜色：自己挑的，没挑按样式来
    nonisolated static func sheet(_ s: Slab) -> RGB {
        s.paper.flatMap { RGB($0) } ?? RGB(["sticky": "#FBE38E", "lined": "#FFFDF7", "grid": "#FBF8EF", "torn": "#EAD9BC", "loose": "#FFFEFA"][s.style ?? ""] ?? "#FFFFFF") ?? .white
    }
}

/// 一张便签纸，不带字。top：头一行字的底在哪，pitch：行距（没给就按大小估，小样用）
struct NotePaper: View {
    let style: String
    let sheet: RGB
    let size: CGSize
    var top: CGFloat = 0
    var pitch: CGFloat = 0

    var body: some View {
        let m = min(size.width, size.height), small = m < 60, dark = PhotoFace.pen(sheet) == .white      // 深色的纸：线用浅的
        let step = pitch > 8 ? pitch : m * 0.2, from = pitch > 8 ? top + 2 : m * 0.3
        ZStack(alignment: .topLeading) {
            switch style {
            case "sticky":
                Ellipse().fill(.black.opacity(0.22)).frame(width: size.width * 0.8, height: m * 0.1).blur(radius: small ? 1.5 : 5)      // 翘起来的右下角底下那点影子
                    .offset(x: size.width * 0.14, y: size.height - m * 0.12)
                Curl().fill(sheet.color)
                    .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.035)).frame(height: size.height > 110 || small ? m * 0.15 : 0) }      // 背面有胶的那一截
            case "lined":
                RoundedRectangle(cornerRadius: small ? 2 : 5).fill(sheet.color)
                    .overlay { Rules(from: from, step: step).stroke(dark ? Color.white.opacity(0.22) : Color(red: 0.45, green: 0.6, blue: 0.76).opacity(0.5), lineWidth: small ? 0.6 : 1) }
                    .overlay(alignment: .leading) { Rectangle().fill(Color(red: 0.88, green: 0.42, blue: 0.42).opacity(0.6)).frame(width: small ? 0.8 : 1.2).padding(.leading, small ? m * 0.16 : 26) }
                    .clipShape(.rect(cornerRadius: small ? 2 : 5))
            case "grid":
                RoundedRectangle(cornerRadius: small ? 2 : 5).fill(sheet.color)
                    .overlay { Squares(step: small ? m * 0.13 : 13).stroke(dark ? Color.white.opacity(0.16) : Color(red: 0.55, green: 0.53, blue: 0.44).opacity(0.28), lineWidth: small ? 0.5 : 0.8) }
                    .clipShape(.rect(cornerRadius: small ? 2 : 5))
            case "torn":
                Torn().fill(.white).offset(y: small ? 1.2 : 2.5)      // 撕开的毛边露出里面的白
                Torn().fill(sheet.color)
            case "loose":
                Punched().fill(sheet.color, style: FillStyle(eoFill: true))
                Rules(from: from, step: step, inset: small ? m * 0.12 : 14, until: size.height - (small ? m * 0.1 : 10))
                    .stroke(dark ? Color.white.opacity(0.3) : Color.black.opacity(0.2), style: StrokeStyle(lineWidth: small ? 0.6 : 1, dash: small ? [1.5, 2] : [2, 3]))
            default:
                RoundedRectangle(cornerRadius: small ? 10 : 22, style: .continuous).fill(sheet.color)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .compositingGroup()
        .shadow(color: .black.opacity(0.16), radius: small ? 2 : 6, y: small ? 1 : 3)
    }
}

/// 一行行的横线
private nonisolated struct Rules: Shape {
    var from: CGFloat
    var step: CGFloat
    var inset: CGFloat = 0
    var until = CGFloat.infinity
    func path(in r: CGRect) -> Path {
        var p = Path(), y = r.minY + from
        while step > 1, y < min(r.maxY - 2, until) {
            p.move(to: CGPoint(x: r.minX + inset, y: y))
            p.addLine(to: CGPoint(x: r.maxX - inset, y: y))
            y += step
        }
        return p
    }
}

/// 小方格
private nonisolated struct Squares: Shape {
    var step: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard step > 1 else { return p }
        for x in stride(from: r.minX + step * 0.7, to: r.maxX, by: step) { p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY)) }
        for y in stride(from: r.minY + step * 0.7, to: r.maxY, by: step) { p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y)) }
        return p
    }
}

/// 便利贴：右下角翘起来一点
private nonisolated struct Curl: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) * 0.09
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - k))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - k * 0.1), control: CGPoint(x: r.minX + r.width * 0.62, y: r.maxY + k * 0.1))
        p.closeSubpath()
        return p
    }
}

/// 下边是撕开的。高低是定死的一串，每次画都一样，不会抖
private nonisolated struct Torn: Shape {
    private static let teeth: [CGFloat] = [0.2, 0.75, 0.35, 0.9, 0.1, 0.55, 0.3, 0.8, 0.45, 1, 0.25, 0.6, 0.15, 0.7, 0.4, 0.85]
    func path(in r: CGRect) -> Path {
        let m = min(r.width, r.height), deep = max(m * 0.05, 2), n = max(Int(r.width / max(m * 0.055, 3)), 6)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        for i in 0...n { p.addLine(to: CGPoint(x: r.maxX - r.width * CGFloat(i) / CGFloat(n), y: r.maxY - deep * Torn.teeth[i % Torn.teeth.count])) }
        p.closeSubpath()
        return p
    }
}

/// 活页纸：上边一排圆孔，孔是镂空的
private nonisolated struct Punched: Shape {
    func path(in r: CGRect) -> Path {
        guard r.width > 2, r.height > 2 else { return Path(r) }      // 还没排好、零大小：别拿零去除
        let m = min(r.width, r.height), small = m < 60, hole = small ? m * 0.07 : 10, n = max(Int(r.width / (small ? m * 0.19 : 28)), 3)
        var p = Path(roundedRect: r, cornerRadius: small ? 5 : 10, style: .continuous)
        for i in 0..<n {
            let x = r.minX + r.width * (CGFloat(i) + 0.5) / CGFloat(n)
            p.addEllipse(in: CGRect(x: x - hole / 2, y: r.minY + (small ? m * 0.07 : 9), width: hole, height: hole))
        }
        return p
    }
}

/// 便签的样式：一排小样，点哪个换哪个
struct NoteStyles: View {
    @Binding var slab: Slab
    var body: some View {
        HStack(spacing: 4) {
            ForEach(NoteFace.styles, id: \.key) { key, name in
                let on = (slab.style ?? "card") == key
                let title = String(localized: String.LocalizationValue(name))
                Button {
                    guard !on else { return }
                    slab.style = key == "card" ? nil : key
                    slab.paper = nil      // 纸的颜色回到这种样式平常的样子
                } label: {
                    VStack(spacing: 6) {
                        NotePaper(style: key, sheet: key == "card" ? .white : NoteFace.sheet(Slab(kind: .note, style: key)), size: CGSize(width: 38, height: 38))
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.tint, lineWidth: on ? 2 : 0) }
                        Text(title).font(.ui(.caption2)).foregroundStyle(on ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("便签样式." + name)
            }
        }
        .padding(.vertical, 4)
    }
}
