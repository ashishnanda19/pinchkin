import Core
import Foundation
import Observation

/// The price of one thing and how it went since the last close.
public struct Quote: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case share, currency, crypto, commodity, index }

    let symbol: String
    let name: String
    let kind: Kind
    let currency: String
    let price: Double
    /// 0.01 is one percent up.
    let change: Double
    /// Prices of the last trading day, oldest first. Of the last month if `showsMonth`.
    var points: [Double]
    var showsMonth = false
    public var id: String { symbol }
    var isUp: Bool { change >= 0 }

    /// "EUR/USD" instead of "EURUSD=X".
    var short: String {
        switch kind {
        case .currency where symbol.count == 8 && symbol.hasSuffix("=X"): "\(symbol.prefix(3))/\(symbol.dropFirst(3).prefix(3))"
        case .crypto: symbol.split(separator: "-").first.map(String.init) ?? symbol
        case .commodity: name.split(separator: " ").first.map(String.init) ?? symbol
        default: symbol.hasPrefix("^") ? String(symbol.dropFirst()) : symbol
        }
    }
}

/// One answer of the search.
struct Listing: Equatable, Sendable, Identifiable {
    let symbol: String
    let name: String
    let place: String
    var id: String { symbol }
}

protocol MarketSource: Sendable {
    /// nil if there is no such thing.
    func quote(_ symbol: String) async throws -> Quote?
    func find(_ text: String) async throws -> [Listing]
}

/// Prices of Yahoo Finance. It has no official interface: these addresses are the ones its own charts use, and can change.
struct YahooMarkets: MarketSource {
    private static let host = URL(string: "https://query1.finance.yahoo.com")

    func quote(_ symbol: String) async throws -> Quote? {
        guard var quote = try await quote(symbol, range: "1d", interval: "5m") else { return nil }
        // Commodities come without the prices of the day, at least at times. The ones of each day are there.
        if quote.points.count < 2, let month = try? await self.quote(symbol, range: "1mo", interval: "1d") {
            (quote.points, quote.showsMonth) = (month.points, true)
        }
        return quote
    }

    private func quote(_ symbol: String, range: String, interval: String) async throws -> Quote? {
        guard let url = Self.host?.appending(path: "v8/finance/chart").appending(path: symbol).appending(queryItems: [.init(name: "range", value: range), .init(name: "interval", value: interval)]) else { return nil }
        return try Self.quote(from: await WebData.get(url))
    }

    func find(_ text: String) async throws -> [Listing] {
        guard let url = Self.host?.appending(path: "v1/finance/search").appending(queryItems: [.init(name: "q", value: text), .init(name: "quotesCount", value: "8"), .init(name: "newsCount", value: "0")]) else { return [] }
        return try Self.listings(from: await WebData.get(url))
    }

    static func quote(from data: Data) throws -> Quote? {
        struct Answer: Decodable {
            struct Chart: Decodable { let result: [Result]? }
            struct Result: Decodable { let meta: Meta, indicators: Indicators }
            struct Meta: Decodable {
                let symbol: String, currency: String?, instrumentType: String?, shortName: String?, longName: String?
                let regularMarketPrice: Double?, chartPreviousClose: Double?, previousClose: Double?
            }
            struct Indicators: Decodable { let quote: [Prices]? }
            struct Prices: Decodable { let close: [Double?]? }
            let chart: Chart
        }
        guard let result = try JSONDecoder().decode(Answer.self, from: data).chart.result?.first, let price = result.meta.regularMarketPrice else { return nil }
        let meta = result.meta, before = meta.previousClose ?? meta.chartPreviousClose ?? price
        let kind: Quote.Kind = switch meta.instrumentType {
        case "CURRENCY": .currency
        case "CRYPTOCURRENCY": .crypto
        case "FUTURE": .commodity
        case "INDEX": .index
        default: .share
        }
        return Quote(symbol: meta.symbol, name: meta.shortName ?? meta.longName ?? meta.symbol, kind: kind, currency: meta.currency ?? "", price: price, change: before == 0 ? 0 : price / before - 1,
                     points: MarketRules.thin((result.indicators.quote?.first?.close ?? []).compactMap(\.self)))
    }

    static func listings(from data: Data) throws -> [Listing] {
        struct Answer: Decodable {
            struct Item: Decodable { let symbol: String?, shortname: String?, longname: String?, exchDisp: String?, typeDisp: String? }
            let quotes: [Item]?
        }
        return try JSONDecoder().decode(Answer.self, from: data).quotes?.compactMap { item in
            item.symbol.map { Listing(symbol: $0, name: item.longname ?? item.shortname ?? $0, place: item.exchDisp ?? item.typeDisp ?? "") }
        } ?? []
    }
}

enum MarketRules {
    static let limit = 20

    /// At most this many points: a small line cannot show more.
    static func thin(_ points: [Double], to count: Int = 60) -> [Double] {
        guard points.count > count else { return points }
        return (0..<count).map { points[$0 * (points.count - 1) / (count - 1)] }
    }

