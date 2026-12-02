// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
/// `Welcome.features`, core's `msg::feature` bits (UniFFI has no constants). `listed` says the computer sent the list at
/// all: Sodium Remote 0.2.4 and older don't, so 0 there means "older", not "can't".
enum HostFeature {
    static let listed: UInt32 = 1
    static let pads: UInt32 = 1 << 1
    static let gameMode: UInt32 = 1 << 2
}
