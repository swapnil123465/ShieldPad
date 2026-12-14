import SwiftUI
import WebKit

struct ShieldBrowserView: View {
    @StateObject private var controller = ShieldBrowserController()
    @State private var addressInput: String = ""
    @FocusState private var isAddressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar

            if controller.isLoading {
                ProgressView(value: max(0.05, controller.estimatedProgress))
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
            }

            ZStack(alignment: .bottom) {
                if controller.urlString.isEmpty {
                    browserHomeView
                } else {
                    ShieldWebViewRepresentable(webView: controller.webView)
                }

                VStack(spacing: 10) {
                    if controller.isDownloading, let filename = controller.activeDownloadName {
                        activeDownloadBanner(filename: filename, progress: controller.activeDownloadProgress)
                    } else if let downloadedURL = controller.lastDownloadedFileURL {
                        completedDownloadBanner(fileURL: downloadedURL)
                    } else if let err = controller.downloadErrorMessage {
                        downloadErrorBanner(message: err)
                    }

                    if let blockedHost = controller.lastBlockedPopupReason {
                        blockedPopupToast(host: blockedHost)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.lastBlockedPopupReason)
        .animation(.easeInOut(duration: 0.2), value: controller.isDownloading)
        .animation(.easeInOut(duration: 0.2), value: controller.lastDownloadedFileURL)
        .onChange(of: controller.urlString) { newValue in
            if !isAddressFocused {
                addressInput = newValue
            }
        }
        .navigationTitle("Shield Browser")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                controller.webView.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!controller.canGoBack)
            .opacity(controller.canGoBack ? 1.0 : 0.35)

            Button {
                controller.webView.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!controller.canGoForward)
            .opacity(controller.canGoForward ? 1.0 : 0.35)

            Button {
                addressInput = ""
                controller.goHome()
            } label: {
                Image(systemName: "house")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Image(systemName: controller.strictPopupMode ? "checkmark.shield.fill" : "shield")
                    .foregroundStyle(controller.strictPopupMode ? .blue : .secondary)

                TextField("Search or enter website (e.g. hdhub4u...)", text: $addressInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($isAddressFocused)
                    .onSubmit {
                        isAddressFocused = false
                        controller.navigate(to: addressInput)
                    }

                if !addressInput.isEmpty && isAddressFocused {
                    Button {
                        addressInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    if controller.isLoading {
                        controller.webView.stopLoading()
                    } else if !controller.urlString.isEmpty {
                        controller.webView.reload()
                    }
                } label: {
                    Image(systemName: controller.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                controller.toggleStrictMode()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "hand.raised.fill")
                        .font(.caption)
                    Text(controller.strictPopupMode ? "Strict · \(controller.blockedCount)" : "Relaxed · \(controller.blockedCount)")
                        .font(.caption.bold())
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(controller.strictPopupMode ? Color.blue.opacity(0.16) : Color.secondary.opacity(0.16))
                .foregroundStyle(controller.strictPopupMode ? .blue : .secondary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Toggle Strict Popup Shield")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: .systemBackground))
        .overlay(Divider(), alignment: .bottom)
    }

    private var browserHomeView: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 36)

                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.blue.gradient)

                VStack(spacing: 6) {
                    Text("Shield Browser")
                        .font(.title.bold())
                    Text("Zero-Popup AdGuard WebKit Browser")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 16) {
                    Label(
                        controller.isRulesReady ? "\(controller.rulesCompiledCount) AdGuard rules active" : "Loading rules…",
                        systemImage: "bolt.shield.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)

                    Label("Strict Popup Firewall ON", systemImage: "macwindow.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(Capsule())

                VStack(alignment: .leading, spacing: 10) {
                    Text("Quick Links")
                        .font(.headline)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        quickLinkCard(title: "AdBlock Test", subtitle: "canyoublockit.com", url: "https://canyoublockit.com/testing/", icon: "checkmark.seal.fill", tint: .green)
                        quickLinkCard(title: "DuckDuckGo", subtitle: "Private Search", url: "https://duckduckgo.com", icon: "magnifyingglass", tint: .orange)
                        quickLinkCard(title: "Google", subtitle: "Web Search", url: "https://www.google.com", icon: "globe", tint: .blue)
                        quickLinkCard(title: "Popup Test", subtitle: "popuptest.com", url: "https://www.popuptest.com", icon: "macwindow", tint: .purple)
                    }
                }
                .frame(maxWidth: 680)
                .padding(.top, 8)

                Text("Tip: Any cross-origin popup or ad redirect is blocked automatically. If you ever need an external download link, tap \"Allow Once\" in the bottom banner.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 540)
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func quickLinkCard(title: String, subtitle: String, url: String, icon: String, tint: Color) -> some View {
        Button {
            addressInput = url
            controller.navigate(to: url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(tint.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func activeDownloadBanner(filename: String, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.blue)
                Text("Downloading \(filename)")
                    .font(.caption.bold())
                    .lineLimit(1)
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(.caption)
                    .monospacedDigit()
                    .bold()
                    .foregroundStyle(.secondary)
                Button("Cancel") {
                    controller.cancelActiveDownload()
                }
                .font(.caption.bold())
                .foregroundStyle(.red)
            }
            ProgressView(value: max(0.02, progress))
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .frame(maxWidth: 560)
    }

    private func completedDownloadBanner(fileURL: URL) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 1) {
                Text("Saved to Files → ShieldPad → Downloads")
                    .font(.caption.bold())
                Text(fileURL.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            ShareLink(item: fileURL) {
                Label("Share", systemImage: "square.and.arrow.up")
                    .font(.caption.bold())
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                controller.dismissDownloadBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .frame(maxWidth: 560)
    }

    private func downloadErrorBanner(message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text("Download failed: \(message)")
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button {
                controller.dismissDownloadBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .frame(maxWidth: 560)
    }

    private func blockedPopupToast(host: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 1) {
                Text("Blocked popup / redirect")
                    .font(.caption.bold())
                Text(host)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button("Allow Once") {
                controller.allowLastBlockedPopupOnce()
            }
            .font(.caption.bold())
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                controller.dismissToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .frame(maxWidth: 520)
    }
}

private struct ShieldWebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
