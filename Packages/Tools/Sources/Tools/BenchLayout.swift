import Core
import CoreGraphics
import SwiftUI

/// Where everything lies on the bench. The probes click by it too. Lengths are points.
public enum BenchLayout {
    public static let width: CGFloat = 456
    /// The content of the other tabs, and of the small tools.
    public static let low: CGFloat = 98
    /// How much higher the large tools are.
    public static let tall: CGFloat = 196
    static let gap: CGFloat = 6, row: CGFloat = 96, strip: CGFloat = 60, dock: CGFloat = 46
    static let cell = (width - 5 * gap) / 6
    static let height = 2 * row + strip + dock + 3 * gap
    /// The most that any of them adds.
    public static let tallest = max(tall, height - low)

    /// How much higher the panel has to be than for the other tabs.
    public static func extra(for tool: Tool?) -> CGFloat {
        switch tool {
        case nil: height - low
        case .system, .copies, .calls, .limits, .sound: 0
        default: tall
        }
    }

    /// From the top left.
    public static func rect(of tool: Tool) -> CGRect {
        func cells(_ first: Int, _ count: Int, row line: Int) -> CGRect {
            CGRect(x: CGFloat(first) * (cell + gap), y: CGFloat(line) * (row + gap), width: CGFloat(count) * cell + CGFloat(count - 1) * gap, height: row)
        }
        return switch tool {
        case .weather: cells(0, 2, row: 0)
        case .markets: cells(2, 2, row: 0)
        case .converter: cells(4, 1, row: 0)
        case .agents: cells(5, 1, row: 0)
        case .system: cells(0, 1, row: 1)
        case .copies: cells(1, 1, row: 1)
        case .calls: cells(2, 1, row: 1)
        case .prompter: cells(3, 1, row: 1)
        case .claude: cells(4, 1, row: 1)
        case .chatgpt: cells(5, 1, row: 1)
        case .limits: CGRect(x: 0, y: 2 * (row + gap), width: (width - gap) / 2, height: strip)
        case .sound: CGRect(x: (width + gap) / 2, y: 2 * (row + gap), width: (width - gap) / 2, height: strip)
        // The button that opens the list of apps, at the end of the dock.
        case .apps: CGRect(x: width - dock, y: 2 * (row + gap) + strip + gap, width: dock, height: dock)
        }
    }

    /// The tool at a place on the bench. Half of each gap belongs to either neighbour, so that nothing flickers between two.
    static func tool(at place: CGPoint) -> Tool? { Tool.allCases.first { $0 != .apps && rect(of: $0).insetBy(dx: -gap / 2, dy: -gap / 2).contains(place) } }

    /// The middle of a tool as a part of the given height, for the movement into it and out of it.
    static func anchor(of tool: Tool, in height: CGFloat) -> UnitPoint {
        let place = rect(of: tool)
        return UnitPoint(x: place.midX / width, y: place.midY / height)
    }
}
