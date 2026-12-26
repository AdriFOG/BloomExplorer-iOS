# BloomExplorer 0.12.23 · test builds 61–62

- New visible name, same bundle identifier and existing Vault storage.
- Remote Vault opens nested .sec collections using the separate original password locally.
- Verified legacy file ranges, cancellation, memory bounds and privacy shield.
- PC Bridge 0.12.22 remains protocol compatible.
- Experimental: validate with synthetic backups first, then only read existing personal backups.


## Build 62 (combined candidate)
- Includes the redesigned BloomExplorer Home, layered mascot and motion/accessibility controls.
- Restores the embedded framework runpath for standalone iOS startup; CI checks the actual Mach-O LC_RPATH as well as framework presence.
- Keeps the existing bundle identifier and Vault format. Standalone iPhone launch must be confirmed on device.

- Adds native Icon Composer layers for Liquid Glass, dark and tinted modes, retaining the original mascot artwork.

- Remote Vault: playback audio session, verified in-memory video posters, and hide files smaller than 100 KB (including decoded .sec size; folders preserved).
