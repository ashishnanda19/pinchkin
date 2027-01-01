import AppKit
import Core
import DesignSystem
import SwiftUI

private struct SkySymbol: View {
    let sky: Sky
    let isDay: Bool
    let size: CGFloat

    var body: some View {
        Image(systemName: sky.symbol(isDay: isDay)).font(.system(size: size)).symbolRenderingMode(.multicolor).accessibilityHidden(true)
    }
}

/// The weather on the bench.
struct WeatherWidget: View {
    let place: WeatherPlace
    let forecast: Forecast

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(place.name).font(.system(size: 11.5, weight: .semibold))
            HStack(spacing: 8) {
                Text(WeatherText.temperature(forecast.now.temperature)).font(.system(size: 34, weight: .light, design: .rounded))
                Spacer(minLength: 0)
                SkySymbol(sky: forecast.now.sky, isDay: forecast.now.isDay, size: 26)
            }
            .frame(height: 38)
            HStack(spacing: 4) {
                Text(forecast.now.sky.title)
                Spacer(minLength: 0)
                if let today = forecast.days.first { Text("\(WeatherText.temperature(today.high)) / \(WeatherText.temperature(today.low))").monospacedDigit() }
            }
            .font(.system(size: 10.5)).ink(0.8)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
    }
}

/// Now, the next day hour by hour, and the week.
struct WeatherView: View {
    let store: WeatherStore
    let back: () -> Void
    let send: (AppAction) -> Void
    let onKeys: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Rail(back: leave) {
                if store.place != nil {
                    Button { send(.tool(.weather(.onNotch(!store.settings.weatherOnNotch)))) } label: { Image(systemName: store.settings.weatherOnNotch ? "pin.fill" : "pin") }
                        .buttonStyle(PillStyle(fill: store.settings.weatherOnNotch ? Palette.signal.color : nil, width: 24))
                        .help(store.settings.weatherOnNotch ? "Take it off the closed notch" : "Show it on the closed notch")
                        .accessibilityLabel("On the closed notch")
                        .accessibilityAddTraits(store.settings.weatherOnNotch ? .isSelected : [])
                }
                Button { send(.tool(.weather(.open))) } label: { AppIcon(bundleID: "com.apple.weather", side: 30).frame(width: 24, height: 26) }
                    .buttonStyle(.plain)
                    .help("Open Apple's Weather app")
                    .accessibilityLabel("Open Weather")
            }
            VStack(spacing: 0) {
                if store.isChoosing { search } else if let place = store.place, let forecast = store.forecast { report(place, forecast) } else {
                    VStack(spacing: 8) {
                        Text(store.place?.name ?? "").font(.system(size: 15, weight: .semibold))
                        Text(store.isStale ? "No connection. It tries again in a minute." : "Looking at the sky…").font(.system(size: 12)).ink(0.75)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !store.isChoosing, store.place != nil { footer } else { source }
            }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.isChoosing)
        .animation(Motion.crossFade, value: store.forecast)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button("Change Place") { send(.tool(.weather(.change))) }.buttonStyle(PillStyle())
            Button("Remove") { send(.tool(.weather(.forget))) }.buttonStyle(PillStyle()).help("Remove this place. Nothing is asked from the service any more")
            Spacer(minLength: 0)
            source
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }

    private var source: some View {
        Button { send(.tool(.weather(.openSource))) } label: { Text(store.isStale && store.forecast != nil ? "No connection. Last data by Open-Meteo.com" : "Weather data by Open-Meteo.com").font(.system(size: 9.5)).ink(0.65) }
            .buttonStyle(.plain)
    }

    /// From the search back to the weather, if there is one.
    private func leave() {
        guard store.isChoosing, store.place != nil else { return back() }
        store.stay()
        onKeys(false)
    }

    // MARK: Choosing

