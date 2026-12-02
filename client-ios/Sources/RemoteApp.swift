// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import SwiftUI

/// Sodium Remote for iPhone and iPad: the computers list, and a stream in full screen over it.
@main
@MainActor
struct RemoteApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            HostListView()
                .environmentObject(model)
                // sodium-remote://server?… links from whoever runs a server.
                .onOpenURL { model.openServerLink($0.absoluteString) }
        }
    }
}
