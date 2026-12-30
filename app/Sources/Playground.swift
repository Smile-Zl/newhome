import ImagePlayground
import UIKit

/// 一家会画图的都没接时的后备：苹果自带的图乐园。不要密钥、不花钱，手机支持 Apple 智能才有。
/// 弹出来的是苹果自己的页面：把要画的先填好，对方挑一张点「完成」，图就摆回聊天里。
/// 不用在代码里直接画的那套（ImageCreator）：iOS 27 起苹果不推荐再用了
@MainActor final class Playground: NSObject, ImagePlaygroundViewController.Delegate {
    static var ok: Bool { ImagePlaygroundViewController.isAvailable }

    private var wait: CheckedContinuation<Data?, Never>?
    private static var now: Playground?      // 页面开着的时候留着自己

    private func say(_ d: Data?) {
        wait?.resume(returning: d)
        wait = nil
    }

    /// 没弹出来、对方点了取消，都回 nil
    static func paint(_ prompt: String, photo: Data?) async -> Data? {
        for _ in 0..<12 where now != nil { try? await Task.sleep(for: .milliseconds(250)) }      // 上一张的页面还没收完：等一下
        guard ok, let top = await Share.settled() ?? Share.top(), now == nil, !Task.isCancelled else { return nil }
        let me = Playground(), page = ImagePlaygroundViewController()
        page.delegate = me
        page.concepts = [prompt.count <= 60 ? .text(prompt) : .extracted(from: prompt, title: nil)]
        if let photo { page.sourceImage = UIImage(data: photo) }
        now = me
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                me.wait = c
                top.present(page, animated: true)
                Task {      // 页面真收起来了才让下一张弹；没弹出来、被连着底下那页一起收掉的，当没画
                    try? await Task.sleep(for: .seconds(1))
                    while page.presentingViewController != nil { try? await Task.sleep(for: .milliseconds(300)) }
                    me.say(nil)
                    now = nil
                }
            }
        } onCancel: { Task { @MainActor in page.dismiss(animated: true) } }
    }

    func imagePlaygroundViewController(_ page: ImagePlaygroundViewController, didCreateImageAt url: URL) {
        let d = try? Data(contentsOf: url)      // 那个文件过一会儿就没了，马上读
        page.dismiss(animated: true)
        say(d)
    }

    func imagePlaygroundViewControllerDidCancel(_ page: ImagePlaygroundViewController) {
        page.dismiss(animated: true)
        say(nil)
    }
}
