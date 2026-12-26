import Contacts
import MessageUI
import SwiftUI

/// 通讯录里的一个人：只留打电话、发消息用得上的
nonisolated struct Person: Sendable, Equatable {
    nonisolated struct Way: Sendable, Equatable { var label: String; var value: String }

    var name: String
    var nick = ""
    var org = ""
    var phones: [Way] = []
    var mails: [Way] = []
    var born = ""

    /// 拨号只认数字和开头的加号
    /// 后面的分机（ext、转、#、逗号）不要：连着拨会拨错
    static func digits(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces).prefix { !$0.isLetter && !",;#".contains($0) }
        return String(s.enumerated().filter { $0.element.isNumber || ($0.offset == 0 && $0.element == "+") }.map(\.element))
    }
    /// 写的就是一个号码（不是名字）
    static func number(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.allSatisfy({ $0.isNumber || "+-() ".contains($0) }) else { return nil }
        let d = digits(t)
        return d.filter(\.isNumber).count >= 3 ? d : nil
    }

    /// 手机号排在前面
    var phone: Way? { phones.first { w in ["手机", "iPhone", "移动", "mobile"].contains { w.label.localizedCaseInsensitiveContains($0) } } ?? phones.first }

    var line: String {
        var s = "- " + name + (nick.isEmpty ? "" : "（\(nick)）") + (org.isEmpty ? "" : " · " + org)
        for p in phones { s += "\n  电话" + (p.label.isEmpty ? "" : "（\(p.label)）") + "：" + p.value }
        for m in mails { s += "\n  邮箱" + (m.label.isEmpty ? "" : "（\(m.label)）") + "：" + m.value }
        if !born.isEmpty { s += "\n  生日：" + born }
        return s
    }

    /// 家里人有好几种叫法：「我妈」「老妈」「母亲」说的是同一个人
    static let kin: [[String]] = [["妈妈", "妈", "老妈", "母亲", "娘", "Mom", "Mother", "Mum", "Mommy", "Mama"], ["爸爸", "爸", "老爸", "父亲", "爹", "Dad", "Father", "Daddy", "Papa"], ["老公", "丈夫", "先生", "Husband", "Hubby"], ["老婆", "妻子", "媳妇", "太太", "Wife"],
                                  ["爷爷", "祖父"], ["奶奶", "祖母"], ["外公", "姥爷"], ["外婆", "姥姥"], ["哥哥", "哥", "大哥"], ["姐姐", "姐", "大姐"], ["弟弟", "弟"], ["妹妹", "妹"],
                                  ["Grandpa", "Grandfather"], ["Grandma", "Grandmother", "Granny"], ["Brother", "Bro"], ["Sister", "Sis"]]

    /// 找谁要试的几种叫法：原样的在最前面
    static func calls(_ who: String) -> [String] {
        var w = who.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["我的", "我", "my ", "My "] where w.hasPrefix(p) && w.count > p.count { w = String(w.dropFirst(p.count)); break }
        return [w] + (kin.first { $0.contains { $0.caseInsensitiveCompare(w) == .orderedSame } } ?? []).filter { $0 != w }
    }

    /// 几分像：名字或昵称一模一样 3，开头对得上 2，里面有 1，单位里有也算 1，都不沾 0
    func score(_ w: String) -> Int {
        let w = w.lowercased(), all = [name, nick].map { $0.lowercased() }.filter { !$0.isEmpty }
        if w.isEmpty { return 0 }
        if all.contains(w) { return 3 }
        if w.count > 1, all.contains(where: { $0.hasPrefix(w) }) { return 2 }
        return w.count > 1 && (all + [org.lowercased()]).contains { $0.contains(w) } ? 1 : 0
    }

    /// 挑出最像的那几个：先按对方说的叫法找，没有才换别的叫法
    static func pick(_ all: [Person], _ who: String) -> [Person] {
        for w in calls(who) {
            let hit = all.map { ($0, $0.score(w)) }.filter { $0.1 > 0 }
            if let top = hit.map(\.1).max() { return hit.filter { $0.1 == top }.map(\.0) }
        }
        return []
    }
}

/// 通讯录、信息、邮件：都用系统自己的界面，发出去那一下由对方点
enum People {
    static var allowed: Bool { [.authorized, .limited].contains(CNContactStore.authorizationStatus(for: .contacts)) }