    private var search: some View {
        @Bindable var store = store
        return VStack(spacing: 6) {
            SearchField(prompt: "City or town", text: $store.query, isBusy: store.isSearching, takesKeys: store.place != nil, onKeys: onKeys)
            if store.results.isEmpty {
                Invitation(tool: .weather, title: store.isSearching || store.query.count < 2 ? "Where would you like to know the weather?" : store.isStale ? "No connection" : "No place with this name",
                           detail: "\(AppInfo.name) never asks where you are. Only the place you choose goes to Open-Meteo.")
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(store.results.enumerated()), id: \.element.id) { index, place in
                            ListRow(height: 36) {
                                onKeys(false)
                                send(.tool(.weather(.choose(index))))
                            } content: {
                                Image(systemName: "mappin.circle.fill").font(.system(size: 16)).foregroundStyle(Tone.blue.color).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(place.name).font(.system(size: 12.5, weight: .semibold))
                                    Text(place.region).font(.system(size: 10)).ink(0.7)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .modifier(SoftEnds())
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Forecast

    private func report(_ place: WeatherPlace, _ forecast: Forecast) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { send(.tool(.weather(.change))) } label: {
                        HStack(spacing: 4) {
                            Text(place.name).font(.system(size: 14, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).ink(0.6)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Choose another place")
                    .accessibilityLabel("\(place.name). Choose another place")
                    Text(WeatherText.temperature(forecast.now.temperature)).font(.system(size: 40, weight: .light, design: .rounded)).frame(height: 44)
                }
                SkySymbol(sky: forecast.now.sky, isDay: forecast.now.isDay, size: 36)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(forecast.now.sky.title).font(.system(size: 13, weight: .semibold))
                    Text("Feels like \(WeatherText.temperature(forecast.now.feels))")
                    Text("Wind \(WeatherText.wind(forecast.now.wind)) · Humidity \(SystemText.percent(forecast.now.humidity))")
                    if let sunrise = forecast.sunrise, let sunset = forecast.sunset { Text("Sun \(time(sunrise, forecast)) – \(time(sunset, forecast))") }
                }
                .font(.system(size: 10.5)).ink(0.85)
            }
            .lineLimit(1)
            .frame(height: 64)
            .padding(.horizontal, 8)
            .background { if forecast.now.sky.falls != nil, !reduceMotion { Falling(kind: forecast.now.sky.falls ?? .rain).accessibilityHidden(true) } }
            hours(forecast)
            week(forecast)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func time(_ date: Date, _ forecast: Forecast) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = forecast.zone
        return date.formatted(style)
    }

    private func hours(_ forecast: Forecast) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(forecast.hours.enumerated()), id: \.element.id) { index, hour in
                    VStack(spacing: 2) {
                        Text(index == 0 ? "Now" : WeatherText.hour(hour.date, zone: forecast.zone)).font(.system(size: 9.5, weight: .medium)).ink(0.75)
                        SkySymbol(sky: hour.sky, isDay: hour.isDay, size: 14).frame(height: 19)
                        Text(hour.rain >= 0.2 ? SystemText.percent(hour.rain) : " ").font(.system(size: 8.5, weight: .semibold).monospacedDigit()).foregroundStyle(Tone.blue.color)
                        Text(WeatherText.temperature(hour.temperature)).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .frame(width: 42)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(index == 0 ? "Now" : WeatherText.hour(hour.date, zone: forecast.zone)): \(WeatherText.temperature(hour.temperature)), \(hour.sky.title)")
                    .accessibilityAddTraits(.isStaticText)
                }
            }
        }
        .scrollIndicators(.never)
        .frame(height: 62)
        .mask { LinearGradient(stops: [.init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
    }

    /// The bars share one scale, so a cold day lies further left.
    private func week(_ forecast: Forecast) -> some View {
        let low = forecast.days.map(\.low).min() ?? 0, span = max((forecast.days.map(\.high).max() ?? 1) - low, 1)
        return VStack(spacing: 0) {
            ForEach(forecast.days) { day in
                HStack(spacing: 8) {
                    Text(WeatherText.day(day.date, zone: forecast.zone, now: .now)).font(.system(size: 11, weight: .semibold)).frame(width: 40, alignment: .leading)
                    SkySymbol(sky: day.sky, isDay: true, size: 12).frame(width: 20)
                    Text(day.rain >= 0.2 ? SystemText.percent(day.rain) : "").font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundStyle(Tone.blue.color).frame(width: 28, alignment: .leading)
                    Text(WeatherText.temperature(day.low)).ink(0.75).frame(width: 30, alignment: .trailing)
                    GeometryReader { space in
                        Capsule().fill(Palette.text.color.opacity(0.14))
                        Capsule().fill(Tone.apricot.color).frame(width: max(space.size.width * (day.high - day.low) / span, 4)).offset(x: space.size.width * (day.low - low) / span)
                    }
                    .frame(height: 4)
                    Text(WeatherText.temperature(day.high)).frame(width: 30, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .frame(height: 17)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(WeatherText.day(day.date, zone: forecast.zone, now: .now)): \(day.sky.title), \(WeatherText.temperature(day.low)) to \(WeatherText.temperature(day.high))")
                .accessibilityAddTraits(.isStaticText)
            }
        }
        .padding(.horizontal, 8)
    }
}

extension Sky {
    fileprivate var falls: Falling.Kind? {
        switch self {
        case .drizzle, .rain, .showers, .storm, .sleet: .rain
        case .snow: .snow
        default: nil
        }
    }
}

/// Rain or snow behind the temperature. Made of layers, because whatever moves in SwiftUI repaints the whole glass.
private struct Falling: NSViewRepresentable {
    enum Kind { case rain, snow }
    let kind: Kind

    func makeNSView(context: Context) -> SkyView { SkyView() }
    func updateNSView(_ view: SkyView, context: Context) { view.kind = kind }

    final class SkyView: NSView {
        var kind = Kind.rain { didSet { if kind != oldValue { rain() } } }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("SkyView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            rain()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { rain() }
        }

        private func rain() {
            guard bounds.width > 0 else { return }
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            let size = kind == .rain ? CGSize(width: 1, height: 11) : CGSize(width: 3, height: 3), count = 26
            for index in 0..<count {
                // Spread without a pattern, but the same every time.
                let part = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1), pace = (Double(index) * 0.377).truncatingRemainder(dividingBy: 1)
                let drop = CALayer(), fall = CABasicAnimation(keyPath: "position.y")
                drop.bounds = CGRect(origin: .zero, size: size)
                drop.cornerRadius = size.width / 2
                drop.position = CGPoint(x: bounds.width * part, y: -20)
                drop.backgroundColor = NSColor((kind == .rain ? Tone.blue : Palette.text).color).withAlphaComponent(kind == .rain ? 0.35 : 0.5).cgColor
                (fall.fromValue, fall.toValue, fall.repeatCount) = (bounds.height + 12, -12, .infinity)
                fall.duration = (kind == .rain ? 0.8 : 4) * (1 + 0.5 * pace)
                fall.beginTime = CACurrentMediaTime() - fall.duration * pace
                drop.add(fall, forKey: "fall")
                layer?.addSublayer(drop)
            }
        }
    }
}
