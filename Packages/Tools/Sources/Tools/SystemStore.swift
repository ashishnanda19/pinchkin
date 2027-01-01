import AppKit
import Core
import Observation

/// Looks at the Mac only while someone looks at the numbers.
@MainActor
@Observable
public final class SystemStore {
    private(set) var reading = SystemReading()
    private(set) var hasLooked = false
    @ObservationIgnored private let source: any SystemSource
    @ObservationIgnored private var watching: Task<Void, Never>?

    public init(source: any SystemSource) { self.source = source }

    func setInView(_ inView: Bool) {
        guard inView != (watching != nil) else { return }
        watching?.cancel()
        watching = nil
        guard inView else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                guard let source = self?.source else { return }
                let new = await source.reading()
                guard !Task.isCancelled, let self else { return }
                if new != reading { reading = new }
                if !hasLooked { hasLooked = true }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