    static func ask() async -> Bool {
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined { _ = try? await CNContactStore().requestAccess(for: .contacts) }
        return allowed
    }

    @concurrent static func all() async -> [Person] {
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactMiddleNameKey, CNContactNicknameKey, CNContactOrganizationNameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactBirthdayKey]
        let r = CNContactFetchRequest(keysToFetch: keys.map { $0 as CNKeyDescriptor } + [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)])
        var out: [Person] = []
        try? CNContactStore().enumerateContacts(with: r) { c, _ in
            let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
            let say = { (l: String?) in l.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? "" }
            var p = Person(name: name, nick: c.nickname, org: name == c.organizationName ? "" : c.organizationName)
            p.phones = c.phoneNumbers.map { .init(label: say($0.label), value: $0.value.stringValue) }
            p.mails = c.emailAddresses.map { .init(label: say($0.label), value: $0.value as String) }
            if let b = c.birthday, let m = b.month, let d = b.day { p.born = (b.year.map { "\($0)年" } ?? "") + "\(m)月\(d)日" }
            out.append(p)
        }
        return out
    }

    /// 打开系统里别的地方（拨号、地图、别的 App）。没开着 Yowo 时系统不让
    static func open(_ link: String) async -> Bool {
        guard let u = URL(string: link), UIApplication.shared.applicationState == .active else { return false }
        return await UIApplication.shared.open(u)
    }

    /// 写好的信息、邮件：升一页系统的，等对方发出去或者关掉。不管怎么没的（点了发、点了取消、停下了、被别的页顶掉），都只回一次
    private final class Desk: NSObject, MFMessageComposeViewControllerDelegate, MFMailComposeViewControllerDelegate {
        var done: ((String) -> Void)?
        weak var page: UIViewController?
        func end(_ s: String) {
            guard let d = done else { return }
            done = nil
            page?.dismiss(animated: true)
            d(s)
        }
        nonisolated func messageComposeViewController(_ c: MFMessageComposeViewController, didFinishWith r: MessageComposeResult) {
            MainActor.assumeIsolated { end(r == .sent ? "对方点了发送，交给系统去发了" : r == .failed ? "信息没发成" : "对方没发，关掉了") }
        }
        nonisolated func mailComposeController(_ c: MFMailComposeViewController, didFinishWith r: MFMailComposeResult, error: (any Error)?) {
            MainActor.assumeIsolated { end(r == .sent ? "对方点了发送，交给系统去发了" : r == .saved ? "对方没发，存成了草稿" : r == .failed ? "邮件没发成" : "对方没发，关掉了") }
        }
    }
    private static var desk: Desk?      // 系统只弱引用它，得有人拿着

    private static func put(_ make: (Desk) -> UIViewController) async -> String {
        var top = Share.ready()
        for _ in 0..<12 where top == nil { try? await Task.sleep(for: .milliseconds(250)); top = Share.ready() }      // 别的页正在退：等一下
        guard let top, desk == nil, !Task.isCancelled else { return "这会儿打不开，没发。等对方关掉上面那一页再试" }
        let d = Desk()
        desk = d
        let page = make(d)
        page.isModalInPresentation = true      // 往下拉不会悄悄关掉：要点取消，才知道结果
        d.page = page
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                d.done = { s in desk = nil; c.resume(returning: s) }
                top.present(page, animated: true)
                Task {      // 没弹出来、或者被别的页一起收掉了：系统不会来说一声，自己看
                    try? await Task.sleep(for: .seconds(3))
                    while d.done != nil {
                        if page.presentingViewController == nil { d.end("那一页关掉了，没发") }
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
            }
        } onCancel: { Task { @MainActor in d.end("停下了，没发") } }
    }

    static func message(to: [String], _ text: String) async -> String {
        guard MFMessageComposeViewController.canSendText() else { return "这台设备发不了信息" }
        return await put { d in
            let v = MFMessageComposeViewController()
            v.recipients = to
            v.body = text
            v.messageComposeDelegate = d
            return v
        }
    }

    static func mail(to: [String], subject: String, _ text: String) async -> String {
        if MFMailComposeViewController.canSendMail() {
            return await put { d in
                let v = MFMailComposeViewController()
                v.setToRecipients(to)
                v.setSubject(subject)
                v.setMessageBody(text, isHTML: false)
                v.mailComposeDelegate = d
                return v
            }
        }
        // 没在系统「邮件」里登账号：交给默认的邮件 App
        var c = URLComponents()
        (c.scheme, c.path) = ("mailto", to.joined(separator: ","))
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: text)]
        guard let link = c.string, await open(link) else { return "手机上没有能发邮件的 App" }
        return "打开了邮件 App，内容写好了，发不发由对方点"
    }
}

