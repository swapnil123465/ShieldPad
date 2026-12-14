import SwiftUI
import UIKit

enum SidebarDestination: String, CaseIterable, Identifiable {
    case browser = "Shield Browser"
    case dashboard = "Protection"
    case customBlocklist = "Blocked Domains"
    case allowlist = "Allowed Sites"
    case setup = "Safari Setup"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .browser: return "globe"
        case .dashboard: return "shield.checkered"
        case .customBlocklist: return "hand.raised.fill"
        case .allowlist: return "checkmark.circle.fill"
        case .setup: return "safari.fill"
        }
    }
}

struct ContentView: View {
    @ObservedObject var viewModel: ShieldViewModel
    @State private var selection: SidebarDestination? = .browser
    @State private var columnVisibility: NavigationSplitViewVisibility = .detailOnly

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(SidebarDestination.allCases, selection: $selection) { item in
                NavigationLink(value: item) {
                    Label(item.rawValue, systemImage: item.systemImage)
                }
            }
            .navigationTitle("ShieldPad")
        } detail: {
            switch selection ?? .browser {
            case .browser:
                ShieldBrowserView()
            case .dashboard:
                DashboardView(viewModel: viewModel, onOpenSetup: { selection = .setup })
            case .customBlocklist:
                DomainListView(
                    title: "Custom Blocked Domains",
                    subtitle: "Block all network requests and popups to any domain you add here.",
                    placeholder: "e.g. annoying-ads.com",
                    emptyTitle: "No Custom Blocked Domains",
                    emptySubtitle: "Built-in lists already cover major ad & popup networks. Add extra domains here anytime.",
                    domains: viewModel.settings.customBlockedDomains,
                    errorMessage: viewModel.errorMessage,
                    onAdd: { viewModel.addCustomBlockedDomain($0) },
                    onDelete: { viewModel.removeCustomBlockedDomains(at: $0) }
                )
            case .allowlist:
                DomainListView(
                    title: "Allowed Sites",
                    subtitle: "ShieldPad pauses ad and popup blocking on sites listed here.",
                    placeholder: "e.g. trusted-site.com",
                    emptyTitle: "No Allowed Sites",
                    emptySubtitle: "All websites are currently protected. Add a domain here if a site needs ads or popups enabled.",
                    domains: viewModel.settings.allowlistedDomains,
                    errorMessage: viewModel.errorMessage,
                    onAdd: { viewModel.addAllowlistedDomain($0) },
                    onDelete: { viewModel.removeAllowlistedDomains(at: $0) }
                )
            case .setup:
                SafariSetupView(viewModel: viewModel)
            }
        }
    }
}

private struct DashboardView: View {
    @ObservedObject var viewModel: ShieldViewModel
    let onOpenSetup: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                statusHeaderCard

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                    MetricTile(
                        title: "Active Filter Rules",
                        value: "\(viewModel.activeRuleCount)",
                        icon: "line.3.horizontal.decrease.circle.fill",
                        tint: .blue
                    )
                    MetricTile(
                        title: "Popups & Elements Blocked",
                        value: "\(viewModel.settings.totalBlockedByWebExtension)",
                        icon: "sparkles.rectangle.stack.fill",
                        tint: .indigo
                    )
                    MetricTile(
                        title: "Custom Rules",
                        value: "\(viewModel.settings.customBlockedDomains.count + viewModel.settings.allowlistedDomains.count)",
                        icon: "slider.horizontal.3",
                        tint: .teal
                    )
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Protection Layers")
                        .font(.headline)

