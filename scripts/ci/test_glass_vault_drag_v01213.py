#!/usr/bin/env python3
"""Regresión de arrastre seguro con acceso directo desde Liquid Glass."""
from pathlib import Path

root = Path(__file__).resolve().parents[2]
view = (root / "SolidSecViewer/ExplorerView.swift").read_text()
drag = (root / "SolidSecViewer/ExplorerDragMove.swift").read_text()
pane = (root / "SolidSecViewer/ExplorerVaultSplitPane.swift").read_text()
project = (root / "SolidSecViewer.xcodeproj/project.pbxproj").read_text()

checks = {
    "botón Vault dentro de Liquid Glass": view.index('Image(systemName: vaultPaneOpen ? "lock.open.fill" : "lock.shield")') < view.index('Menu {',view.index('private var explorerBottomDock')),
    "sin navegación extra": "openVaultSplit()" in view and "showTwoFilePanes()" in view,
    "mantiene divisor ajustable": "ExplorerResizableSplit(fraction: $splitFraction)" in view,
    "asa más accesible": ".frame(width: 44, height: 44)" in drag,
    "arrastre directo desde asa": "DragGesture(minimumDistance: 6, coordinateSpace: .global)" in drag and ".highPriorityGesture(dragGesture)" in drag,
    "vista previa destino": 'Suelta aquí' in drag and 'Lleva al panel de destino' in drag,
    "respuesta táctil al apuntar": "NikaidoTheme.haptic(.light)" in drag,
    "identificador de destino en carpeta cifrada": "case vaultFolder(UUID)" in drag,
    "zona por carpeta cifrada": "func explorerVaultFolderProbe(" in drag and ".explorerVaultFolderProbe(dragState, entry: entry)" in pane,
    "rechaza carpetas especiales para soltar": "!entry.isSecCollectionFolder" in pane and "!entry.isSecCollectionFolder" in drag,
    "ignora celdas fuera del scroll": ".intersection(panel.convert(panel.bounds, to: nil))" in drag and "parent is UIScrollView" in drag,
    "ubicaciones separadas por panel": "externalKey(pane: Int, id: UUID)" in drag and "location: location, pane: paneIndex" in view,
    "cancelación segura": "guard began, generation == attempt" in drag and "callbacks.ended(.zero, false)" in drag,
    "destino congelado al soltar": "ExplorerPendingDrop" in view and "presenting: pendingDrop" in view and "destinationLocationID: destination.id" in view,
    "prioriza carpeta sobre panel": drag.index("for entry in vaultFolderProbes.values") < drag.index("for (index, entry) in paneProbes"),
    "cifrado en carpeta seleccionada": "case .vaultFolder(let id) where splitOpen && vaultPaneOpen" in view and "destinationFolderID: id" in view,
    "arrastre sistema también acepta carpeta": "handleVaultDrop(providers, destinationFolderID: id)" in view,
    "muestra nombre de destino": 'privateVault.folderName(vaultSendDestinationID)' in view,
    "cifrado antes del borrado": view.index("try await ExplorerVaultBridge.send(") < view.index("try await ExplorerFileEngine.delete(items, root: root)"),
    "conservar original": "performSendToVault(deleteOriginals: false)" in view,
    "versión actual": project.count("MARKETING_VERSION = 0.12.24;") == 2 and project.count("CURRENT_PROJECT_VERSION = 64;") == 2,
}
for name, ok in checks.items():
    print(("[OK] " if ok else "[FAIL] ") + name)
assert all(checks.values()), "Regresión del arrastre a la bóveda"