extension Home {
    /// 已经打过、写过、拿出来过的：结果里没有通讯录和相册的内容，以后接着带，免得忘了做没做
    nonisolated static func sent(_ a: Act) -> Bool { a.name == "photos" && a.result.hasPrefix("放出来了") && !a.result.contains("\n") || a.name == "contact" && ["给「", "拨号", "打开了"].contains { a.result.hasPrefix($0) } }

    /// 对方没给权限、没让看：这一回合要让 AI 知道，不能写成「看过了」（它会当成真看到了，编一句）
    nonisolated static func barred(_ a: Act) -> Bool { ["对方没让", "对方没允许", "对方没开", "对方只让"].contains { a.result.hasPrefix($0) } || a.name.hasPrefix(Mcp.prefix) && !a.result.hasPrefix("〔MCP") }      // 外部工具：没回东西的（还没同意、关了、没连上）原话给它看

    /// 工具 contact：查通讯录、拨号、写信息和邮件
    func contact(_ d: [String: Any]) async -> String {
        let action = d["action"] as? String ?? "find"
        let who = (d["who"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = d["text"] as? String ?? ""
        guard ["find", "call", "facetime", "message", "mail"].contains(action) else { return "action 只能是 find、call、facetime、message、mail" }
        if who.isEmpty, action == "mail" { return await People.mail(to: [], subject: d["subject"] as? String ?? "", text) }
        guard !who.isEmpty else { return "没写是谁" }
        // 给的就是号码、邮箱：不用翻通讯录
        var to: String?
        if action == "mail" || action == "facetime", who.contains("@") { to = who } else if !["find", "mail"].contains(action) { to = Person.number(who) }
        var name = who
        if to == nil {
            if gripsOff.contains(.readPeople) { return "「看通讯录」关着，按名字找不到人。请对方把号码告诉你，或者先用 set_switch 打开" }
            guard await People.ask() else { return "对方没让 Yowo 看通讯录。要用就请对方到 iPhone 的 设置 → Yowo → 通讯录 里打开，或者直接把号码告诉你" }
            let hits = Person.pick(await People.all(), who)
            guard !Task.isCancelled else { return "停下了" }
            guard !gripsOff.contains(.readPeople) else { return "对方刚关掉了「看通讯录」" }
            guard let one = hits.first else { return (action == "find" ? "" : "没办成：") + (CNContactStore.authorizationStatus(for: .contacts) == .limited ? "没找到「\(who)」。对方只让 Yowo 看一部分联系人，这个可能不在里面：请对方直接说号码，或者到 iPhone 的 设置 → Yowo → 通讯录 里加上" : "通讯录里没找到「\(who)」。可能存的是别的名字，问问对方存的是什么") }
            if action == "find" { return hits.prefix(8).map(\.line).joined(separator: "\n") + (hits.count > 8 ? "\n（还有 \(hits.count - 8) 个，写具体一点再找）" : "") }
            guard hits.count == 1 else { return "有 \(hits.count) 个对得上的，没动。问清楚是哪个，who 写全名或者号码：\n" + hits.prefix(8).map(\.line).joined(separator: "\n") }
            name = one.name
            to = action == "mail" ? one.mails.first?.value : one.phone.map { Person.digits($0.value) }
            guard to != nil else { return "「\(one.name)」没存\(action == "mail" ? "邮箱" : "电话")" }
        }
        guard let to else { return "没写是谁" }
        guard UIApplication.shared.applicationState == .active else { return "对方这会儿没开着 Yowo，打不开。等对方回来再做" }
        switch action {
        case "message": return "给「\(name)」：" + (await People.message(to: [to], text))
        case "mail": return "给「\(name)」：" + (await People.mail(to: [to], subject: d["subject"] as? String ?? "", text))
        case "facetime": return await People.open("facetime://" + to) ? "打开了 FaceTime，对方点一下就拨给「\(name)」" : "没打开 FaceTime"
        default: return await People.open("tel://" + to) ? "拨号的确认弹出来了，对方点一下就打给「\(name)」" : "这台设备打不了电话"
        }
    }
}
