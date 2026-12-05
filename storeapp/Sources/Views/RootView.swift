//
//  RootView.swift
//  StickContainer (integrated store)
//
//  REPLACES the RootView inside AltContainerStoreApp.swift (8.2.0).
//  The stock TabView is dropped for the StikStore look: each screen
//  carries its own status-pill header, and a white pill tab bar
//  floats centered above the bottom edge. JIT no longer has its own
//  tab — it lives on the My Apps rows, like StikStore's enabler.
//

import SwiftUI

struct RootView: View {
    @State private var selection: StickTab = .myApps

    var body: some View {
        ZStack(alignment: .bottom) {
            GlassPageBackground()

            Group {
                switch selection {
                case .myApps:
                    MyAppsView()
                case .browse:
                    BrowseView()
                case .account:
                    AccountView()
                case .settings:
                    SettingsView()
                }
            }
            // Keep list content clear of the floating bar.
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 84)
            }

            FloatingTabBar(selection: $selection)
                .padding(.bottom, 14)
        }
        .tint(SettingsStore.accentColor)
        .onAppear {
            LaunchDiagnostics.step("画面表示")
        }
    }
}
