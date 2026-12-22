import SwiftUI
import UIKit

/// 长按拖着排顺序时，提起来的那一块是圆角的。系统列表的拖动预览是直角方块，SwiftUI 没留口子改：
/// 找到列表底下的 UICollectionView，在它原来的拖放代理外面套一层，只答「预览长什么样」，别的原样转给原来那个
struct RoundDrag: UIViewRepresentable {
    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ v: Finder, context: Context) { v.hook() }

    final class Finder: UIView {
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() { super.didMoveToWindow(); hook() }

        /// 当场套一次，这一轮更新完再看一次：SwiftUI 可能在后面又把代理设回它自己的
        func hook() {
            wrap()
            DispatchQueue.main.async { [weak self] in self?.wrap() }
        }

        private func wrap() {
            guard window != nil else { return }
            var v = superview
            while let x = v, !(x is UICollectionView) { v = x.superview }
            guard let list = v as? UICollectionView else { return }
            // 代理是弱引用：套的这一层跟着列表活
            if let now = list.dragDelegate as? NSObject, !(now is Shell) {
                let s = Shell(now)
                objc_setAssociatedObject(list, &Shell.dragKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                list.dragDelegate = s
            }
            if let now = list.dropDelegate as? NSObject, !(now is Shell) {
                let s = Shell(now)
                objc_setAssociatedObject(list, &Shell.dropKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                list.dropDelegate = s
            }
        }
    }

    final class Shell: NSObject, UICollectionViewDragDelegate, UICollectionViewDropDelegate {
        static var dragKey: UInt8 = 0
        static var dropKey: UInt8 = 0
        nonisolated(unsafe) private weak var real: NSObject?      // 只在主线程上碰
        init(_ real: NSObject) { self.real = real }

        nonisolated override func responds(to s: Selector!) -> Bool { super.responds(to: s) || real?.responds(to: s) == true }
        nonisolated override func forwardingTarget(for s: Selector!) -> Any? { real?.responds(to: s) == true ? real : super.forwardingTarget(for: s) }

        func collectionView(_ v: UICollectionView, itemsForBeginning session: any UIDragSession, at path: IndexPath) -> [UIDragItem] {
            (real as? any UICollectionViewDragDelegate)?.collectionView(v, itemsForBeginning: session, at: path) ?? []
        }
        func collectionView(_ v: UICollectionView, performDropWith c: any UICollectionViewDropCoordinator) {
            (real as? any UICollectionViewDropDelegate)?.collectionView(v, performDropWith: c)
        }
        func collectionView(_ v: UICollectionView, dragPreviewParametersForItemAt path: IndexPath) -> UIDragPreviewParameters? { round(v, path) }
        func collectionView(_ v: UICollectionView, dropPreviewParametersForItemAt path: IndexPath) -> UIDragPreviewParameters? { round(v, path) }

        private func round(_ v: UICollectionView, _ path: IndexPath) -> UIDragPreviewParameters? {
            guard let cell = v.cellForItem(at: path) else { return nil }
            let p = UIDragPreviewParameters(), box = cell.bounds.insetBy(dx: 8, dy: 2)
            p.visiblePath = UIBezierPath(roundedRect: box, cornerRadius: min(22, box.height / 2))
            p.shadowPath = p.visiblePath
            return p
        }
    }
}
