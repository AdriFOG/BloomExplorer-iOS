#!/usr/bin/env python3
"""Regression: softer two-tone home cards that follow the existing appearance."""
from pathlib import Path
root=Path(__file__).resolve().parents[2]
home=(root/"SolidSecViewer/HomeView.swift").read_text()
project=(root/"SolidSecViewer.xcodeproj/project.pbxproj").read_text()
surface=home.split("private struct HomeTintedCardSurface: View {",1)[1].split("private struct HomeQuickAccessRow: View",1)[0]
cards=home.split("private var storageSection: some View {",1)[1].split("// MARK: Vault",1)[0]
checks={
    "neutral seven percent surface": "Color.white.opacity(0.07)" in surface and "stroke" not in surface,
    "reduced transparency respected": "accessibilityReduceTransparency" in surface,
    "requested accent": "116.0 / 255" in home and "249.0 / 255" in home,
    "static ambient wallpaper": "Color.black" in home and "RadialGradient" in home and "TimelineView(.animation" not in home,
    "both storage routes": "tourSource = .iCloud" in home and "tourSource = .iPhone" in home,
    "Vault still opens": "onOpenVault()" in home and "BloomVaultSurface(enabled: motionEnabled)" in home,
    "quick access retained": "savedFavorites.resolve" in home and "recentFolders.prefix(4)" in home and "onOpenExplorer(.smb)" in home,
    "category view keeps tap navigation": "onOpenExplorer(.global(category.filter))" in home,
    "existing card press animations": "NikaidoPressCardStyle()" in home,
    "settings and all-folders retained": "onOpenExplorer(.settings)" in home and "HomeAllFoldersView" in home,
 "version":project.count("MARKETING_VERSION = 0.12.23;")==2 and project.count("CURRENT_PROJECT_VERSION = 61;")==2
}
for name,ok in checks.items():print(("[OK] " if ok else "[FAIL] ")+name)
assert all(checks.values()),"Two-tone cards regression"
