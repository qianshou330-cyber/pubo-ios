import Foundation

/// Distinguishes a genuinely fresh install (including reinstall after uninstall, where iOS wipes the
/// app sandbox while preserving Keychain items) from an existing install or in-place upgrade.
public enum InstallSessionPolicy {
    public static let markerKey = "pubo.installSessionMarkerV1"

    public enum Action: Equatable, Sendable {
        /// Already initialized under this install; preserve Keychain as-is.
        case keepExisting
        /// In-place upgrade from a build prior to marker introduction; write marker and preserve Keychain.
        case markLegacyUpgrade
        /// Brand-new install or reinstall after uninstall; clear stale Keychain items before writing marker.
        case clearStaleKeychain
    }

    public static func evaluate(hasInstallMarker: Bool, hasLegacySandboxData: Bool) -> Action {
        if hasInstallMarker { return .keepExisting }
        return hasLegacySandboxData ? .markLegacyUpgrade : .clearStaleKeychain
    }
}
