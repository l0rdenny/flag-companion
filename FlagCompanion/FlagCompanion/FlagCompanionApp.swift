//
//  FlagCompanionApp.swift
//  FlagCompanion
//
//  Created by Isaque da Silva Targino on 17/10/26.
//

import AppKit
import LogStore
import TerminalKit
import SwiftUI

@main
struct FlagCompanionApp: App {
    @State private var library = LibraryModel()

    init() {
        // Terminal tabs live inside the workspace; macOS window tabs would
        // add a second, competing tab bar and claim ⌘T-style shortcuts.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        Window("Flag Companion", id: "library") {
            Group {
                if library.needsSetup {
                    FirstRunView(model: library)
                } else if let folder = library.activeChallengeFolder {
                    ChallengeWindow(challengeFolder: folder, library: library)
                        .id(folder)
                } else {
                    LibraryView(model: library)
                }
            }
            .companionAppearance()
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1060, height: 680)
        .commands {
            if !library.needsSetup { LibraryCommands(model: library) }
            ChallengeCommands()
        }

        Settings { CompanionSettings(model: library).companionAppearance() }
    }
}

private struct ShellDetails: View {
    private let shell = UserShell.path()

    var body: some View {
        Text(shell).font(.body.monospaced())
        if URL(filePath: shell).lastPathComponent == "zsh", InstalledShellIntegration.folder != nil {
            Label("Structured command recording is available.", systemImage: "checkmark.circle")
        } else {
            Label("Structured recording needs zsh and its integration. Only raw output is available. Commands only may produce no entries.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        Text("Flag Companion leaves ~/.zshrc unchanged.").foregroundStyle(.secondary)
    }
}

private struct RecordingOptions: View {
    @Binding var policy: RecordingPreferences

    var body: some View {
        Toggle("Record terminal output", isOn: $policy.recordOutput)
        Text("Turn this off to keep only confirmed commands and their metadata. You can still save evidence manually.")
            .foregroundStyle(.secondary)
        Toggle("Start new terminals paused", isOn: $policy.startPaused)
        Text("Each challenge starts with \(StorageBudget.defaultLimit / 1_048_576) MiB of storage.")
    }
}

private struct CompanionSettings: View {
    let model: LibraryModel
    @State private var policy = RecordingPreferences()

    var body: some View {
        TabView {
            VStack(alignment: .leading, spacing: 14) {
                if model.needsSetup {
                    Text("Finish setup in the library window to change recording settings.")
                } else {
                    HStack {
                        Text(model.rootFolder.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Change Folder…", action: model.chooseRootFolder)
                            .disabled(model.activeChallengeFolder != nil)
                    }
                    Divider()
                    ShellDetails()
                    Divider()
                    RecordingOptions(policy: $policy)
                    Text("Changes apply to new tabs.").foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .onAppear { policy = RecordingPreferences() }
            .onChange(of: model.needsSetup) { policy = RecordingPreferences() }
            .onChange(of: policy.recordOutput) { policy.save(to: .standard) }
            .onChange(of: policy.startPaused) { policy.save(to: .standard) }
            .tabItem { Label("Library & Recording", systemImage: "terminal") }
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "paintpalette") }
        }
        .frame(width: 710, height: 520)
    }
}

private struct FirstRunView: View {
    let model: LibraryModel
    @State private var step = 0
    @State private var selection: URL?
    @State private var policy = RecordingPreferences()
    @State private var themes = ThemeSelection()
    @State private var failure: String?
    private let titles = ["Welcome to Flag Companion", "Library folder", "Login shell", "Recording", "Appearance", "Review setup"]
    private var folder: URL { selection ?? model.rootFolder }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Step \(step + 1) of \(titles.count)").foregroundStyle(.secondary)
            ProgressView(value: Double(step + 1), total: Double(titles.count))
            Text(titles[step]).font(.largeTitle.bold())
            switch step {
            case 0:
                Text("Keep terminal sessions, notes and screenshots together for each challenge.")
                Text("Logs can include confirmed commands, terminal output and sensitive information.")
                Text("Keystrokes are never recorded directly. Text echoed by the shell can appear in output.")
            case 1:
                Text("Choose a private folder for your CTFs. You can also use a folder inside an Obsidian vault.")
                Text(folder.path).textSelection(.enabled)
                Button("Choose Folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    panel.directoryURL = folder
                    if panel.runModal() == .OK { selection = panel.url }
                }
            case 2: ShellDetails()
            case 3: RecordingOptions(policy: $policy)
            case 4:
                ThemePicker(app: $themes.app, terminal: $themes.terminal, sync: $themes.sync)
            default:
                Text(folder.path).textSelection(.enabled)
                ShellDetails()
                Text(policy.recordOutput ? "Commands and output" : "Commands only")
                Text(policy.startPaused ? "New terminals start paused" : "New terminals start recording")
                LabeledContent("App theme", value: themes.app.rawValue)
                LabeledContent("Terminal theme", value: themes.sync ? "Same as app" : themes.terminal.rawValue)
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            Spacer()
            HStack {
                if step > 0 { Button("Back") { failure = nil; step -= 1 } }
                Spacer()
                if step == titles.count - 1 {
                    Button("Open Library") { finish(create: false) }
                    Button("Create First CTF…") { finish(create: true) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue") { step += 1 }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(width: 640, height: 550)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color(rgb: themes.app.palette.text))
        .tint(themes.app.accent)
        .background(themes.app.base)
    }

    private func finish(create: Bool) {
        do {
            try model.finishSetup(at: folder, recording: policy, themes: themes)
            if create { model.creation = .ctf }
        } catch {
            failure = error.localizedDescription
        }
    }
}
