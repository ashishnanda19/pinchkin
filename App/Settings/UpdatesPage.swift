import Core
import SwiftUI
import Updates

struct UpdatesPage: View {
    let updates: UpdateStore
    let send: (AppAction) -> Void

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                if let release = offered {
                    Button("Install and Reopen") { send(.update(.install)) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint("Installs version \(release.version)")
                } else {
                    Button("Check for Updates") { send(.update(.check)) }.disabled(updates.isBusy)
                }
            }
            .padding(.vertical, 6)
            switch updates.state {
            case .checking, .installing: ProgressView().progressViewStyle(.linear).accessibilityLabel(title)
            case .downloading(_, let part): ProgressView(value: part).accessibilityLabel(title)
            case .idle, .upToDate, .available, .failed, .updated: EmptyView()
            }
        } footer: {
            footer("\(AppInfo.name) looks for updates only when you ask it to.")
        }
        if let release = offered, !release.notes.isEmpty {
            Section("New in version \(release.version)") {
                ForEach(release.notes.split(separator: "\n"), id: \.self) { Text(String($0)) }
            }
        }
        Section {
            if let feed = updates.feed {
                LabeledContent("Updates come from") {
                    Text(feed.isOnThisMac ? "\(feed.place)\non this Mac" : feed.place).multilineTextAlignment(.trailing).textSelection(.enabled)
                }
            }
        } footer: {
            if !updates.keepsPermissions {
                footer("Your settings, files and lyrics stay. macOS asks again for permissions such as Calendar, because this version has no permanent signature yet.")
            }
        }
    }

    private var offered: Release? {
        if case .available(let release) = updates.state { release } else { nil }
    }

    private var title: String {
        switch updates.state {
        case .idle: "Version \(AppInfo.version)"
        case .checking: "Checking…"
        case .upToDate: "You have the latest version"
        case .available(let release): "Version \(release.version) is available"
        case .downloading(let release, _): "Downloading version \(release.version)…"
        case .installing(let release): "Installing version \(release.version)…"
        case .failed(.nothingPublished): "No update yet"
        case .failed(.needsNewerSystem): "Your macOS is too old for the update"
        case .failed: "The update did not work"
        case .updated: "Updated to version \(AppInfo.version)"
        }
    }

    private var detail: String {
        switch updates.state {
        case .idle: "See whether there is a newer one."
        case .checking, .upToDate: "You have version \(AppInfo.version)."
        case .available(let release): "You have version \(AppInfo.version). The download is \(release.size.formatted(.byteCount(style: .file)))."
        case .downloading, .installing: "\(AppInfo.name) then closes and opens again by itself."
        case .updated(let old): "You had version \(old) before."
        case .failed(let error): explanation(error)
        }
    }

    private func explanation(_ error: UpdateError) -> String {
        switch error {
        case .nothingPublished: "Nothing has been published. You have version \(AppInfo.version)."
        case .unreachable: "The place with the updates cannot be reached. Try again later."
        case .notGenuine: "This update does not come from the makers of \(AppInfo.name). Nothing was installed."
        case .damaged: "The download is damaged. Nothing was installed. Try again."
        case .needsNewerSystem(let system): "The new version needs macOS \(system) or later."
        case .notReplaceable: "macOS does not allow replacing the app here. Move \(AppInfo.name) to the Applications folder and try again."
        case .failed(let reason): reason
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}
