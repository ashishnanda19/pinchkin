import DesignSystem
import SwiftUI

/// A plain blue folder in two parts, back and front, so that it can open.
public struct FolderPicture: View {
    private let isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isOpen: Bool) { self.isOpen = isOpen }

    public var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height, front = RoundedRectangle(cornerRadius: height * 0.1, style: .continuous)
            ZStack(alignment: .bottom) {
                FolderBack().fill(LinearGradient(colors: [RGB(hex: 0x3E93DA).color, RGB(hex: 0x2F7FC4).color], startPoint: .top, endPoint: .bottom))
                front.fill(LinearGradient(colors: [RGB(hex: 0x74C0F7).color, RGB(hex: 0x4FA6EA).color], startPoint: .top, endPoint: .bottom))
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .frame(height: height * 0.76)
                    .rotation3DEffect(.degrees(isOpen && !reduceMotion ? -32 : 0), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.55)
            }
        }
        .aspectRatio(1.24, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The rear part with its tab at the top left.
private struct FolderBack: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.height * 0.09, tab = rect.width * 0.4, step = rect.height * 0.12
        var path = Path()
        path.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY + step, width: rect.width, height: rect.height - step), cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        var ear = Path()
        ear.move(to: CGPoint(x: rect.minX, y: rect.minY + step * 2.2))
        ear.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + tab, y: rect.minY), radius: radius)
        ear.addArc(tangent1End: CGPoint(x: rect.minX + tab, y: rect.minY), tangent2End: CGPoint(x: rect.minX + tab + step, y: rect.minY + step), radius: radius * 0.8)
        ear.addLine(to: CGPoint(x: rect.minX + tab + step * 1.2, y: rect.minY + step * 1.2))
        ear.addLine(to: CGPoint(x: rect.minX + tab, y: rect.minY + step * 2.2))
        ear.closeSubpath()
        return path.union(ear)
    }
}
