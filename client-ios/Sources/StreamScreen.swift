// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import SwiftUI
import UIKit

/// The stream in SwiftUI's full-screen cover; closing the cover ends the session.
@MainActor
struct StreamScreen: UIViewControllerRepresentable {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let target: StreamTarget

    func makeUIViewController(context: Context) -> StreamViewController {
        let dismiss = self.dismiss
        return StreamViewController(target: target, model: model, close: { dismiss() })
    }

    func updateUIViewController(_ vc: StreamViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: StreamViewController, coordinator: ()) {
        vc.end()
    }
}
