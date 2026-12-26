# Local folder access — regression test

Reported on iPhone with BloomExplorer installed as a standalone iOS app: a user-created folder in “On My iPhone” was selected successfully, but the subsequent permission check failed, with NSCocoaErrorDomain 257. The exact cause is unconfirmed; the previous implementation standardized the security-scoped URL before opening its scope.

## Change
- Acquire and retain the exact URL received from the document picker (and exact bookmark resolution for restored locations). Canonicalization is used for identity checks only.
- Check actual directory enumeration before recording a new or restored folder as available. Balance successful scope acquisition on rejected or duplicate selections; retain the scope only for a live location.
- Coordinate reads first, use direct enumeration as a compatibility fallback, and report original scope, coordinator errors, bookmark fallback and final enumeration. Diagnostics omit the private file-system path and bookmark data.
- Do not change entitlements, the sandbox, the user's existing saved bookmarks or unrelated Vault functionality.

## On-device validation (pending)
1. Standalone BloomExplorer on a real iPhone (not simulator): create a new synthetic folder in “On My iPhone” with one test file. In Settings > Privacy & Security > Files and Folders, check whether BloomExplorer appears/has access. Select only the test folder with the existing folder picker.
2. Confirm the actual file is visible and the folder is present exactly once. Add a second test file using Files and confirm it appears on refresh.
3. Close/relaunch BloomExplorer, confirm the bookmarked folder still works; test preexisting iCloud folder, revoked permission, a moved folder, empty authorized folder, cancel, duplicate and removal.
4. If it fails, collect only the new diagnostic's scope/coordination/bookmark domains and codes, without private paths. If original-scope is false and both reads fail, the authorization itself was not delivered or usable; inspect the signing/provider interaction using normal iOS tooling, not expanded entitlements or sandbox escapes.
5. Repeat inside BloomBox only after native access works. No actual user Vault or private files needed.

Static regression guards passed locally. Xcode/iPhone testing remains required. Apple API guidance: https://developer.apple.com/documentation/uikit/providing-access-to-directories
