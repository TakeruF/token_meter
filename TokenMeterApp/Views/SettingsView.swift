import SwiftUI
import TokenMeterCore

/// The settings form shown in the main window's Settings tab. The standard ⌘,
/// command routes here instead of opening a separate Settings window.
struct SettingsView: View {
    let monitor: UsageMonitor
    @State private var settings = AppSettings.shared
    @State private var showingDeleteConfirmation = false

    private var enabledProviderIDs: [UsageProviderID] {
        UsageProviderID.allCases.filter { settings.enabledProviders().contains($0) }
    }

    private func visibilityBinding(_ id: UsageProviderID, _ surface: ProviderSurface) -> Binding<Bool> {
        Binding(
            get: { settings.shows(id, on: surface) },
            set: { settings.setShows(id, on: surface, $0) }
        )
    }

    /// The popover only exists behind the menu bar item, and Icon-only mode has no
    /// title for providers to appear in.
    private func canEdit(_ surface: ProviderSurface) -> Bool {
        switch surface {
        case .menuBar: return settings.showMenuBarExtra && settings.menuBarStyle != .iconOnly
        case .popover: return settings.showMenuBarExtra
        }
    }

    var body: some View {
        Form {
            Section("General") {
                AppLanguagePicker()
                // Only where the choice means something: English has no myriad words,
                // and an English UI formats as K/M/B whatever is stored here.
                if settings.appLanguage.supportsMyriadNotation {
                    TokenNotationPicker()
                }
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
            }

            Section("Providers") {
                Toggle(isOn: $settings.showClaudeCode) {
                    ProviderLabel(providerID: .claudeCode, font: .body, iconSize: 15)
                }
                Toggle(isOn: $settings.showCodex) {
                    ProviderLabel(providerID: .codex, font: .body, iconSize: 15)
                }
                Toggle("Show Codex Spark quotas", isOn: $settings.showCodexSparkQuota)
                    .padding(.leading, 28)
                    .disabled(!settings.showCodex)
                Toggle(isOn: $settings.showCopilotCli) {
                    ProviderLabel(providerID: .copilotCli, font: .body, iconSize: 15)
                }
                Text("GitHub Copilot CLI counts tokens only, and its models overlap Claude Code — enable it if you use Copilot in the terminal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $settings.showAntigravityCli) {
                    ProviderLabel(providerID: .antigravityCli, font: .body, iconSize: 15)
                }
                Toggle("Show Claude & GPT quotas", isOn: $settings.showAntigravityPartnerQuota)
                    .padding(.leading, 28)
                    .disabled(!settings.showAntigravityCli || !settings.antigravityQuotaEnabled)
                Toggle(isOn: $settings.showKimiCode) {
                    ProviderLabel(providerID: .kimiCode, font: .body, iconSize: 15)
                }
                Toggle(isOn: $settings.showZCode) {
                    ProviderLabel(providerID: .zcode, font: .body, iconSize: 15)
                }
                Text("Kimi Code CLI and ZCode count tokens only — enable them if you use those tools.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                if enabledProviderIDs.isEmpty {
                    Text("No providers enabled")
                        .foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                        GridRow {
                            Text("Provider")
                            ForEach(ProviderSurface.allCases) { surface in
                                Text(surface.displayName)
                                    .gridColumnAlignment(.center)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        ForEach(enabledProviderIDs) { id in
                            GridRow {
                                ProviderLabel(providerID: id, font: .body, iconSize: 15)
                                ForEach(ProviderSurface.allCases) { surface in
                                    Toggle(isOn: visibilityBinding(id, surface)) {
                                        Text(verbatim: "\(id.displayName) — \(surface.displayName)")
                                    }
                                    .labelsHidden()
                                    .toggleStyle(.checkbox)
                                    .disabled(!canEdit(surface))
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Show providers in")
            } footer: {
                Text("Hiding a provider here keeps collecting its usage. For example, show only Codex in the menu bar and still see Claude in the popover. Dashboard and widgets always include every enabled provider.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Menu bar") {
                Toggle("Show Token Meter in the menu bar", isOn: $settings.showMenuBarExtra)

                if !settings.showMenuBarExtra {
                    Label(
                        "With the menu bar item hidden, Token Meter keeps a Dock icon so you can still open this window.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Picker("Format", selection: $settings.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!settings.showMenuBarExtra)

                Toggle("Show Meter icon", isOn: $settings.showMenuBarIcon)
                    .disabled(!canEdit(.menuBar))
                Toggle("Remaining usage percentage", isOn: $settings.menuBarShowPercentage)
                    .disabled(!canEdit(.menuBar))

                if settings.menuBarShowPercentage {
                    Picker("Percentage window", selection: $settings.menuBarLimitWindow) {
                        ForEach(MenuBarLimitWindow.allCases) { window in
                            Text(window.displayName).tag(window)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!canEdit(.menuBar))

                    Label(
                        "This selection applies to Claude Code, Codex, and Antigravity (its Gemini limits). Codex Pro 100 / 200 / 500 always show their weekly limit because they have no account-wide 5-hour limit.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Today's token count", isOn: $settings.menuBarShowTokens)
                    .disabled(!canEdit(.menuBar))
                Toggle("Countdown to the selected limit reset", isOn: $settings.menuBarShowReset)
                    .disabled(!canEdit(.menuBar))

                LabeledContent("Preview") {
                    MenuBarLabel(monitor: monitor)
                        .font(.callout)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                }
            }

            Section("Claude plan usage") {
                Toggle("Use Claude Code sign-in for usage checks", isOn: $settings.claudeOAuthUsageEnabled)
                Label(
                    "When enabled, Token Meter reads Claude Code-credentials from macOS Keychain and sends the access token only to api.anthropic.com/api/oauth/usage. A copy of the access token is kept only in Token Meter's own Keychain item, so macOS asks less often. It is never logged or included in the widget snapshot, and is deleted when you turn this off.",
                    systemImage: "lock.shield"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Text("This integration uses an OAuth endpoint that Anthropic may change without notice. Turn it off here at any time to stop Keychain and network access.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Until a deliberate read has succeeded, macOS will raise its
                // Keychain dialog from whichever background refresh gets there
                // first. Offering the same read as a button puts the user in front
                // of it instead.
                if needsKeychainGrant {
                    ClaudeConnectButton(blocker: .keychainAccess) {
                        Task { await monitor.refresh(reason: .manual) }
                    }
                }
            }
            .disabled(!settings.showClaudeCode)

            Section("Antigravity quota") {
                Toggle("Use agy to check the Antigravity quota", isOn: $settings.antigravityQuotaEnabled)
                Label(
                    "When enabled, Token Meter runs agy usage about every 5 minutes. agy asks Google for your 5-hour and weekly limits with its own sign-in; Token Meter never reads that sign-in.",
                    systemImage: "lock.shield"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Text("Token counts come from the local conversation history either way. Turn this off at any time to stop running agy.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!settings.showAntigravityCli)

            Section("Time windows") {
                Toggle("Show the 5-hour window", isOn: $settings.showFiveHourWindow)
                Toggle("Show the weekly window", isOn: $settings.showWeeklyWindow)
                Label(
                    "Token window rows are counted from local logs. Claude plan percentages and resets are shown separately and come from Anthropic when OAuth usage checks are enabled.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section("Widget") {
                Toggle("Show token counts", isOn: $settings.widgetShowTokens)
                Toggle("Show reset time", isOn: $settings.widgetShowReset)
                // Liquid Glass exists only on macOS 26+, so the choice is offered
                // there alone; older systems stay on the solid background.
                if #available(macOS 26.0, *) {
                    Picker("Widget background", selection: $settings.widgetBackgroundStyle) {
                        Text("Solid").tag(WidgetBackgroundStyle.solid)
                        Text("Clear (Liquid Glass)").tag(WidgetBackgroundStyle.clear)
                    }
                    .onChange(of: settings.widgetBackgroundStyle) { _, _ in
                        monitor.publishSnapshot()
                    }
                }
            }

            Section("Notifications") {
                Toggle("Warn at 20% remaining", isOn: $settings.notifyAt20)
                Toggle("Warn at 10% remaining", isOn: $settings.notifyAt10)
                Toggle("Warn at 5% remaining", isOn: $settings.notifyAt5)
                Toggle("Notify when a quota resets", isOn: $settings.notifyOnReset)
                Toggle("Notify on data errors", isOn: $settings.notifyOnError)
                Label(
                    "Each threshold fires once per quota cycle. Claude alerts require the optional OAuth usage integration.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section("Refresh") {
                Picker("Interval", selection: $settings.refreshInterval) {
                    ForEach(AppSettings.refreshIntervalOptions, id: \.self) { seconds in
                        Text(intervalLabel(seconds)).tag(seconds)
                    }
                }
                .onChange(of: settings.refreshInterval) { _, _ in
                    monitor.refreshIntervalChanged()
                }
                Text("Logs are also watched for changes, so this is only a backstop.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Data") {
                Picker("Keep history for", selection: $settings.retentionDays) {
                    ForEach(AppSettings.retentionOptions, id: \.self) { days in
                        Text(AppLocalization.format("%d days", days)).tag(days)
                    }
                }
                LabeledContent("Stored events", value: "\(monitor.storedEventCount)")

                Button("Re-detect data sources") {
                    Task {
                        await monitor.detectDataSources()
                        await monitor.refresh(reason: .manual)
                    }
                }
                Button("Delete all history…", role: .destructive) {
                    showingDeleteConfirmation = true
                }
                Text("Deleting removes stored token counts only. The CLI logs on disk are untouched, so history rebuilds on the next refresh.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Updates") {
                LabeledContent("Version", value: appVersion)
                UpdaterSettingsView(updater: AppUpdater.shared.updater)
            }

            Section("Setup") {
                Button("Run the setup guide again") {
                    settings.hasCompletedSetup = false
                    MainWindowRouter.shared.selection = .dashboard
                }
                Text("Reopens the welcome flow, including command-line tool installation steps for any provider that isn't set up yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Diagnostics") {
                DisclosureGroup("Show diagnostic information") {
                    DiagnosticsContent(monitor: monitor)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 420)
        .confirmationDialog(
            "Delete all stored usage history?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { monitor.deleteAllHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }

    /// Offer the Keychain step until one deliberate read has worked — and again if
    /// a later refresh was denied, since the approval can be withdrawn in Keychain
    /// Access, or lost when the app is replaced by a differently signed build.
    private var needsKeychainGrant: Bool {
        guard settings.showClaudeCode, settings.claudeOAuthUsageEnabled else { return false }
        if monitor.states[.claudeCode]?.snapshot?.quotaError == .keychainAccessDenied { return true }
        return !settings.claudeKeychainGranted
    }

    private func intervalLabel(_ seconds: TimeInterval) -> String {
        seconds < 3600
            ? AppLocalization.format("%d minutes", Int(seconds / 60))
            : AppLocalization.format("%d hour", Int(seconds / 3600))
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
}

/// Exactly where the data comes from and what is missing — the first stop when a
/// number looks wrong.
struct DiagnosticsContent: View {
    let monitor: UsageMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            group("Storage") {
                row("Database", monitor.databasePath)
                row("Stored events", "\(monitor.storedEventCount)")
                row("Widget snapshot", monitor.snapshotPath)
                row(
                    "App Group",
                    monitor.usingAppGroup
                        ? AppLocalization.format("Active (%@)", TokenMeterPaths.appGroupID)
                        : AppLocalization.string("Unavailable — using a local fallback; the widget cannot read this")
                )
            }

            ForEach(UsageProviderID.allCases) { id in
                if let state = monitor.states[id] {
                    group(id.displayName) {
                        row("Status", AppLocalization.string(state.availability.headline))
                        row("Detail", AppLocalization.providerDetail(state.availability.detail))
                        row("Source", state.snapshot.map { AppLocalization.string($0.source.displayName) } ?? "—")
                        row("Publishes quota", AppLocalization.string(state.snapshot?.hasQuotaInformation == true ? "Yes" : "No"))
                        if id == .claudeCode {
                            row("OAuth usage", AppLocalization.string(state.snapshot?.quotaIntegrationEnabled == true ? "Enabled" : "Disabled"))
                            row("OAuth cache", AppLocalization.string(state.snapshot?.quotaIsCached == true ? "Cached" : "Current / unavailable"))
                            row(
                                "Quota updated",
                                state.snapshot?.quotaUpdatedAt?.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(AppLocalization.dateTimeLocale)) ?? AppLocalization.string("Never")
                            )
                        }
                        row("5-hour window", describe(state.snapshot?.shortWindowUsage))
                        row("Weekly window", describe(state.snapshot?.weeklyWindowUsage))
                        row("Model", state.snapshot?.modelName ?? "—")
                        row(
                            "Last update",
                            state.lastSuccessfulUpdate.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(AppLocalization.dateTimeLocale)) } ?? AppLocalization.string("Never")
                        )
                        if let error = state.lastError {
                            row("Last error", error)
                        }
                        row("Path", id == .claudeCode
                            ? TokenMeterPaths.claudeProjects.path
                            : TokenMeterPaths.codexSessions.path)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 6)
    }

    /// Spells out where the window's edges came from, so a reported reset time and an
    /// estimated one can never be mistaken for each other while debugging.
    private func describe(_ usage: TokenWindowUsage?) -> String {
        guard let usage else { return "—" }
        var text = AppLocalization.format(
            "%d tokens since %@",
            usage.tokens,
            usage.start.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(AppLocalization.dateTimeLocale))
        )
        if let resetsAt = usage.resetsAt {
            let origin = AppLocalization.string(usage.boundary == .reported ? "reported" : "estimated")
            text += AppLocalization.format(
                ", resets %@ (%@)",
                resetsAt.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(AppLocalization.dateTimeLocale)),
                origin
            )
        } else {
            text += AppLocalization.string(", rolling (no reset)")
        }
        return text
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LocalizedStringKey(title)).font(.subheadline.weight(.semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(LocalizedStringKey(label))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.caption)
                .monospaced()
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }
}
