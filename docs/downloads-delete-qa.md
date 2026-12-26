# Downloads deletion regression

The standalone iPhone app reported "outside authorized root" when moving selected Downloads files to the app's trash. The exact failing stage is not yet confirmed.

Changes: accept only the well-known iOS /var vs /private/var alias for literal path comparisons, keep component-boundary and existing symbolic-link/canonical containment checks, use filesystem leaf rather than display name to create trash metadata, retain the write-ahead index, and report T01/T02/T03 when an expected authorized path cannot be matched. No direct permanent deletion fallback or extension of a grant.

Verification on physical iPhone: use an authorized test folder and copies of 8 small synthetic files. Test single and multi-delete; confirm successful files in Papelera, then restore all (test name collision). Check a stale/missing file stops the batch but prior moves can be undone. Repeat in iCloud Downloads, On My iPhone folder and BloomExplorer's own folder. If a location cannot be authorized at all, use the local-folder-access QA separately. Do not use important files. A rejected or different File Provider path must stay blocked.

Local source contracts and the synthetic RAR/ZIP, cancellation, provider partial-failure and restore collision models passed. Added native XCTest cases for /var alias boundaries and display-name mismatch; those require Xcode and are not yet run.

Build 63 device regression: generic outside-root alert persists. Follow-up: canonical containment now also normalizes the system alias, and if Foundation leaves a new nested destination unresolved, resolves its nearest existing ancestor and appends missing components. Permission errors are propagated; symlinks below the authorized root remain rejected by checkedPath. The trash path is constructed one component at a time. T04–T09 identify each downstream stage without exposing private paths. Test on iPhone using a new test folder and dummy files (single/multiple, spaces/percent/Unicode, nested folder), restore, collision, cancel. Do not mark the device bug fixed before confirmation.
