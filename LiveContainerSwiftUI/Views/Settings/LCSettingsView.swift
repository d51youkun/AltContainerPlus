//
//  LCSettingsView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI
import UserNotifications

enum JITEnablerType : Int, CaseIterable, Identifiable {
    var id: Int { rawValue }
    case SideJITServer = 0
    case StikJIT = 1
    case JITStreamerEBLegacy = 2
    case StikJITLC = 3
    case SideStore = 4
    case StosDebug = 5
    case StosDebugLC = 6

    var displayName: String {
        switch self {
        case .StikJIT: "StikDebug"
        case .StikJITLC: "StikDebug (Another LiveContainer/Multitask)"
        case .StosDebug: "StosDebug"
        case .StosDebugLC: "StosDebug (Another LiveContainer/Multitask)"
        case .SideStore: "SideStore"
        case .JITStreamerEBLegacy: "JitStreamer-EB (Relaunch)"
        case .SideJITServer: "SideJITServer/JITStreamer 2.0"
        }
    }
}

enum LCAppListInterfaceStyle : Int, CaseIterable, Identifiable {
    var id: Int { rawValue }
    case list = 0
    case grid = 1
    case compact = 2
    
    var displayName: String {
        switch self {
        case .list: "lc.settings.interface.list".loc
        case .grid: "lc.settings.interface.grid".loc
        case .compact: "lc.settings.interface.compact".loc
        }
    }
}

struct LCSettingsView: View {
    @State var errorShow = false
    @State var errorInfo = ""
    @State var successShow = false
    @State var successInfo = ""

    @State private var certificateDataFound = false
    
    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @State private var devScreenActive = false
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()
    
