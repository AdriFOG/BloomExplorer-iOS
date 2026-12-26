<div align="center">
  <img src="assets/branding/BloomExplorer.png" alt="BloomExplorer mascot" width="112" />
  <h1>BloomExplorer for iPhone</h1>
  <p><strong>Your files. Your network. Your privacy.</strong></p>
  <p>An advanced native iOS file manager, with a dual-pane explorer, powerful archive tools and a private encrypted vault.</p>

  [![iOS 16+](https://img.shields.io/badge/iOS-16%2B-74F94C)](https://github.com/AdriFOG/BloomExplorer-iOS/releases/latest)
  [![Latest release](https://img.shields.io/github/v/release/AdriFOG/BloomExplorer-iOS)](https://github.com/AdriFOG/BloomExplorer-iOS/releases/latest)
  [![License: PolyForm Noncommercial 1.0.0](https://img.shields.io/badge/license-PolyForm%20Noncommercial-blue)](LICENSE)

  **[Download for iPhone](https://github.com/AdriFOG/BloomExplorer-iOS/releases/latest)** · **[Official website · Apps](https://adrifog.github.io/Bloombox-iOS-Installer/nuevo.html#apps)** · **[Windows companion](https://github.com/AdriFOG/BloomExplorer-iOS/releases/download/v0.12.23/Takopi-PC-Bridge-0.12.22.exe)**
</div>

## Screenshots

<p align="center">
  <img src="docs/screenshots/home.jpg" alt="BloomExplorer animated home, storage and file categories" width="29%" />
  <img src="docs/screenshots/file-manager.png" alt="File explorer with iCloud storage, folders and IPA package" width="29%" />
  <img src="docs/screenshots/vault.jpg" alt="Encrypted Vault, backup and remote access options" width="29%" />
</p>

## Features

### File management
- Browse iCloud Drive, On My iPhone, app storage and folders selected through Files.
- Two independent file panels; list and grid views, search, sorting, multi-selection and drag-and-drop.
- Copy, move, rename, create folders and delete files. Monitor file operations in the task panel.
- Quick access to recent documents and grouping by music, images, videos, documents, packages and other files.
- Connect to SMB network shares; compare folders and synchronize in both directions with conflict review and backups before replacement.

### Archives, packages and media
- Open and extract ZIP, RAR and 7z archives; browse supported archives before extraction.
- Explore IPA/APK/ZIP contents and extract individual files without executing them.
- Read IPA metadata, inspect Mach-O/dylib dependencies, DEB archives and SQLite databases in read-only mode. Inspection is not signature or safety verification.
- Preview compatible images, documents, audio and videos, with playback controls and Picture in Picture on supported installations.
- Share supported images/videos without common identifying metadata, leaving originals intact.
- Send an IPA or TIPA directly to BloomBox through the iOS share sheet when its installation extension is available.

### Takopi Vault
- Private encrypted storage using AES-256-GCM and block-based file encryption; unlock with the Vault password or supported biometrics.
- Compatible Solid Explorer .sec collections, protected thumbnails and a privacy shield.
- Export and restore encrypted .tkvault backups through Files or iCloud Drive.
- Back up the encrypted Vault directly to a Windows PC with Takopi PC Bridge and verify the backup before restoring.
- **Remote Vault (experimental):** connect to an existing encrypted PC backup via a one-time QR over pinned TLS on the same trusted local network. Browse compatible photos, text and videos on demand in read-only mode, including supported nested .sec collections, without moving the entire Vault to the iPhone.

### Native design
- Animated original BloomExplorer mascot, green accents and redesigned home.
- Native Liquid Glass app icon with dark and tinted appearances on supported iOS.
- Reduce Motion support and animation lifecycle management.

## Apps and downloads

| Platform | Download |
| --- | --- |
| iPhone · iOS 16+ (arm64) | [BloomExplorer 0.12.23 (build 62) IPA](https://github.com/AdriFOG/BloomExplorer-iOS/releases/download/v0.12.23/BloomExplorer-0.12.23-build62.ipa) |
| Windows · optional | [Takopi PC Bridge 0.12.22](https://github.com/AdriFOG/BloomExplorer-iOS/releases/download/v0.12.23/Takopi-PC-Bridge-0.12.22.exe) |
| Official BloomBox website | [Apps catalog and installation guide](https://adrifog.github.io/Bloombox-iOS-Installer/nuevo.html#apps) |
| Release details | [All releases](https://github.com/AdriFOG/BloomExplorer-iOS/releases) · [SHA-256 checksums](https://github.com/AdriFOG/BloomExplorer-iOS/releases/download/v0.12.23/SHA256SUMS.txt) |

The IPA is unsigned: install it using a compatible signing tool, or open it within BloomBox/LiveContainer. Some features depend on the iOS version, permissions and installation environment. iOS only provides access to permitted locations; this is not unrestricted system-wide file access.

## Privacy and backups

Remote Vault is read-only, experimental and intended for a trusted private LAN. Keep the QR private, never expose the bridge to the internet, and test with synthetic files before relying on it for important data. Verify backups before uninstalling, replacing, or restoring an existing Vault. iOS cannot guarantee prevention of every screenshot; a compromised device is outside the protection model.

See [Security](SECURITY.md), [PC Bridge documentation](tools/TakopiPCBridge/README.md) and [Remote Vault testing guide](tools/TakopiPCBridge/REMOTE_VAULT.md).

## Español

BloomExplorer es un gestor de archivos avanzado para iPhone: doble panel, iCloud, SMB, archivos comprimidos, inspector de paquetes, integración con BloomBox y bóveda cifrada con acceso remoto desde una PC. Descarga la app desde la [sección Apps del sitio oficial](https://adrifog.github.io/Bloombox-iOS-Installer/nuevo.html?lang=es#apps).

## Contributing

Built with Swift, SwiftUI and native iOS frameworks. Contributions and bug reports are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the [issue tracker](https://github.com/AdriFOG/BloomExplorer-iOS/issues).

BloomExplorer was previously known as Takopi Explorer / NikaView. Existing Vault formats and the bundle identifier are retained. The project's original software is available under [PolyForm Noncommercial 1.0.0](LICENSE). Noncommercial use, modifications and redistribution are permitted under its terms; commercial licenses are separate. Brand assets and third-party components are addressed in [Licensing](LICENSING.md).