                    VStack(spacing: 0) {
                        ProtectionToggleRow(
                            title: "Banner & Network Ads",
                            subtitle: "Blocks major ad servers, native ad widgets, and programmatic ad frames natively in WebKit.",
                            icon: "rectangle.slash.fill",
                            tint: .blue,
                            isOn: Binding(
                                get: { viewModel.settings.blockAds },
                                set: { viewModel.updateToggle(\.blockAds, to: $0) }
                            )
                        )
                        Divider().padding(.leading, 52)

                        ProtectionToggleRow(
                            title: "Popups, Popunders & Redirects",
                            subtitle: "Stops popunder networks, unsolicited window.open tabs, and invisible clickjacking layers.",
                            icon: "macwindow.badge.plus",
                            tint: .orange,
                            isOn: Binding(
                                get: { viewModel.settings.blockPopupsAndRedirects },
                                set: { viewModel.updateToggle(\.blockPopupsAndRedirects, to: $0) }
                            )
                        )
                        Divider().padding(.leading, 52)

                        ProtectionToggleRow(
                            title: "Cosmetic Ad Cleanup",
                            subtitle: "Collapses empty ad boxes, floating video ads, and sticky banners without leaving blank gaps.",
                            icon: "wand.and.stars",
                            tint: .purple,
                            isOn: Binding(
                                get: { viewModel.settings.blockCosmeticOverlays },
                                set: { viewModel.updateToggle(\.blockCosmeticOverlays, to: $0) }
                            )
                        )
                        Divider().padding(.leading, 52)

                        ProtectionToggleRow(
                            title: "Cookie & Newsletter Nags",
                            subtitle: "Hides intrusive consent walls, exit-intent modals, and scroll-locking subscribe overlays.",
                            icon: "bell.slash.fill",
                            tint: .pink,
                            isOn: Binding(
                                get: { viewModel.settings.blockAnnoyancesAndCookieNags },
                                set: { viewModel.updateToggle(\.blockAnnoyancesAndCookieNags, to: $0) }
                            )
                        )
                        Divider().padding(.leading, 52)

                        ProtectionToggleRow(
                            title: "Analytics & Social Trackers",
                            subtitle: "Blocks third-party tracking scripts, behavioral pixels, and cross-site beacons.",
                            icon: "eye.slash.fill",
                            tint: .green,
                            isOn: Binding(
                                get: { viewModel.settings.blockTrackers },
                                set: { viewModel.updateToggle(\.blockTrackers, to: $0) }
                            )
                        )
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if let banner = viewModel.statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text(banner)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Protection")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task {
                        await viewModel.applyAndReloadRules(silent: false)
                        await viewModel.refreshExtensionState()
                    }
                } label: {
                    if viewModel.isReloading {
                        ProgressView()
                    } else {
                        Label("Sync Safari", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isReloading)
            }
        }
    }

    private var statusHeaderCard: some View {
        let enabled = viewModel.isContentBlockerEnabled == true
        return HStack(spacing: 16) {
            Image(systemName: enabled ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 38))
                .foregroundStyle(enabled ? .green : .orange)

            VStack(alignment: .leading, spacing: 4) {
                Text(enabled ? "Safari Protection Active" : "Enable Extensions in Safari")
                    .font(.title3.bold())
                Text(
                    enabled
                        ? "Both native WebKit blocking and the Safari Popup Shield can now filter pages."
                        : "Turn on ShieldPad Content Blocker and ShieldPad Popup Shield inside iPad Settings."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if !enabled {
                Button("Setup Guide", action: onOpenSetup)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct MetricTile: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ProtectionToggleRow: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(tint.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

private struct DomainListView: View {
    let title: String
    let subtitle: String
    let placeholder: String
    let emptyTitle: String
    let emptySubtitle: String
    let domains: [String]
    let errorMessage: String?
    let onAdd: (String) -> Bool
    let onDelete: (IndexSet) -> Void

    @State private var inputText = ""

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack {
                        TextField(placeholder, text: $inputText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(submit)

                        Button("Add", action: submit)
                            .buttonStyle(.borderedProminent)
                            .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Domains (\(domains.count))") {
                if domains.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(emptyTitle)
                            .font(.headline)
                        Text(emptySubtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    ForEach(domains, id: \.self) { domain in
                        Label(domain, systemImage: "globe")
                    }
                    .onDelete(perform: onDelete)
                }
            }
        }
        .navigationTitle(title)
    }

    private func submit() {
        if onAdd(inputText) {
            inputText = ""
        }
    }
}

private struct SafariSetupView: View {
    @ObservedObject var viewModel: ShieldViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Activate ShieldPad in Safari")
                        .font(.title2.bold())
                    Text("iPadOS requires enabling extensions once in Settings so Safari can filter ads and popups across every tab.")
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 14) {
                    SetupStepRow(
                        number: 1,
                        title: "Open iPad Settings → Apps → Safari → Extensions",
                        detail: "On iPadOS 16–17, look under Settings → Safari → Extensions."
                    )
                    SetupStepRow(
                        number: 2,
                        title: "Enable ShieldPad Content Blocker",
                        detail: "Provides zero-overhead native WebKit blocking for ad networks, trackers, and popunder domains."
                    )
                    SetupStepRow(
                        number: 3,
                        title: "Enable ShieldPad Popup Shield",
                        detail: "Stops JavaScript popups, popunders, clickjacking overlays, and unlocks the Element Zapper."
                    )
                    SetupStepRow(
                        number: 4,
                        title: "Set Permissions to \"All Websites\" → Allow",
                        detail: "Inside ShieldPad Popup Shield settings, tap All Websites and choose Allow so popups are blocked automatically on every page."
                    )
                    SetupStepRow(
                        number: 5,
                        title: "Use \"Zap Element\" for Stubborn Ads",
                        detail: "In Safari, tap the Extensions icon in the address bar → ShieldPad Popup Shield → Zap Element on Page to permanently hide any custom banner or modal."
                    )
                }
                .padding(18)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                HStack(spacing: 12) {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Open iPad Settings", systemImage: "gear")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        Task { await viewModel.refreshExtensionState() }
                    } label: {
                        Label("Check Status", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Safari Setup")
    }
}

private struct SetupStepRow: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.accentColor)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
