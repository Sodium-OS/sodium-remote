// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
// What the stream's files need from the app, with no AppKit or UIKit: the build's identity, the log, the main
// thread, the clocks and the core's listener. Everything in Shared/ builds for macOS and for iOS (client-ios
// compiles this folder into its app).
import Foundation
import os
import QuartzCore
import RemoteCore
import RemoteKit

/// Which build this is. A test build (`build-app.sh --test-id`) has the bundle ID `com.sodiumos.remote.dev` and keeps
/// its data, its Keychain items and its logs apart from a release's, so it can never touch that app's pairings or
/// device key. One source builds both; nothing but the bundle ID differs. The constants are `Brand`'s (mirroring
/// remote/core/src/brand.rs); the data folder, Keychain service, log subsystem, queue labels and the defaults domain
/// all follow the bundle ID.
enum AppIdentity {
    /// A binary run outside an app bundle (`swift run`, the bare executable) has no bundle ID: it is never a release,
    /// so it takes the test identity rather than a release's data and Keychain items.
    static let bundleID = Bundle.main.bundleIdentifier ?? Brand.bundleIDDev
    static let isTestBuild = Brand.isTestBuild(bundleID: bundleID)
    /// The folder name under Application Support and Logs: the bundle ID (`com.sodiumos.remote`, or `….dev`).
    static let dataFolder = bundleID
    /// The preferences domain (`~/Library/Preferences/<id>.plist`): `UserDefaults.standard` uses it by itself.
    static let defaultsDomain = bundleID

    /// `<bundle ID>.<part>`: a dispatch queue, a toolbar or a notification identifier.
    static func label(_ part: String) -> String {
        Brand.label(part, bundleID: bundleID)
    }
}

/// The log: stderr (run the binary from a terminal to see it) and the
/// unified log (`log stream --predicate 'subsystem == "com.sodiumos.remote"'`, or `com.sodiumos.remote.dev` in the test build).
enum Log {
    static let logger = Logger(subsystem: AppIdentity.bundleID, category: "remote")

    static func info(_ s: String) {
        FileHandle.standardError.write(("remote: " + s + "\n").data(using: .utf8) ?? Data())
        logger.info("\(s, privacy: .public)")
    }

    static func error(_ s: String) {
        FileHandle.standardError.write(("remote: error: " + s + "\n").data(using: .utf8) ?? Data())
        logger.error("\(s, privacy: .public)")
    }
}

/// Run on the main thread, isolated to the main actor (from any thread).
func onMain(_ body: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { body() }
    } else {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { body() }
        }
    }
}

/// Now, as `CACurrentMediaTime` (seconds of `mach_absolute_time`): the clock
/// of `NSEvent.timestamp`, `CAMetalDisplayLink` and `presentedTime`.
func hostNow() -> Double {
    CACurrentMediaTime()
}

/// Maps host time (CACurrentMediaTime seconds) onto the live session's clock
/// (µs, what the core's frame times and `Msg::Vsync` use) and onto the stats
/// recorder's clock (µs since its epoch). Thread-safe.
final class ClockMap {
    private let lock = NSLock()
    /// sessionUs − hostUs, set on every (re)connection (a new session clock).
    private var sessionOffsetUs: Double?
    /// The recorder's epoch, host seconds.
    let epochHost: Double

    init(epochHost: Double) {
        self.epochHost = epochHost
    }

    /// Read the core's session clock once, between two host reads.
    func sync(with core: RemoteClient) {
        let a = hostNow()
        guard let s = core.sessionClockUs() else { return }
        let b = hostNow()
        lock.lock()
        sessionOffsetUs = Double(s) - (a + b) / 2 * 1e6
        lock.unlock()
    }

    var synced: Bool {
        lock.lock()
        defer { lock.unlock() }
        return sessionOffsetUs != nil
    }

    /// Host seconds → session µs.
    func sessionUs(host t: Double) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        guard let o = sessionOffsetUs else { return nil }
        return clampedUs(t * 1e6 + o)
    }

    /// Session µs → recorder µs.
    func recorderUs(session s: Int64) -> Int64 {
        lock.lock()
        let o = sessionOffsetUs ?? 0
        lock.unlock()
        return clampedUs(Double(s) - o - epochHost * 1e6)
    }

    /// Host seconds → recorder µs.
    func recorderUs(host t: Double) -> Int64 {
        clampedUs((t - epochHost) * 1e6)
    }

    /// Int64(Double) traps out of range: a time from a host's bad stamp is clamped instead.
    private func clampedUs(_ d: Double) -> Int64 {
        guard d.isFinite else { return 0 }
        return Int64(min(max(d, -9.2e18), 9.2e18))
    }
}

extension Codec {
    /// The codec as the stats and the log name it (never translated).
    var label: String {
        switch self {
        case .hevc420: return "HEVC 4:2:0"
        case .hevc444: return "HEVC 4:4:4"
        case .av1: return "AV1 4:2:0"
        case .h264: return "H.264 4:2:0"
        }
    }
}

/// Where video frames go without a hop to the main thread (the decoder).
protocol VideoSink: AnyObject {
    func videoFrame(_ f: VideoFrame)
    func videoFrameLost(_ id: UInt32)
}

/// The core's listener. `onEvent` runs on a Rust thread: video frames go
/// straight to the current session's decoder; everything else hops to main.
final class CoreListener: ClientListener, @unchecked Sendable {
    private let lock = NSLock()
    private weak var sink: VideoSink?
    /// Set on main; called on main.
    var handler: (@MainActor (RemoteEvent) -> Void)?

    func setVideoSink(_ s: VideoSink?) {
        lock.lock()
        sink = s
        lock.unlock()
    }

    private func currentSink() -> VideoSink? {
        lock.lock()
        defer { lock.unlock() }
        return sink
    }

    func onEvent(event: RemoteEvent) {
        switch event {
        case .videoFrame(let f):
            currentSink()?.videoFrame(f)
        case .videoFrameLost(let id):
            currentSink()?.videoFrameLost(id)
        default:
            onMain { [weak self] in
                self?.handler?(event)
            }
        }
    }
}