    /// As many digits as the price needs: 1.0552, 337.33, 49,253.
    static func price(_ price: Double, locale: Locale = .current) -> String {
        let digits = abs(price) < 10 ? 4 : abs(price) < 10_000 ? 2 : 0
        return price.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    static func change(_ change: Double, locale: Locale = .current) -> String {
        change.formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always()).locale(locale))
    }
}

/// Small requests without cookies, cache or anything about the user.
enum WebData {
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        (settings.httpCookieStorage, settings.httpShouldSetCookies, settings.urlCache) = (nil, false, nil)
        settings.timeoutIntervalForRequest = 12
        settings.httpAdditionalHeaders = ["User-Agent": "MenuBarWidget/1.0", "Accept-Language": "en"]
        return URLSession(configuration: settings)
    }()

    static func get(_ url: URL) async throws -> Data {
        let (data, answer) = try await session.data(from: url)
        guard let code = (answer as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        // Yahoo answers 404 with a proper text for a symbol it does not know.
        guard code == 200 || code == 404 else { throw URLError(code == 429 ? .resourceUnavailable : .badServerResponse) }
        return data
    }
}

/// The prices that the user follows. They are only asked for while someone can see them.
@MainActor
@Observable
public final class MarketStore {
    let settings: AppSettings
    private(set) var quotes: [String: Quote] = [:]
    /// The last attempt failed. The old prices stay.
    private(set) var isStale = false
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var results: [Listing] = []
    private(set) var isSearching = false

    var symbols: [String] { settings.marketSymbols }
    var pinned: Quote? { settings.showsMarkets ? settings.marketPin.flatMap { quotes[$0] } : nil }
    /// What the bench shows.
    var favourite: Quote? { settings.marketPin.flatMap { quotes[$0] } ?? symbols.lazy.compactMap { self.quotes[$0] }.first }

    @ObservationIgnored private let source: any MarketSource
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var interest = Interest.none
    @ObservationIgnored private var inView = (list: false, bench: false)

    enum Interest: Equatable {
        case none
        /// Only the favourite, for the closed notch or the bench.
        case one
        case list
        var pause: Duration { self == .list ? .seconds(30) : .seconds(60) }
    }

    public convenience init(settings: AppSettings) { self.init(settings: settings, source: YahooMarkets()) }
    init(settings: AppSettings, source: any MarketSource) { (self.settings, self.source) = (settings, source) }

    func setInView(list: Bool, bench: Bool) {
        inView = (list, bench)
        decide()
    }

    private func decide() {
        let new: Interest = !settings.showsMarkets ? .none : inView.list ? .list : inView.bench || settings.marketPin != nil ? .one : .none
        guard new != interest else { return }
        interest = new
        follow()
    }

    private func follow() {
        following?.cancel()
        guard interest != .none else { return }
        following = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await load(interest == .list ? symbols : [settings.marketPin ?? symbols.first].compactMap(\.self))
                try? await Task.sleep(for: interest.pause, tolerance: .seconds(3))
            }
        }
    }

    /// A pair with a `Result<Quote?, any Error>` arrived empty from the group in optimised builds (Swift 6.4).
    private enum Answer: Sendable { case found(String, Quote), nothing, failed }

    func load(_ wanted: [String]) async {
        var failed = false
        await withTaskGroup(of: Answer.self) { group in
            for symbol in wanted {
                group.addTask { [source] in
                    do { return try await source.quote(symbol).map { .found(symbol, $0) } ?? .nothing } catch { return .failed }
                }
            }
            for await answer in group {
                switch answer {
                case .found(let symbol, let quote): if quotes[symbol] != quote { quotes[symbol] = quote }
                case .nothing: break
                case .failed: failed = true
                }
            }
        }
        guard !Task.isCancelled else { return }
        if isStale != failed { isStale = failed }
    }

    private func search() {
        searching?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            (results, isSearching) = ([], false)
            return
        }
        isSearching = true
        searching = Task {
            do {
                // While the user is still typing nothing is sent.
                try await Task.sleep(for: .milliseconds(350))
                let found = try await source.find(text)
                try Task.checkCancellation()
                (results, isSearching) = (found.filter { !symbols.contains($0.symbol) }, false)
            } catch { if !Task.isCancelled { (results, isSearching, isStale) = ([], false, true) } }
        }
    }

    func perform(_ command: MarketCommand) {
        switch command {
        case .turnOn(let isOn):
            settings.showsMarkets = isOn
            // Nothing comes to the closed notch before it is asked for there.
            settings.marketPin = nil
            if !isOn { quotes = [:] }
            decide()
        case .add(let place):
            guard results.indices.contains(place), symbols.count < MarketRules.limit else { return }
            settings.marketSymbols.insert(results[place].symbol, at: 0)
            query = ""
            follow()
        case .remove(let place):
            guard symbols.indices.contains(place) else { return }
            let symbol = settings.marketSymbols.remove(at: place)
            quotes[symbol] = nil
            if settings.marketPin == symbol { settings.marketPin = nil }
            decide()
        case .pin(let place):
            settings.marketPin = place.flatMap { symbols.indices.contains($0) ? symbols[$0] : nil }
            decide()
        case .onNotch(let isOn):
            settings.marketPin = isOn ? settings.marketPin ?? symbols.first : nil
            decide()
        case .open: AppLink.open("com.apple.stocks")
        }
    }
}
