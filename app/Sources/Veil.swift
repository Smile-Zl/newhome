import SwiftUI

/// 整个界面换样子：旧画面先盖在上面，底下换好了，再从一点慢慢化开。
/// 化开是系统在画，app 正忙着重新排版也不卡。
enum Veil {
    static func part(from spot: CGPoint? = nil, _ change: () -> Void) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let window, let old = window.snapshotView(afterScreenUpdates: false) else { return change() }
        let before = window.subviews.filter { $0.tag == 618 }
        old.tag = 618
        old.isUserInteractionEnabled = false
        window.addSubview(old)
        before.forEach { $0.removeFromSuperview() }      // 上一次还没化完就又换，接着眼前的画面走
        change()

        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.3, delay: 0.05) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
            return
        }
        let size = window.bounds.size
        let c = spot ?? CGPoint(x: size.width / 2, y: size.height)
        let far = hypot(max(c.x, size.width - c.x), max(c.y, size.height - c.y)) / 0.7
        let hole = CAGradientLayer()
        hole.type = .radial
        hole.frame = CGRect(x: c.x - far, y: c.y - far, width: far * 2, height: far * 2)
        (hole.startPoint, hole.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
        hole.colors = [UIColor.clear, .clear, .black, .black].map(\.cgColor)
        hole.locations = [0, 0.7, 1, 1]
        old.layer.mask = hole

        CATransaction.begin()
        CATransaction.setCompletionBlock { old.removeFromSuperview() }
        let open = CABasicAnimation(keyPath: "locations")
        open.fromValue = [0, 0, 0.001, 1]
        open.toValue = [0, 0.7, 1, 1]
        open.beginTime = CACurrentMediaTime() + 0.08      // 等底下的新样子排好
        open.duration = 0.75
        open.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0, 0.2, 1)
        open.fillMode = .backwards
        hole.add(open, forKey: nil)
        CATransaction.commit()
    }
}
