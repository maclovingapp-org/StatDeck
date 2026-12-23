import Foundation
import Testing
@testable import StatDeckCore

@Suite("Permission mapping")
struct PermissionMappingTests {
    @Test(arguments: [(0, PermissionState.notRequested), (1, .denied), (2, .granted), (3, .limited), (4, .limited),
                      (5, .unavailable), (-1, .unavailable)])
    func notifications(raw: Int, expected: PermissionState) {
        #expect(PermissionMapping.notifications(rawStatus: raw) == expected)
    }

    @Test(arguments: [(0, PermissionState.notRequested), (1, .restricted), (2, .denied), (3, .granted), (4, .granted),
                      (99, .unavailable)])
    func locationWithServicesOn(raw: Int, expected: PermissionState) {
        #expect(PermissionMapping.location(rawStatus: raw, servicesEnabled: true) == expected)
    }

    @Test(arguments: [(0, PermissionState.notRequested), (1, .restricted), (2, .restricted), (3, .restricted),
                      (4, .restricted), (99, .restricted)])
    func locationWithServicesOffIsRestricted(raw: Int, expected: PermissionState) {
        #expect(PermissionMapping.location(rawStatus: raw, servicesEnabled: false) == expected)
    }

    @Test(arguments: [(0, PermissionState.notRequested), (1, .restricted), (2, .denied), (3, .granted), (4, .limited),
                      (7, .unavailable)])
    func calendars(raw: Int, expected: PermissionState) {
        #expect(PermissionMapping.calendars(rawStatus: raw) == expected)
    }

    @Test(arguments: [(0, PermissionState.notRequested), (1, .restricted), (2, .denied), (3, .granted), (4, .unavailable)])
    func bluetooth(raw: Int, expected: PermissionState) {
        #expect(PermissionMapping.bluetooth(rawStatus: raw) == expected)
    }

    @Test(arguments: [(0, PermissionState.notRequested), (1, .granted), (2, .denied), (3, .unavailable), (4, .unavailable)])
    func loginItem(raw: Int, expected: PermissionState) {
        #expect(PermissionMapping.loginItem(rawStatus: raw) == expected)
    }

    @Test func everyPermissionExplainsItself() {
        for kind in PermissionKind.allCases {
            #expect(!kind.displayName.isEmpty)
            #expect(!kind.symbolName.isEmpty)
            #expect(!kind.feature.isEmpty && !kind.reason.isEmpty && !kind.dataAccessed.isEmpty)
            #expect(!kind.leavesMac.isEmpty && !kind.worksWithout.isEmpty)
            #expect(!kind.recoverySteps.isEmpty)
            if kind == .privilegedHelper || kind == .systemProcesses {
                #expect(kind.settingsURL == nil)
            } else {
                #expect(kind.settingsURL?.scheme == "x-apple.systempreferences")
            }
        }
        #expect(Set(PermissionState.allStates.map(\.displayName)).count == PermissionState.allStates.count)
    }
}

private extension PermissionState {
    static let allStates: [PermissionState] = [.notRequested, .granted, .limited, .denied, .restricted, .unavailable]
}
