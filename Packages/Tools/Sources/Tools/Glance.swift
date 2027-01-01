import Core
import DesignSystem
import SwiftUI

/// What the closed notch shows beside the camera, apart from music.
public struct Glance: Equatable {
    public enum Item: Equatable {
        case agent(CodingAgent), waiting(Int)
        case converter, progress(Double)
        case course(Quote), price(Quote), name(Quote)
        case sky(Forecast.Now), temperature(Forecast.Now), weather(Forecast.Now)
    }

    /// nil leaves this side to the music.
    public var left, right: Item?
    public var summary: String
}

extension ToolBox {
    /// The most urgent comes first. With music the cover keeps its place on the left.
    public func glance(hasMusic: Bool) -> Glance? {
        if let request = agents.requests.first {
            return Glance(left: .agent(request.agent), right: .waiting(agents.requests.count), summary: "\(request.agent.name) asks: \(request.title)")
        }
        if let progress = converter.progress { return Glance(left: hasMusic ? nil : .converter, right: .progress(progress), summary: "Converting, \(SystemText.percent(progress))") }
        let quote = markets.pinned, now = weather.onNotch?.now
        let summary = [quote.map { "\($0.short) \(MarketRules.price($0.price)), \(MarketRules.change($0.change))" }, now.map { "\(WeatherText.temperature($0.temperature)), \($0.sky.title)" }].compactMap(\.self).joined(separator: ", ")
        switch (quote, now) {
        case (let quote?, _) where hasMusic: return Glance(right: .price(quote), summary: summary)
        case (nil, let now?) where hasMusic: return Glance(right: .weather(now), summary: summary)
        case (let quote?, let now?): return Glance(left: .weather(now), right: .price(quote), summary: summary)
        case (let quote?, nil): return Glance(left: .course(quote), right: .price(quote), summary: summary)
        case (nil, let now?): return Glance(left: .sky(now), right: .temperature(now), summary: summary)
        case (nil, nil): return nil
        }
    }
}

public struct GlanceItem: View {
    let item: Glance.Item

    public init(item: Glance.Item) { self.item = item }

    public var body: some View {
        Group {
            switch item {
            case .agent(let agent): AgentIcon(agent: agent, side: 30)
            case .waiting(let count):
                HStack(spacing: 4) {
                    Circle().fill(Tone.red.color).frame(width: 7, height: 7)
                    Text(count == 1 ? "Asks" : "\(count) ask").font(.system(size: 11.5, weight: .semibold))
                }
            case .converter: ToolIcon(tool: .converter, side: 28)
            case .progress(let part):
                HStack(spacing: 5) {
                    ZStack {
                        Circle().stroke(Palette.text.color.opacity(0.2), lineWidth: 2.5)
                        Circle().trim(from: 0, to: part).stroke(Tone.blue.color, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 14, height: 14)
                    Text(SystemText.percent(part)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
            case .course(let quote):
                VStack(alignment: .leading, spacing: 1) {
                    Text(quote.short).font(.system(size: 10.5, weight: .semibold))
                    Sparkline(quote: quote, lineWidth: 1.2).frame(width: 48, height: 11)
                }
            case .name(let quote): Text(quote.short).font(.system(size: 11, weight: .semibold))
            case .price(let quote):
                VStack(alignment: .trailing, spacing: 0) {
                    Text(MarketRules.price(quote.price)).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    Text(MarketRules.change(quote.change)).font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(quote.tone.color)
                }
            case .sky(let now): symbol(now, 17)
            case .temperature(let now): Text(WeatherText.temperature(now.temperature)).font(.system(size: 14, weight: .semibold, design: .rounded))
            case .weather(let now):
                HStack(spacing: 4) {
                    symbol(now, 13)
                    Text(WeatherText.temperature(now.temperature)).font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func symbol(_ now: Forecast.Now, _ size: CGFloat) -> some View {
        Image(systemName: now.sky.symbol(isDay: now.isDay)).font(.system(size: size)).symbolRenderingMode(.multicolor)
    }
}
