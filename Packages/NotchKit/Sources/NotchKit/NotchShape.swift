import SwiftUI
#if DEBUG
import Synchronization
#endif

/// The panel outline, centred at the top of its rect. Size and both radii animate together.
struct NotchShape: Shape {
    var form: NotchForm

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(form.size.width, form.size.height), .init(form.topRadius, form.bottomRadius)) }
        set {
            form.size = CGSize(width: newValue.first.first, height: newValue.first.second)
            form.topRadius = newValue.second.first
            form.bottomRadius = newValue.second.second
            #if DEBUG
            Self.lastHeight.store(Double(form.size.height).bitPattern, ordering: .relaxed)
            #endif
        }
    }

    #if DEBUG
    /// The height that SwiftUI last asked for while animating. Read by the smoothness probe.
    static let lastHeight = Atomic<UInt64>(0)
    #endif

    func path(in rect: CGRect) -> Path {
        let width = max(form.size.width, 0), height = max(form.size.height, 0)
        let left = rect.midX - width / 2, right = rect.midX + width / 2
        let top = rect.minY, bottom = rect.minY + height
        let limit = min(width / 2, height)
        let bottomRadius = min(max(form.bottomRadius, 0), limit)
        let bend = min(abs(form.topRadius), height - bottomRadius, width / 2)
        // Positive flares outward, so the outline starts beyond the body. Negative rounds inward.
        let topRadius = form.topRadius < 0 ? -bend : bend

        var path = Path()
        path.move(to: CGPoint(x: left - topRadius, y: top))
        path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: top + bend), radius: bend)
        path.addLine(to: CGPoint(x: left, y: bottom - bottomRadius))
        path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + bottomRadius, y: bottom), radius: bottomRadius)
        path.addLine(to: CGPoint(x: right - bottomRadius, y: bottom))
        path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom - bottomRadius), radius: bottomRadius)
        path.addLine(to: CGPoint(x: right, y: top + bend))
        path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right + topRadius, y: top), radius: bend)
        path.closeSubpath()
        return path
    }
}
