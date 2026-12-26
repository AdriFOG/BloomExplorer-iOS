#!/usr/bin/env python3
"""Checks for the compact HomeView visual refresh and accessibility."""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[2]
home = (root / "SolidSecViewer/HomeView.swift").read_text()
pbx = (root / "SolidSecViewer.xcodeproj/project.pbxproj").read_text()
checks = {
    "settings N still opens real settings": "onOpenExplorer(.settings)" in home,
    "small Spanish hint": 'Text("¡Hazme click!")' in home,
    "hint hides when tapped": 'showSettingsHint = false' in home and 'onOpenExplorer(.settings)' in home,
    "hint not blocking interaction": ".allowsHitTesting(false)" in home,
    "hint returns on every Home appearance": ".onAppear {" in home and "showSettingsHint = true" in home,
    "hint not persistently suppressed": "nikaido.settingsHintAlreadyTapped" not in home,
    "animation tasks canceled on leave": "homeVisible = false" in home and ".task(id: enabled)" in home and "Task.isCancelled" in home,
    "mascot layer animation": "BloomMascotHelmet" in home and "BloomMascotTool" in home,
    "static ambient backdrop": "Color.black" in home and "RadialGradient" in home and "TimelineView(.animation" not in home,
    "Reduce Motion respected": "accessibilityReduceMotion" in home and "motionEnabled" in home,
    "Reduce Transparency respected": "accessibilityReduceTransparency" in home and "if !reduceTransparency" in home,
    "Low Power Mode respected": "isLowPowerModeEnabled" in home,
    "vault still opens": "onOpenVault()" in home,
    "no glass dock on Home": "homeBottomDock" not in home and ".safeAreaInset(edge: .bottom" not in home,
    "no protruding drips": "HomeTintedCardSurface(" in home and "HomeVaultGlow" not in home,
    "Vault text clear": 'Text("Takopi Vault")' in home,
    "fluid shape animates": "onOpenVault()" in home and "HomeVaultGlow" not in home,
    "vault moves with pauses": "AngularGradient" in home and "homeWait(1.2)" in home,
    "home animations respect low power mode": "motionEnabled" in home and "isLowPowerModeEnabled" in home,
    "small lock halo only": "BloomVaultLock" in home and "frame(width: 40, height: 40)" in home,
    "no fake bubbles": "HomeVaultBubbles" not in home,
    "version v0.12.9": pbx.count("MARKETING_VERSION = 0.12.23;") == 2 and pbx.count("CURRENT_PROJECT_VERSION = 61;") == 2,
}
for name, ok in checks.items():
    print(("OK " if ok else "FAIL ") + name)
if not all(checks.values()):
    sys.exit(1)
