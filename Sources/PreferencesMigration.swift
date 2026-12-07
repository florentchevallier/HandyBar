// Copy of the preferences saved under the previous bundle identifier.

import Foundation

/// Up to build 16, HandyBar used the identifier "local.handybar", which is also the name of its
/// preferences domain. The old domain is left in place, so an older build still finds its settings.
let legacyPreferencesDomain = "local.handybar"

/// Copies the old preferences into the current domain once, only while the current domain is empty.
/// Returns true when something was copied.
@discardableResult
func migratePreferences(from oldDomain: String, to newDomain: String,
                        defaults: UserDefaults = .standard) -> Bool {
    guard oldDomain != newDomain,
          let old = defaults.persistentDomain(forName: oldDomain), !old.isEmpty,
          (defaults.persistentDomain(forName: newDomain) ?? [:]).isEmpty else { return false }
    defaults.setPersistentDomain(old, forName: newDomain)
    return true
}
