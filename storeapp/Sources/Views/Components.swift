//
//  Components.swift
//  StickContainer (integrated store) — StikStore-style UI components
//
//  Shared building blocks ported from the StikStore screenshots:
//  top status pills, large title header, floating pill tab bar,
//  expiry pill, GET pill button and white card rows. iPad: content
//  is width-capped and centered; the tab bar floats centered.
//

import SwiftUI

// MARK: - Colors (StikStore palette)

extension Color {
    /// Very light gray page background.
    static let stikBackground = Color(red: 0.945, green: 0.945, blue: 0.965)
    /// Light green used by the status / expiry pills.
    static let stikPillGreen = Color(red: 0.885, green: 0.965, blue: 0.90)
    static let stikPillGreenText = Color(red: 0.13, green: 0.62, blue: 0.28)
    static let stikDotGreen = Color(red: 0.25, green: 0.78, blue: 0.38)
}

// MARK: - Status pills header

/// The two pills at the very top (remaining days / connection) plus
/// the large bold screen title, as seen on every StikStore screen.
struct StatusHeaderView: View {
    let title: String
    /// Left pill text, e.g. "あと6日". Nil hides the pill.
    var leftPillText: String?
    var leftPillIsWarning: Bool = false
    @State private var connected = DeviceLink.shared.isConnected

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if let leftPillText {
                    StatusPill(text: leftPillText,
                               dotColor: leftPillIsWarning ? .orange : .stikDotGreen,
                               textColor: leftPillIsWarning ? .orange : .stikPillGreenText)
                }
                Spacer()
                StatusPill(text: connected ? "接続中" : "未接続",
                           dotColor: connected ? .stikDotGreen : .gray,
                           textColor: connected ? .stikPillGreenText : .secondary)
            }
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.primary)
        }
        .task {
            // Keep the connection pill fresh while the header is on screen.
            while !Task.isCancelled {
                connected = DeviceLink.shared.isConnected
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    let dotColor: Color
    let textColor: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.stikPillGreen, in: Capsule())
        .overlay {
            Capsule().stroke(Color.white, lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
    }
}

// MARK: - Expiry pill (My Apps rows)

/// Green "あと7日" pill shown on managed app rows. Turns orange at
/// 2 days or less, red once expired.
struct ExpiryPill: View {
    let daysRemaining: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "calendar")
                .font(.system(size: 11, weight: .semibold))
            Text(daysRemaining > 0 ? "あと\(daysRemaining)日" : "期限切れ")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(background, in: Capsule())
    }

    private var foreground: Color {
        if daysRemaining <= 0 { return Color(red: 0.80, green: 0.22, blue: 0.18) }
        if daysRemaining <= 2 { return Color(red: 0.85, green: 0.50, blue: 0.10) }
        return .stikPillGreenText
    }

    private var background: Color {
        if daysRemaining <= 0 { return Color(red: 0.99, green: 0.90, blue: 0.89) }
        if daysRemaining <= 2 { return Color(red: 0.99, green: 0.94, blue: 0.86) }
        return .stikPillGreen
    }
}

// MARK: - GET pill button (Browse rows)

struct GetPillButton: View {
    var title: String = "入手"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(SettingsStore.accentColor)
                .padding(.horizontal, 20)
                .padding(.vertical, 7)
                .background(SettingsStore.accentColor.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Search field (StikStore style)

struct StikSearchField: View {
    @Binding var text: String
    var prompt: String = "検索"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(red: 0.905, green: 0.905, blue: 0.925), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Floating pill tab bar

enum StickTab: Int, CaseIterable {
    case myApps
    case browse
    case settings

    var title: String {
        switch self {
        case .myApps: return "マイアプリ"
        case .browse: return "見つける"
        case .settings: return "設定"
        }
    }

    var systemImage: String {
        switch self {
        case .myApps: return "square.stack.3d.up.fill"
        case .browse: return "cart.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// White capsule tab bar floating above the bottom edge, centered,
/// ~360pt wide — the StikStore signature element.
struct FloatingTabBar: View {
    @Binding var selection: StickTab

    var body: some View {
        HStack(spacing: 4) {
            ForEach(StickTab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selection = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 19))
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(selection == tab ? SettingsStore.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if selection == tab {
                            RoundedRectangle(cornerRadius: 24)
                                .fill(SettingsStore.accentColor.opacity(0.13))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(width: 360)
        .background(Color.white, in: Capsule())
        .shadow(color: .black.opacity(0.13), radius: 16, y: 6)
    }
}

// MARK: - Floating + button

struct FloatingPlusButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(SettingsStore.accentColor)
                .frame(width: 54, height: 54)
                .background(SettingsStore.accentColor.opacity(0.16), in: Circle())
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - White card container

struct StikCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }
}

// MARK: - Expiry calculation

@MainActor
enum ExpiryCalculator {
    /// Free Apple ID provisioning lasts 7 days from the last refresh.
    static func daysRemaining(for record: RefreshRegistry.Record,
                              importedStore: ImportedCertificateStore) -> Int? {
        if record.method == SigningMethod.importedCertificate.rawValue,
           importedStore.profileBundleIdentifier == record.bundleID,
           let expiration = importedStore.profileExpirationDate {
            return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                                   to: Calendar.current.startOfDay(for: expiration)).day
        }
        let expiry = record.lastRefreshed.addingTimeInterval(7 * 24 * 60 * 60)
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                               to: Calendar.current.startOfDay(for: expiry)).day
    }

    /// Smallest remaining-days value across managed apps, for the
    /// header pill. Nil when nothing is managed yet.
    static func nearestDaysRemaining(importedStore: ImportedCertificateStore) -> Int? {
        RefreshRegistry.records()
            .compactMap { daysRemaining(for: $0, importedStore: importedStore) }
            .min()
    }
}
