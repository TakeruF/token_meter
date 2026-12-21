import SwiftUI
import TokenMeterCore

struct MenuBarContentView: View {
    let monitor: UsageMonitor
    @State private var settings = AppSettings.shared
    @Environment(\.openWindow) private var openWindow
    /// Natural height of the provider cards, measured so the scroll area can hug
    /// its content and only start scrolling once the screen runs out.
    @State private var cardsHeight: CGFloat = 0

    private var visibleProviders: [UsageProviderID] {
        settings.providers(on: .popover)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if let fatal = monitor.fatalError {
                ErrorBanner(message: fatal)
            } else if settings.enabledProviders().isEmpty {
                Text("No providers enabled. Turn one on in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else if visibleProviders.isEmpty {
                Text("All providers are hidden here. Choose which to show in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                // With several providers the cards outgrow the screen. A menu bar
                // window cannot extend past it, so without a scroll area the lower
                // cards and the footer become unreachable.
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(visibleProviders) { id in
                            ProviderCard(
                                state: monitor.states[id],
                                providerID: id,
                                onRefresh: { Task { await monitor.refresh(reason: .manual) } }
                            )
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                // `.hidden` still shows the scroller when a mouse is connected or
                // "Show scroll bars: Always" is set, and it overlaps the card text.
                .scrollIndicators(.never)
                .frame(height: min(cardsHeight, maxCardsHeight))
            }

            Divider()
            footer
        }
        .padding(12)
        .frame(width: 340)
    }

    /// Room left for the cards on the screen showing the menu bar, after the
    /// header, footer, padding and a margin below the menu bar.
    private var maxCardsHeight: CGFloat {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let available = screen?.visibleFrame.height ?? 800
        return max(240, available - 130)
    }

    private var header: some View {
        HStack {
            Label("Token Meter", systemImage: "gauge.with.dots.needle.33percent")
                .font(.headline)
            Spacer()
            Button {
                Task { await monitor.refresh(reason: .manual) }
            } label: {
                if monitor.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(monitor.isRefreshing)
            .help("Refresh now")
            .accessibilityLabel("Refresh now")
        }
    }

    private var footer: some View {
        HStack {
            Button("Dashboard") {
                MainWindowRouter.shared.show(.dashboard, using: openWindow)
            }
                .buttonStyle(.borderless)

            Spacer()

            Button {
                MainWindowRouter.shared.show(.settings, using: openWindow)
            } label: {
                Image(systemName: "gearshape")
            }
                .buttonStyle(.borderless)
                .help("Settings")
                .accessibilityLabel("Settings")

            Button("Quit") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.borderless)
        }
        .font(.callout)
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
}