    @AppStorage("LCSwitchAppWithoutAsking") var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking") var silentOpenWebPage = false
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) var dontSignApp = false
    @AppStorage("dynamicColors", store: LCUtils.appGroupUserDefault) var dynamicColors = true
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    @ObservedObject private var theme = LCTheme.shared
    
    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) var sideJITServerAddress : String = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) var deviceUDID: String = ""
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) var JITEnabler: JITEnablerType = .SideJITServer
    @AppStorage("ACPPairingFileImportedAt", store: LCUtils.appGroupUserDefault) var pairingFileImportedAt: Double = 0
    @AppStorage("ACPPairingFileName", store: LCUtils.appGroupUserDefault) var pairingFileName = ""
    @AppStorage("ACPAutoJITOnLaunch", store: LCUtils.appGroupUserDefault) var autoJITOnLaunch = false
    
    // AltContainerPlus: builtin store replacement from an IPA.
    @State private var storeImporterShow = false
    @State private var storeImporting = false
    @State private var pairingUploaderShow = false
    @State private var storeOverrideActive = BuiltinStoreInstaller.isOverrideActive
    // AltContainerPlus: the builtin store's own view of its Remote
    // AltServer prerequisites, snapshotted by SideStoreSupport into
    // the shared defaults at every store launch (ACPBuiltinStoreStatus).
    @State private var storeStatusRemoteAltServer: Bool?
    @State private var storeStatusPairingText: String?
    @State private var storeStatusSourcesText: String?
    @State private var storeStatusLastErrorText: String?
    
    @State var store : Store = .Unknown
    
    @AppStorage("LCLoadTweaksToSelf") var injectToLCItelf = false
    @AppStorage("LCIgnoreJITOnLaunch") var ignoreJITOnLaunch = false
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) var selected32BitEmulator : String = ""
    @AppStorage("LCKeepSelectedWhenQuit") var keepSelectedWhenQuit = false
    @AppStorage("LCWaitForDebugger") var waitForDebugger = false
    @AppStorage("LCSharePrivateDataWithLiveProcess") var sharePrivateDataWithLiveProcess = false
    @AppStorage("BKNoWatchdogs") var disableLiveProcessWatchdog = false
    @AppStorage("LCDebugLogEnabled", store: LCUtils.appGroupUserDefault) var debugLogEnabled = true
    
    @EnvironmentObject private var sharedModel : SharedModel
    
    @State private var isViewAppeared = false
    
    let storeName = LCUtils.getStoreName()
    
    // AltContainerPlus: hoisted out of the Form body — inlining this
    // three-way condition made the Swift type-checker time out while
    // compiling the body (7.5.5 CI Archive error).
    private var showStoreImportOptions: Bool {
        store == .AltStore || store == .SideStore || UserDefaults.sideStoreExist()
    }
    
    init() {
        _certificateDataFound = State(initialValue: LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }
    
    var body: some View {
        NavigationView {
            Form {
                if sharedModel.multiLCStatus != 2 {
                    Section{
                        if !certificateDataFound {
                            Button {
                                Task{ await importCertificate() }
                            } label: {
                                Text("lc.settings.importCertificate".loc)
                            }
                        } else {
                            // SideStore/AltStore import option
                            Button {
                                Task{ await removeCertificate() }
                            } label: {
                                Text("lc.settings.removeCertificate".loc)
                            }
                        }
                        // AltContainerPlus: the builtin store is always bundled,
                        // so the import-from-store option must not depend on how
                        // the host itself was installed (LCUtils.store() detects
                        // the *installing* store via its UTI and returns Unknown
                        // for e.g. E-Sign installs, which hid this button and the
                        // manual import/remove options below).
                        if showStoreImportOptions {
                            Button {
                                Task{ await importCertificateFromSideStore() }
                            } label: {
                                if certificateDataFound {
                                    Text("lc.settings.refreshCertificateFromStore %@".localizeWithFormat(storeName))
                                } else {
                                    Text("lc.settings.importCertificateFromStore %@".localizeWithFormat(storeName))
                                }
                            }
                            
                            // Manual certificate import option (always show)
                            Button {
                                Task{ await importCertificate() }
                            } label: {
                                Text("lc.settings.importCertificate".loc)
                            }
                            
                            // Remove certificate option (only if certificate exists)
                            if certificateDataFound {
                                Button {
                                    Task{ await removeCertificate() }
                                } label: {
                                    Text("lc.settings.removeCertificate".loc)
                                }
                                .foregroundColor(.red)
                            }
                        
                        }
                        
                        NavigationLink {
                            LCJITLessDiagnoseView()
                        } label: {
                            Text("lc.settings.jitlessDiagnose".loc)
                        }

                    } header: {
                        Text("lc.settings.jitLess".loc)
                    } footer: {
                        Text("lc.settings.jitLessDesc".loc)
                    }
                }
                if (store != .Unknown && store != .ADP) || LCUtils.isAppGroupAltStoreLike() {
                    Section{
                        NavigationLink {
                            LCMultiLCManagementView()
                        } label: {
                            if sharedModel.multiLCStatus == 0 {
                                Text("lc.settings.multiLC".loc)
                            } else if sharedModel.multiLCStatus == 2 {
                                Text("lc.settings.multiLCIsSecond".loc)
                            }
                            
                        }
                        .disabled(sharedModel.multiLCStatus == 2)
                        
                        if(sharedModel.multiLCStatus == 2) {
                            NavigationLink {
                                LCJITLessDiagnoseView()
                            } label: {
                                Text("lc.settings.jitlessDiagnose".loc)
                            }
                        }
                    } footer: {
                        Text("lc.settings.multiLCDesc".loc)
                    }
                }
                
                if #available(iOS 16.1, *) {
                    Section {
                        NavigationLink {
                            LCMultitaskSettingView()
                        } label: {
                            Text("lc.appBanner.multitask".loc)
                        }
                    } footer: {
                        Text("lc.settings.multitaskDesc".loc)
                    }
                }
                
                Section {
                    if JITEnabler == .SideJITServer || JITEnabler == .JITStreamerEBLegacy {
                        HStack {
                            Text("lc.settings.JitAddress".loc)
                            Spacer()
                            TextField(JITEnabler == .SideJITServer ? "http://x.x.x.x:8080" : "http://[fd00::]:9172", text: $sideJITServerAddress)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if JITEnabler == .SideJITServer {
                        HStack {
                            Text("lc.settings.JitUDID".loc)
                            Spacer()
                            TextField("", text: $deviceUDID)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    Picker(selection: $JITEnabler) {
                        ForEach(JITEnablerType.allCases) { enablerType in
                            Text(enablerType.displayName).tag(enablerType)
                        }
                    } label: {
                        Text("lc.settings.jitEnabler".loc)
                    }
                    
                    // AltContainerPlus: pairing file kept in sync with the
                    // StikDebug guest app.
                    HStack {
                        Text("lc.settings.pairingFile".loc)
                        Spacer()
                        if pairingFileImportedAt > 0 {
                            VStack(alignment: .trailing, spacing: 2) {
                                if !pairingFileName.isEmpty {
                                    Text(pairingFileName)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Text(Date(timeIntervalSince1970: pairingFileImportedAt), style: .date)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("lc.common.none".loc)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button("lc.settings.importPairingFile".loc) {
                        let imported = LCPairingFileSync.importFromGuests()
                        LCPairingFileSync.placeIntoStikDebug()
                        LCPairingFileSync.placeIntoBuiltinStikDebug()
                        if imported {
                            successInfo = "lc.settings.importPairingFile.done".loc
                            successShow = true
                        } else if LCPairingFileSync.storedPairingFile() != nil {
                            successInfo = "lc.settings.importPairingFile.upToDate".loc
                            successShow = true
                        } else {
                            errorInfo = "lc.settings.importPairingFile.notFound".loc
                            errorShow = true
                        }
                    }
                    // AltContainerPlus: upload a pairing file (e.g. created
                    // by LL Pair) and make it the builtin store's Remote
                    // AltServer pairing file.
                    Button("lc.settings.uploadPairingFile".loc) {
                        pairingUploaderShow = true
                    }
                    Text("lc.settings.uploadPairingFile.footer".loc)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    // AltContainerPlus: automatic JIT on launch.
                    Toggle(isOn: $autoJITOnLaunch) {
                        Text("lc.settings.autoJIT".loc)
                    }
                    HStack {
                        Text("lc.settings.autoJIT.script".loc)
                        Spacer()
                        Text(ACPJITScriptStore.newestScript()?.name ?? "lc.common.none".loc)
                            .foregroundStyle(.secondary)
                    }
                    Text("lc.settings.autoJIT.footer".loc)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    // DEBUGGER STATUS INDICATOR
                    HStack {
                        Text("Debugger Attached")
                        Spacer()
                        Circle()
                            .fill(isDebuggerAttached() ? Color.green : Color.red)
                            .frame(width: 12, height: 12)
                    }

                } header: {
                    Text("JIT")
                } footer: {
                    Text("lc.settings.JitDesc".loc)
                }
                
                Section {
                    Picker(selection: $selected32BitEmulator) {
                        ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                            Text("lc.common.none".loc).tag("")
                            Text(app.appInfo.displayName()).tag(app.appInfo.relativeBundlePath!)
                        }
                    } label: {
                        Text("lc.settings.selected32BitEmulator".loc)
                    }
                }
                
                Section{
                    Toggle(isOn: $dynamicColors) {
                        Text("lc.settings.dynamicColors".loc)
                    }
                    if #available(iOS 18.0, *) {
                        Toggle(isOn: $darkModeIcon) {
                            Text("lc.settings.darkModeIcon".loc)
                        }
                    }
                    // App layout
                    VStack(alignment: .leading, spacing: 10) {
                        Text("App Layout")
                            .font(.system(size: 15, weight: .semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(LCAppLayoutMode.allCases) { mode in
                                Button {
                                    withAnimation { theme.appLayout = mode }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: mode.systemImage)
                                        Text(mode.rawValue)
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.appLayout == mode ? Color.white : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(theme.appLayout == mode ? theme.accent : Color(UIColor.secondarySystemFill))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Toggle(isOn: $theme.doubleTapStatusBarToExit) {
                        Text("lc.settings.interface.doubleTapStatusBarToExit".loc)
                    }
                } header: {
                    Text("lc.settings.interface".loc)
                } footer: {
                    Text("lc.settings.dynamicColors.desc".loc)
                }
                
                Section {
                    Toggle(isOn: $silentSwitchApp) {
                        Text("lc.settings.silentSwitchApp".loc)
                    }
                    Toggle(isOn: $silentOpenWebPage) {
                        Text("lc.settings.silentOpenWebPage".loc)
                    }
                } header: {
                    Text("lc.common.miscellaneous".loc)
                } footer: {
                    Text("lc.settings.silentSwitchAppDesc".loc)
                }

                Section {
                    Toggle(isOn: $dontSignApp) {
                        Text("lc.settings.dontSign".loc)
                    }
                } footer: {
                    Text("lc.settings.dontSignDesc".loc)
                }

                Section {
                    NavigationLink {
                        LCDataManagementView()
                    } label: {
                        Text("lc.settings.dataManagement".loc)
                    }
                }
                
                Section {
                    Toggle(isOn: $debugLogEnabled) {
                        Text("Debug Log")
                    }
                    NavigationLink {
                        LCDebugLogView()
                    } label: {
                        Text("View Debug Log")
                    }
                } footer: {
                    Text("On-device logs from the host app, guest app, and multitask process — readable and shareable without a Mac. Takes effect the next time each process launches.")
                }
                
                Section {
                    HStack {
                        Image("GitHub")
                        Button("LiveContainer/LiveContainer") {
                            openGitHub()
                        }
                    }
                    HStack {
                        Image("Twitter")
                        Button("khanhduytran0") {
                            openTwitter()
                        }
                    }
                    HStack {
                        Image("GitHub")
                        Button("Huge_Black") {
                            openGitHub2()
                        }
                    }
                } header: {
                    Text("lc.settings.about".loc)
                }
                Section {
                    HStack {
                        Image("GitHub")
                        Button("M0d-4") {
                            openForkOwnerGitHub()
                        }
                    }
                    HStack {
                        Image("GitHub")
                        Button("M0d-4/AppNest") {
                            openForkedRepo()
                        }
                    }
                } header: {
                    Text("About Fork and the Fork's Owner")
                }

                // AltContainerPlus: this fork's repo and its AltStore source.
                Section {
                    HStack {
                        Image("GitHub")
                        Button("d51youkun/AltContainerPlus") {
                            openAltContainerPlusRepo()
                        }
                    }
                    Button {
                        UIPasteboard.general.string = "https://raw.githubusercontent.com/d51youkun/AltContainerPlus/main/.github/apps_altcontainerplus.json"
                        successInfo = "lc.settings.altcontainerplus.sourceCopied".loc
                        successShow = true
                    } label: {
                        Label("lc.settings.altcontainerplus.copySource".loc, systemImage: "doc.on.doc")
                    }
                } header: {
                    Text("AltContainerPlus")
                } footer: {
                    Text("lc.settings.altcontainerplus.sourceFooter".loc)
                }

                // AltContainerPlus: the builtin store cannot update
                // itself, so let the user replace it with an imported
                // AltStore IPA (converted on-device).
                Section {
                    HStack {
                        Text("lc.settings.builtinStore.current".loc)
                        Spacer()
                        Text(BuiltinStoreInstaller.currentStoreDescription)
                            .foregroundStyle(.secondary)
                    }
                    // AltContainerPlus: the store's own view of its
                    // Remote AltServer prerequisites (snapshotted at
                    // the last store launch), so a failed refresh can
                    // be diagnosed without guessing.
                    if UserDefaults.sideStoreExist() {
                        HStack {
                            Text("lc.settings.builtinStore.status.remoteAltServer".loc)
                            Spacer()
                            Text(storeStatusRemoteAltServer.map { $0 ? "lc.settings.builtinStore.status.on".loc : "lc.settings.builtinStore.status.off".loc } ?? "—")
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("lc.settings.builtinStore.status.pairingFile".loc)
                            Spacer()
                            Text(storeStatusPairingText ?? "—")
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("lc.settings.builtinStore.status.sources".loc)
                            Spacer()
                            Text(storeStatusSourcesText ?? "—")
                                .foregroundStyle(.secondary)
                        }
                        if let storeStatusLastErrorText {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("lc.settings.builtinStore.status.lastError".loc)
                                Text(storeStatusLastErrorText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    Button {
                        storeImporterShow = true
                    } label: {
                        Label("lc.settings.builtinStore.replace".loc, systemImage: "square.and.arrow.down")
                    }
                    .disabled(storeImporting)
                    // AltContainerPlus: deep-link into the store's
                    // add-source flow with AltContainer's own source, so
                    // the store can install/refresh AltContainer itself
                    // (on-device, via the pairing file + LocalDevVPN).
                    Button {
                        LCUtils.openSideStore(urlStr: "altstore-classic://source?url=https%3A%2F%2Fgithub.com%2Fd51youkun%2FAltContainerPlus%2Freleases%2Fdownload%2Fnightly%2Fapps_altcontainerplus.json")
                    } label: {
                        Label("lc.settings.builtinStore.addSource".loc, systemImage: "plus.circle")
                    }
                    if storeOverrideActive {
                        Button(role: .destructive) {
                            do {
                                try BuiltinStoreInstaller.removeOverride()
                                storeOverrideActive = false
                                successInfo = "lc.settings.builtinStore.restored".loc
                                successShow = true
                            } catch {
                                errorInfo = error.localizedDescription
                                errorShow = true
                            }
                        } label: {
                            Label("lc.settings.builtinStore.restore".loc, systemImage: "arrow.uturn.backward")
                        }
                        .disabled(storeImporting)
                    }
                    if storeImporting {
                        HStack {
                            ProgressView()
                            Text("lc.settings.builtinStore.converting".loc)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("lc.settings.builtinStore".loc)
                } footer: {
                    Text("lc.settings.builtinStore.footer".loc)
                }

                // AltContainerPlus 7.9.0: self-update via minimuxer,
                // without going through the builtin store.
                Section {
                    NavigationLink {
                        LCSelfUpdateView()
                    } label: {
                        Label("lc.selfUpdate.title".loc, systemImage: "arrow.down.circle")
                    }
                } header: {
                    Text("lc.selfUpdate.section".loc)
                } footer: {
                    Text("lc.selfUpdate.sectionFooter".loc)
                }

                Section {
                    Text(LCUtils.getVersionInfo())
                        .foregroundStyle(.gray)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 5) {
                            withAnimation { sharedModel.developerMode = true }
                        }
                }
                .listRowBackground(Color.clear)
                
                if sharedModel.developerMode {
                    Section {
                        NavigationLink(isActive: $devScreenActive) {
                            LCDeveloperSettingsView(
                                errorShow: $errorShow,
                                errorInfo: $errorInfo,
                                successShow: $successShow,
                                successInfo: $successInfo,
                                onExportCert: { export() },
                                onExportDyld: { exportDyld() },
                                onExportMainBundle: { exportMainBundle() },
                                onResetSymbolOffsets: { resetSymbolOffsets() },
                                onShowFLEX: { presentFLEXOverlay() },
                                onNukeSideStore: { Task { await nukeSideStore() } },
                                onHide: {
                                    devScreenActive = false
                                    withAnimation { sharedModel.developerMode = false }
                                }
                            )
                        } label: {
                            Text("lc.settings.dev.title".loc)
                        }
                    }
                }
            }
            .navigationBarTitle("lc.tabView.settings".loc)
            // While the developer screen is open it shows these alerts itself.
            .fileImporter(isPresented: $storeImporterShow, allowedContentTypes: [.ipa]) { result in
                guard case .success(let url) = result else { return }
                storeImporting = true
                Task {
                    do {
                        try await BuiltinStoreInstaller.install(fromIPA: url)
                        storeOverrideActive = true
                        successInfo = "lc.settings.builtinStore.replaced".loc
                        successShow = true
                    } catch {
                        errorInfo = error.localizedDescription
                        errorShow = true
                    }
                    storeImporting = false
                }
            }
            .fileImporter(isPresented: $pairingUploaderShow, allowedContentTypes: [.propertyList]) { result in
                guard case .success(let url) = result else { return }
                let didStartAccessing = url.startAccessingSecurityScopedResource()
                defer {
                    if didStartAccessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                if LCPairingFileSync.importPairingFile(from: url) {
                    LCPairingFileSync.placeIntoStikDebug()
                    LCPairingFileSync.placeIntoBuiltinStikDebug()
                    successInfo = "lc.settings.uploadPairingFile.done".loc
                    successShow = true
                } else {
                    errorInfo = "lc.settings.uploadPairingFile.invalid".loc
                    errorShow = true
                }
            }
            .alert("lc.common.error".loc, isPresented: Binding(get: { errorShow && !devScreenActive }, set: { errorShow = $0 })){
            } message: {
                Text(errorInfo)
            }
            .alert("lc.common.success".loc, isPresented: Binding(get: { successShow && !devScreenActive }, set: { successShow = $0 })){
            } message: {
                Text(successInfo)
            }
            .alert("lc.settings.importCertificate".loc, isPresented: $certificateImportAlert.show) {
                Button {
                    certificateImportAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertificateDesc".loc)
            }
            .alert("lc.settings.removeCertificate".loc, isPresented: $certificateRemoveAlert.show) {
                Button(role: .destructive) {
                    certificateRemoveAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateRemoveAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.removeCertificateDesc".loc)
            }
            .alert("lc.settings.importCertFromBuiltinSideStore".loc, isPresented: $certificateImportFromBuiltInSideStoreAlert.show) {
                Button {
                    certificateImportFromBuiltInSideStoreAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }
                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportFromBuiltInSideStoreAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertFromBuiltinSideStoreDesc".loc)
            }
            .betterFileImporter(isPresented: $certificateImportFileAlert.show, types: [.p12], multiple: false, callback: { fileUrls in
                certificateImportFileAlert.close(result: fileUrls[0])
            }, onDismiss: {
                certificateImportFileAlert.close(result: nil)
            })
            .textFieldAlert(
                isPresented: $certificateImportPasswordAlert.show,
                title: "lc.settings.importCertificateInputPassword".loc,
                text: $certificateImportPasswordAlert.initVal,
                placeholder: "",
                action: { newText in
                    certificateImportPasswordAlert.close(result: newText)
                },
                actionCancel: {_ in
                    certificateImportPasswordAlert.close(result: nil)
                    certificateImportPasswordAlert.show = false
                }
            )
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear() {
            reloadBuiltinStoreStatus()
            if !isViewAppeared {
                guard sharedModel.selectedTab == .settings, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .settings, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }
    
    // AltContainerPlus: reads the builtin store status snapshot that
    // SideStoreSupport writes to the shared defaults at store launch.
    func reloadBuiltinStoreStatus() {
        guard let status = LCUtils.appGroupUserDefault.dictionary(forKey: "ACPBuiltinStoreStatus") else {
            storeStatusRemoteAltServer = nil
            storeStatusPairingText = nil
            storeStatusSourcesText = nil
            storeStatusLastErrorText = nil
            return
        }
        storeStatusRemoteAltServer = status["prefersRemoteAltServer"] as? Bool
        if let exists = status["pairingExists"] as? Bool {
            if exists {
                var text = "lc.settings.builtinStore.status.present".loc
                let size = (status["pairingSize"] as? NSNumber)?.intValue ?? 0
                text += " (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))"
                if let modified = (status["pairingModified"] as? NSNumber)?.doubleValue {
                    let formatter = DateFormatter()
                    formatter.dateStyle = .short
                    formatter.timeStyle = .short
                    text += " · " + formatter.string(from: Date(timeIntervalSince1970: modified))
                }
                storeStatusPairingText = text
            } else {
                storeStatusPairingText = "lc.settings.builtinStore.status.missing".loc
            }
        } else {
            storeStatusPairingText = nil
        }
        if let count = (status["sourcesCount"] as? NSNumber)?.intValue {
            storeStatusSourcesText = "\(count)"
        } else {
            storeStatusSourcesText = nil
        }
        storeStatusLastErrorText = status["lastStoreError"] as? String
    }

    func openGitHub() {
        UIApplication.shared.open(URL(string: "https://github.com/LiveContainer/LiveContainer")!)
    }

    func openAltContainerPlusRepo() {
        UIApplication.shared.open(URL(string: "https://github.com/d51youkun/AltContainerPlus")!)
    }
    
    func openGitHub2() {
        UIApplication.shared.open(URL(string: "https://github.com/hugeBlack")!)
    }
    
    func openTwitter() {
        UIApplication.shared.open(URL(string: "https://twitter.com/khanhduytran0")!)
    }

    func openForkOwnerGitHub() {
        UIApplication.shared.open(URL(string: "https://github.com/M0d-4")!)
    }

    func openForkedRepo() {
        UIApplication.shared.open(URL(string: "https://github.com/M0d-4/AppNest")!)
    }

    func isDebuggerAttached() -> Bool {
        // Method 1: Check P_TRACED flag (works for lldb, etc)
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride

        let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)

        if result == 0 && (info.kp_proc.p_flag & P_TRACED) != 0 {
            return true
        }

        // Method 2: Check for JIT-enabled memory (works for StikDebug)
        // If we can allocate executable memory, JIT is enabled
        let testSize = 1024
        let ptr = mmap(nil, testSize, PROT_READ | PROT_WRITE | PROT_EXEC, 
                      MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT, -1, 0)

        if ptr != MAP_FAILED {
            munmap(ptr, testSize)
            return true
        }

        return false
    }

    
    func export() {
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        
        // 1. Copy embedded.mobileprovision from the main bundle to Documents
        if let embeddedURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            let destinationURL = documentsURL.appendingPathComponent("embedded.mobileprovision")
            do {
                try fileManager.copyItem(at: embeddedURL, to: destinationURL)
                print("Successfully copied embedded.mobileprovision to Documents.")
            } catch {
                print("Error copying embedded.mobileprovision: \(error)")
            }
        } else {
            print("embedded.mobileprovision not found in the main bundle.")
        }
        
        // 2. Read "certData" from UserDefaults and save to cert.p12 in Documents
        if let certData = LCUtils.certificateData() {
            let certFileURL = documentsURL.appendingPathComponent("cert.p12")
            do {
                try certData.write(to: certFileURL)
                print("Successfully wrote certData to cert.p12 in Documents.")
            } catch {
                print("Error writing certData to cert.p12: \(error)")
            }
        } else {
            print("certData not found in UserDefaults.")
        }
        
        // 3. Read "certPassword" from UserDefaults and save to pass.txt in Documents
        if let certPassword = LCSharedUtils.certificatePassword() {
            let passwordFileURL = documentsURL.appendingPathComponent("pass.txt")
            do {
                try certPassword.write(to: passwordFileURL, atomically: true, encoding: .utf8)
                print("Successfully wrote certPassword to pass.txt in Documents.")
            } catch {
                print("Error writing certPassword to pass.txt: \(error)")
            }
        } else {
            print("certPassword not found in UserDefaults.")
        }
    }
    
    func exportMainBundle() {
        let url = Bundle.main.bundleURL
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let destinationURL = documentsURL.appendingPathComponent(url.lastPathComponent)
            try fileManager.copyItem(at: url, to: destinationURL)
            print("Successfully copied main bundle to Documents.")
        } catch {
            print("Error copying main bundle \(error)")
        }
    }
    
    func resetSymbolOffsets() {
        LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
    }
    
    func presentFLEXOverlay() {
        let manager = (NSClassFromString("FLEXManager") as? NSObject.Type)?.perform(NSSelectorFromString("sharedManager"))
            .takeUnretainedValue() as? NSObject
        manager?.perform(NSSelectorFromString("showExplorer"))
    }
    
    func importCertificate() async {
        guard let doImport = await certificateImportAlert.open(), doImport else {
            return
        }
        guard let certificateURL = await certificateImportFileAlert.open() else {
            return
        }
        guard let certificatePassword = await certificateImportPasswordAlert.open() else {
            return
        }
        let certificateData : Data
        do {
            certificateData = try Data(contentsOf: certificateURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
        
        guard let _ = LCUtils.getCertTeamId(withKeyData: certificateData, password: certificatePassword) else {
            errorInfo = "lc.settings.invalidCertError".loc
            errorShow = true
            return
        }

        LCUtils.appGroupUserDefault.set(certificateData, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(certificatePassword, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: "LCCertificateUpdateDate")
        certificateDataFound = true

        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
    }
    
    func importCertificateFromSideStore() async {
        if UserDefaults.sideStoreExist() {
            if let ans = await certificateImportFromBuiltInSideStoreAlert.open(), ans {
                // The builtin store may keep its signing certificate
                // under the legacy LiveContainer keychain service
                // (com.kdt.livecontainer, the SideStore convention) or
                // under AltStore Classic's own keychain service
                // (com.rileytestut.AltStore). Accept either.
                func readKeychainItem(account: String, service: String) -> (OSStatus, Data?) {
                    let query: [String: Any] = [
                        kSecClass as String: kSecClassGenericPassword,
                        kSecAttrAccount as String: account,
                        kSecReturnData as String: true,
                        kSecMatchLimit as String: kSecMatchLimitOne,
                        kSecAttrService as String: service,
                        kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                    ]
                    var item: CFTypeRef?
                    let status = SecItemCopyMatching(query as CFDictionary, &item)
                    return (status, item as? Data)
                }
                
                let certificateServices = ["com.kdt.livecontainer", "com.rileytestut.AltStore"]
                var certificateData: Data?
                var certificateStatus: OSStatus = errSecItemNotFound
                for service in certificateServices {
                    let (status, data) = readKeychainItem(account: "signingCertificate", service: service)
                    certificateStatus = status
                    if status == errSecSuccess, let data {
                        certificateData = data
                        break
                    }
                    if status != errSecItemNotFound {
                        break
                    }
                }
                
                guard let data = certificateData else {
                    if certificateStatus == errSecItemNotFound {
                        errorInfo = "lc.settings.importCertFromBuiltinSideStore.certNotFounndErr".loc
                        errorShow = true
                    } else {
                        errorInfo = "Keychain read error: \(certificateStatus)"
                        errorShow = true
                    }
                    return
                }
                
                var storedPassword = ""
                for service in certificateServices {
                    let (status, passwordData) = readKeychainItem(account: "signingCertificatePassword", service: service)
                    if status == errSecSuccess, let passwordData, let pwd = String(data: passwordData, encoding: .utf8) {
                        storedPassword = pwd
                        break
                    }
                }
                
                // AltStore Classic keeps its keychain p12 encrypted with an
                // EMPTY password (AltSign's p12Data() uses ""); the
                // "signingCertificatePassword" item is actually the
                // certificate's machine identifier (used when re-encrypting
                // copies embedded into resigned apps), not the p12 password.
                // Probe the candidates and keep the one that opens the p12;
                // if none does, the data is unusable — say so instead of
                // silently storing it and failing at guest launch later.
                var password: String? = nil
                for candidate in ["", storedPassword] {
                    if let teamId = LCUtils.getCertTeamId(withKeyData: data, password: candidate), !teamId.isEmpty {
                        password = candidate
                        break
                    }
                }
                
                guard let password else {
                    errorInfo = "lc.settings.invalidCertError".loc
                    errorShow = true
                    return
                }
                
                onSideStoreCertificateCallback(certificateData: data, password: password)
                
                // AltContainerPlus: verify the import for real. A
                // certificate can be perfectly readable yet unusable for
                // JIT-less signing — in particular when no provisioning
                // profile installed on the device covers it (for example
                // when it differs from the certificate this app itself
                // was signed with), guests signed with it fail the
                // kernel's signature check at launch
                // (lc.signer.latestCertificateInvalidErr). Run the same
                // test-sign + validation the diagnostics page uses and
                // report the actual result now, not at guest launch.
                LCUtils.validateJITLessSetup { success, error in
                    if success {
                        successInfo = "lc.jitlessSetup.success".loc
                        successShow = true
                    } else {
                        errorInfo = error?.localizedDescription ?? "lc.signer.latestCertificateInvalidErr".loc
                        errorShow = true
                    }
                }
                
                return
            }
        }
        
        let storeScheme : String
        if store == .AltStore {
            storeScheme = "altstore-classic"
        } else {
            storeScheme = "sidestore"
        }
        
        guard let url = URL(string: "\(storeScheme.lowercased())://certificate?callback_template=livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29") else {
            errorInfo = "Failed to initialize certificate import URL."
            errorShow = true
            return
        }
        await UIApplication.shared.open(url)
    }
    func onSideStoreCertificateCallback(certificateData: Data, password: String) {
        LCUtils.appGroupUserDefault.set(certificateData, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(password, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: "LCCertificateUpdateDate")
        certificateDataFound = true
    }
    
    func removeCertificate() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }

        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificateUpdateDate")
        certificateDataFound = false

        UserDefaults.standard.set(nil, forKey: "LCAppGroupID")
    }
    
    func nukeSideStore() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }
        do {
            let fm = FileManager.default
            let sidestoreAppGroupURL = LCPath.lcGroupDocPath.deletingLastPathComponent()
            try fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Database"))
            try fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Apps"))
        } catch {
            print("wtf \(error)")
        }
    }
    
    func exportDyld() {
        let url = URL(fileURLWithPath: "/usr/lib/dyld")
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let destinationURL = documentsURL.appendingPathComponent(url.lastPathComponent)
            try fileManager.copyItem(at: url, to: destinationURL)
            print("Successfully copied dyld to Documents.")
        } catch {
            print("Error copying dyld \(error)")
        }
    }
    
    func handleURL(url: URL) {
        if url.host == "certificate" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
                guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                      let password = queryItems["password"],
                      let certData = Data(base64Encoded: encodedCert)
                else { return }
                
                onSideStoreCertificateCallback(certificateData: certData, password: password)
                
            }
        }
    }
}

// AltContainerPlus: converts an imported AltStore IPA into the builtin
// store layout on-device and installs it as an override of the bundled
// store. The builtin store cannot update itself (installing onto the
// device from inside the container is impossible), so this is the
// store's update path: import a newer AltStore IPA and it takes over,
// keeping the same bundle ID, app group, data container and keychain,
// so sign-in state, pairing and spoofing all carry over.
enum BuiltinStoreInstaller {
    static var overrideURL: URL {
        LCPath.lcGroupDocPath.appendingPathComponent("BuiltinStore/SideStoreApp.framework", isDirectory: true)
    }
    
    static var bundledURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Frameworks/SideStoreApp.framework")
    }
    
    static var isOverrideActive: Bool {
        FileManager.default.fileExists(atPath: overrideURL.appendingPathComponent("LCAppInfo.plist").path)
    }
    
    static var currentStoreDescription: String {
        let active = isOverrideActive ? overrideURL : bundledURL
        let info = NSDictionary(contentsOf: active.appendingPathComponent("Info.plist"))
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let kind = (isOverrideActive ? "lc.settings.builtinStore.custom" : "lc.settings.builtinStore.bundled").loc
        return "\(kind) \(version)"
    }
    
    static func install(fromIPA ipaURL: URL) async throws {
        let fm = FileManager.default
        let accessed = ipaURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                ipaURL.stopAccessingSecurityScopedResource()
            }
        }
        
        let workDir = fm.temporaryDirectory.appendingPathComponent("BuiltinStoreInstall-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }
        
        // Unzip the IPA.
        let progress = Progress(totalUnitCount: 100)
        guard extract(ipaURL.path, workDir.path, progress) == 0 else {
            throw "lc.settings.builtinStore.notIPA".loc
        }
        let payloadDir = workDir.appendingPathComponent("Payload", isDirectory: true)
        guard let appName = try fm.contentsOfDirectory(atPath: payloadDir.path).first(where: { $0.hasSuffix(".app") }) else {
            throw "lc.settings.builtinStore.notIPA".loc
        }
        try await installFromAppBundle(payloadDir.appendingPathComponent(appName, isDirectory: true))
    }
    
    // Converts an extracted AltStore .app into the builtin store and
    // activates it as the override. Also used by the normal IPA
    // install flow: an AltStore IPA becomes the builtin store instead
    // of a guest app.
    static func installFromAppBundle(_ appURL: URL) async throws {
        let fm = FileManager.default
        guard let importedInfo = LCAppInfo(bundlePath: appURL.path) else {
            throw "lc.settings.builtinStore.notIPA".loc
        }
        guard importedInfo.bundleIdentifier() == "com.rileytestut.AltStore" else {
            throw "lc.settings.builtinStore.notAltStore".loc
        }
        
        let workDir = fm.temporaryDirectory.appendingPathComponent("BuiltinStoreConvert-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }
        
        // Assemble the override framework from the .app's contents,
        // mirroring what the CI packaging does with the bundled store.
        let staging = workDir.appendingPathComponent("SideStoreApp.framework", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        for item in try fm.contentsOfDirectory(atPath: appURL.path) {
            try fm.copyItem(at: appURL.appendingPathComponent(item), to: staging.appendingPathComponent(item))
        }
        // Japanese resources taken from the bundled (localized) store.
        copyIfExists(from: bundledURL.appendingPathComponent("ja.lproj"),
                     to: staging.appendingPathComponent("ja.lproj"))
        copyIfExists(from: bundledURL.appendingPathComponent("Frameworks/AltStoreCore.framework/ja.lproj"),
                     to: staging.appendingPathComponent("Frameworks/AltStoreCore.framework/ja.lproj"))
        // Make sure the store supports the iPad layout.
        ensureIPadSupport(staging.appendingPathComponent("Info.plist"))
        // The host already provides the widget extension; drop the
        // store's own copy just like the CI packaging does.
        try? fm.removeItem(at: staging.appendingPathComponent("PlugIns/AltWidgetExtension.appex"))
        
        // Dylibify the executable and sign the bundle, exactly like a
        // guest app install (TweakLoader injection stays disabled).
        // The bundled store's LCAppInfo.plist carries LCPatchRevision
        // 99999 and dontSign on purpose so the host never re-patches
        // the CI-built store; for the conversion those two keys must
        // be neutralized first, or the patcher silently does nothing
        // and the executable stays a main executable (dlopen fails
        // with "cannot dlopen a main executable").
        guard let bundledInfo = NSDictionary(contentsOf: bundledURL.appendingPathComponent("LCAppInfo.plist")) else {
            throw "lc.settings.builtinStore.patchFailed".loc
        }
        let patchInfo = NSMutableDictionary(dictionary: bundledInfo)
        patchInfo["LCPatchRevision"] = 0
        patchInfo["dontSign"] = false
        patchInfo.write(toFile: staging.appendingPathComponent("LCAppInfo.plist").path, atomically: true)
        
        guard let storeInfo = LCAppInfo(bundlePath: staging.path) else {
            throw "lc.settings.builtinStore.notIPA".loc
        }
        let result: (success: Bool, error: String?) = await withCheckedContinuation { continuation in
            storeInfo.patchExecAndSignIfNeed(completionHandler: { success, error in
                continuation.resume(returning: (success, error))
            }, progressHandler: { _ in }, forceSign: true)
        }
        guard result.success else {
            throw result.error ?? "lc.settings.builtinStore.patchFailed".loc
        }
        // Never activate a store whose executable did not actually
        // become a dylib.
        let execName = (NSDictionary(contentsOf: staging.appendingPathComponent("Info.plist"))?["CFBundleExecutable"] as? String) ?? "AltStore"
        guard executableIsDylib(staging.appendingPathComponent(execName)) else {
            throw "lc.settings.builtinStore.patchFailed".loc
        }
        // Freeze the metadata back to the bundled store's values so
        // the host treats the override as fully baked, exactly like
        // the CI-built store (same data UUID, so the store's data
        // container is preserved across the swap).
        try fm.removeItem(at: staging.appendingPathComponent("LCAppInfo.plist"))
        try fm.copyItem(at: bundledURL.appendingPathComponent("LCAppInfo.plist"),
                        to: staging.appendingPathComponent("LCAppInfo.plist"))
        
        // Activate the override.
        let parent = overrideURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try? fm.removeItem(at: overrideURL)
        try fm.moveItem(at: staging, to: overrideURL)
    }
    
    // True when every slice of the Mach-O at the URL is MH_DYLIB.
    private static func executableIsDylib(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), data.count >= 16 else {
            return false
        }
        func u32LE(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { raw in
                UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
        }
        func u32BE(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { raw in
                UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
        }
        let magic = u32LE(0)
        if magic == 0xfeedfacf { // thin 64-bit
            return u32LE(12) == 6 // MH_DYLIB
        }
        if magic == 0xbebafeca { // FAT (header fields are big-endian)
            let count = Int(u32BE(4))
            var offset = 8
            for _ in 0..<count {
                let sliceOffset = Int(u32BE(offset + 8))
                guard sliceOffset + 16 <= data.count, u32LE(sliceOffset) == 0xfeedfacf else {
                    return false
                }
                if u32LE(sliceOffset + 12) != 6 {
                    return false
                }
                offset += 20
            }
            return count > 0
        }
        return false
    }
    
    static func removeOverride() throws {
        try FileManager.default.removeItem(at: overrideURL)
    }
    
    private static func copyIfExists(from src: URL, to dst: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path) else { return }
        try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: dst)
        try? fm.copyItem(at: src, to: dst)
    }
    
    private static func ensureIPadSupport(_ plistURL: URL) {
        guard let info = NSMutableDictionary(contentsOf: plistURL) else { return }
        var family = (info["UIDeviceFamily"] as? [Int]) ?? [1]
        for device in [1, 2] where !family.contains(device) {
            family.append(device)
        }
        info["UIDeviceFamily"] = family.sorted()
        info.write(toFile: plistURL.path, atomically: true)
    }
}
