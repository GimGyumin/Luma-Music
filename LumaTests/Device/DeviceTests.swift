import Foundation
import Testing

/// Checks that need real hardware or system services. Off by default: see docs/TESTING.md.
extension Trait where Self == ConditionTrait {
    /// Runs only with `LUMA_DEVICE_TESTS=1`: the test drives a real audio engine, clock or local HTTP server.
    static var deviceOnly: Self {
        .enabled(if: ProcessInfo.processInfo.environment["LUMA_DEVICE_TESTS"] == "1")
    }
}

@MainActor
@Suite("Device", .serialized, .deviceOnly)
struct DeviceTests {}
