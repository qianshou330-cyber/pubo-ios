import XCTest
@testable import PUBOCore

final class InstallSessionPolicyTests: XCTestCase {
    func testFreshInstallWithoutMarkerOrLegacyDataClearsStaleKeychain() {
        XCTAssertEqual(
            InstallSessionPolicy.evaluate(hasInstallMarker: false, hasLegacySandboxData: false),
            .clearStaleKeychain
        )
    }

    func testInPlaceUpgradeFromLegacyBuildMarksUpgradeWithoutClearingKeychain() {
        XCTAssertEqual(
            InstallSessionPolicy.evaluate(hasInstallMarker: false, hasLegacySandboxData: true),
            .markLegacyUpgrade
        )
    }

    func testExistingMarkedInstallKeepsKeychainRegardlessOfLegacyData() {
        XCTAssertEqual(
            InstallSessionPolicy.evaluate(hasInstallMarker: true, hasLegacySandboxData: false),
            .keepExisting
        )
        XCTAssertEqual(
            InstallSessionPolicy.evaluate(hasInstallMarker: true, hasLegacySandboxData: true),
            .keepExisting
        )
    }

    func testMarkerKeyIsStableNamespacedIdentifier() {
        XCTAssertEqual(InstallSessionPolicy.markerKey, "pubo.installSessionMarkerV1")
    }
}
