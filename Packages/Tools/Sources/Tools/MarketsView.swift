import Core
import DesignSystem
import SwiftUI

extension Quote { var tone: RGB { isUp ? Tone.mint : Tone.red } }

/// The course of a day as one thin line. It stands still, so it costs nothing.
struct Sparkline: View {
    let quote: Quote
    var lineWidth: CGFloat = 1.5

    var body: some View {
        Course(points: quote.points).stroke(quote.tone.color, style: .init(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .background { Course(points: quote.points, isClosed: true).fill(LinearGradient(colors: [quote.tone.color.opacity(0.28), quote.tone.color.opacity(0)], startPoint: .top, endPoint: .bottom)) }
            .accessibilityHidden(true)
    }

    struct Course: Shape {
        let points: [Double]
        var isClosed = false

        func path(in rect: CGRect) -> Path {
            guard points.count > 1, let low = points.min(), let high = points.max() else { return Path() }
            let span = high - low
            var path = Path()
            path.addLines(points.enumerated().map { index, value in
                CGPoint(x: rect.minX + rect.width * CGFloat(index) / CGFloat(points.count - 1), y: span == 0 ? rect.midY : rect.maxY - rect.height * (value - low) / span)
            })
            if isClosed {
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
            return path
        }
    }
}

/// The favourite on the bench.
struct MarketWidget: View {
    let quote: Quote

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(quote.short).font(.system(size: 11.5, weight: .semibold))
                Spacer(minLength: 0)
                Text(MarketRules.change(quote.change)).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(quote.tone.color)
            }
            Text(MarketRules.price(quote.price)).font(.system(size: 22, weight: .medium, design: .rounded).monospacedDigit())
            Sparkline(quote: quote).frame(height: 26).padding(.top, 2)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
    }
}

/// Shares, currencies, commodities and cryptocurrencies with the course of their day.
struct MarketsView: View {
    let store: MarketStore
    let back: () -> Void
    let send: (AppAction) -> Void
    let onKeys: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 8) {
            Rail(back: back) {
                Button { send(.tool(.market(.open))) } label: { AppIcon(bundleID: "com.apple.stocks", side: 30).frame(width: 24, height: 26) }
                    .buttonStyle(.plain)
                    .help("Open Apple's Stocks app")
                    .accessibilityLabel("Open Stocks")
            }
            if store.settings.showsMarkets {
                VStack(spacing: 6) {
                    SearchField(prompt: "Add a stock, currency, coin or commodity", text: $store.query, isBusy: store.isSearching, onKeys: onKeys)
                    if !store.query.isEmpty { results } else if !store.symbols.isEmpty { list } else {
                        Invitation(tool: .markets, title: "Your list is empty", detail: "Search above for a stock, a currency, a coin or a commodity.")
                    }
                    Text(store.isStale ? "No connection to Yahoo Finance. These are the last prices." : "Prices by Yahoo Finance, some are delayed. A click shows one on the closed notch.")
                        .font(.system(size: 9.5)).ink(0.65)
                }
            } else {
                Invitation(tool: .markets, title: "Live prices", detail: "Stocks, currencies, commodities and coins. \(AppInfo.name) asks Yahoo Finance for the ones you follow. Nothing else about you is sent.", button: "Show Prices") { send(.tool(.market(.turnOn(true)))) }
            }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.symbols)
        .animation(Motion.crossFade, value: store.query.isEmpty)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(store.symbols.enumerated()), id: \.element) { index, symbol in
                    MarketRow(symbol: symbol, quote: store.quotes[symbol], isPinned: store.settings.marketPin == symbol, index: index, send: send)
                        .transition(reduceMotion ? .opacity : .offset(y: -20).combined(with: .opacity))
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.automatic)
        .modifier(SoftEnds())
    }

    private var results: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(store.results.enumerated()), id: \.element.id) { index, found in
                    ListRow { send(.tool(.market(.add(index)))) } content: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(found.name).font(.system(size: 12.5, weight: .semibold))
                            Text("\(found.symbol) · \(found.place)").font(.system(size: 10)).ink(0.7)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "plus.circle.fill").font(.system(size: 16)).foregroundStyle(Tone.blue.color).accessibilityHidden(true)
                    }
                    .accessibilityLabel("Add \(found.name)")
                }
                if store.results.isEmpty, !store.isSearching { Text(store.isStale ? "No connection" : "Nothing found").font(.system(size: 12)).ink(0.75).padding(.top, 30) }
            }
            .padding(.vertical, 6)
        }
        .modifier(SoftEnds())
    }
}

/// A line of a list that lights up under the pointer.
struct ListRow<Content: View>: View {
    var height: CGFloat = 38
    let act: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 10) { content }
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .background { if hovering { Glow(strength: 0.14).transition(.opacity) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onPointer { hovering = $0 }
        .animation(Motion.crossFade, value: hovering)
    }
}

private struct MarketRow: View {
    let symbol: String
    let quote: Quote?
    let isPinned: Bool
    let index: Int
    let send: (AppAction) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            ListRow { send(.tool(.market(.pin(isPinned ? nil : index)))) } content: {
                Image(systemName: isPinned ? "pin.fill" : "pin").font(.system(size: 10, weight: .semibold)).foregroundStyle(isPinned ? Tone.apricot.color : Palette.text.color).opacity(isPinned || hovering ? 1 : 0.25).frame(width: 12)
                VStack(alignment: .leading, spacing: 0) {
                    Text(quote?.short ?? symbol).font(.system(size: 13, weight: .semibold))
                    Text(quote.map { $0.showsMonth ? "\($0.name), last month" : $0.name } ?? "Looking…").font(.system(size: 10)).ink(0.7)
                }
                .frame(width: 128, alignment: .leading)
                if let quote {
                    Sparkline(quote: quote).frame(height: 24).frame(maxWidth: .infinity)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(MarketRules.price(quote.price)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        HStack(spacing: 2) {
                            Image(systemName: quote.isUp ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 6.5))
                            Text(MarketRules.change(quote.change)).font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(quote.tone.color)
                    }
                    .frame(width: 78, alignment: .trailing)
                }
            }
            .help(isPinned ? "Take it off the closed notch" : "Show it on the closed notch")
            .accessibilityLabel(quote.map { "\($0.short), \($0.name), \(MarketRules.price($0.price)) \($0.currency), \(MarketRules.change($0.change))" } ?? symbol)
            .accessibilityValue(isPinned ? "On the closed notch" : "")
            Button { send(.tool(.market(.remove(index)))) } label: { Image(systemName: "minus.circle.fill").font(.system(size: 15)).symbolRenderingMode(.hierarchical).frame(width: 28, height: 38).contentShape(.rect) }
                .buttonStyle(.plain)
                // Always there. While it only showed under the pointer, it went away on the way to it.
                .opacity(hovering ? 1 : 0.6)
                .help("Remove from the list")
                .accessibilityLabel("Remove \(quote?.short ?? symbol)")
        }
        .contentShape(.rect)
        .onPointer { hovering = $0 }
        .contextMenu {
            Button(isPinned ? "Take It off the Closed Notch" : "Show It on the Closed Notch") { send(.tool(.market(.pin(isPinned ? nil : index)))) }
            Button("Remove from the List") { send(.tool(.market(.remove(index)))) }
        }
        .animation(Motion.crossFade, value: hovering)
        .animation(Motion.snappy.animation, value: isPinned)
    }
}
