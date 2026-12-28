//
//  FlagCompanionApp.swift
//  FlagCompanion
//
//  Created by Isaque da Silva Targino on 17/10/26.
//

import AppKit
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
                if let folder = library.activeChallengeFolder {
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
            LibraryCommands(model: library)
            ChallengeCommands()
        }

        Settings { AppearanceSettings().companionAppearance() }
    }
}
