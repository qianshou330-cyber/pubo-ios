"""Static source contracts for C122 fresh-install / reinstall Keychain reset with legacy in-place upgrade preservation."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class InstallKeychainResetContractTests(unittest.TestCase):
    def test_keychain_store_clears_both_vault_and_legacy_active_entries(self):
        source = (ROOT / 'App/Infrastructure/KeychainStore.swift').read_text()
        self.assertIn('static func clearAll() throws', source)
        self.assertIn('for account in ["vault", "active"]', source)
        self.assertIn('SecItemDelete(query(account) as CFDictionary)', source)
        self.assertIn('status == errSecSuccess || status == errSecItemNotFound', source)

    def test_app_session_evaluates_install_policy_before_creating_sandbox_directories(self):
        source = (ROOT / 'App/Infrastructure/AppSession.swift').read_text()
        eval_pos = source.index('InstallSessionPolicy.evaluate(')
        store_pos = source.index('store = try? ProtectedStore()')
        gif_pos = source.index('gifStickers = try GIFStickerVault(root: folder)')
        self.assertLess(eval_pos, store_pos, 'Install policy must run BEFORE ProtectedStore() creates Application Support/PUBO')
        self.assertLess(eval_pos, gif_pos, 'Install policy must run BEFORE GIFStickerVault creates Application Support/PUBO-GIF')

        for required in [
            'if !testing && !isolated {',
            'appropriateFor: nil, create: false',
            'case .keepExisting:',
            'case .markLegacyUpgrade:',
            'case .clearStaleKeychain:',
            'try KeychainStore.clearAll()',
            'defaults.set(true, forKey: InstallSessionPolicy.markerKey)',
            'keychainResetBlocked = true',
            '} else if !keychainResetBlocked, let secret = try KeychainStore.load() {',
            'guard !testMode, !keychainResetBlocked else { return }',
            'if keychainResetBlocked {\n                try KeychainStore.clearAll()',
        ]:
            self.assertIn(required, source)

    def test_privacy_manifest_declares_user_defaults_ca92_1(self):
        privacy = (ROOT / 'App/PrivacyInfo.xcprivacy').read_text()
        self.assertIn('NSPrivacyAccessedAPICategoryUserDefaults', privacy)
        self.assertIn('CA92.1', privacy)


if __name__ == '__main__':
    unittest.main()
