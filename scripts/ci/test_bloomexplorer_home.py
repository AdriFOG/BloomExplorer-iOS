"""BloomExplorer: visual contracts, retained actions and transparent asset layers."""
from pathlib import Path
import json, struct
root=Path(__file__).resolve().parents[2]
home=(root/'SolidSecViewer/HomeView.swift').read_text()
filters=(root/'SolidSecViewer/ExplorerGlobalFiles.swift').read_text()
surface=home.split('private struct HomeTintedCardSurface: View {',1)[1].split('private struct HomeQuickAccessRow',1)[0]
checks={
 'Home follows effective theme': '@Environment(\\.colorScheme)' in home and 'colorScheme == .light ? Color(red: 0.945' in home and 'Color.primary' in home,
 'Light cards and vault adapt': 'Color.white.opacity(0.82)' in surface and 'let vaultColors: [Color] = colorScheme == .light' in home and 'RadialGradient(colors: vaultColors' in home,
 'No fixed white text in redesigned Home': 'foregroundStyle(Color.white)' not in home.split('struct HomeFolderTourView',1)[0] and 'foregroundStyle(.white)' not in home.split('struct HomeFolderTourView',1)[0],
 'Static black green and blue background': 'Color.black' in home and home.count('RadialGradient(')>=3 and 'TimelineView(.animation' not in home,
 'Neutral 7% cards without colored strokes': 'Color.white.opacity(0.07)' in surface and 'cornerRadius: 20' in surface and 'stroke' not in surface,
 'Readability fallback': 'accessibilityReduceTransparency' in surface,
 'Mascot opens actual settings': 'BloomHomeMascot(enabled: motionEnabled)' in home and 'onOpenExplorer(.settings)' in home and '¡Hazme click!' in home,
 'Layer periods': 'homeWait(4.3)' in home and 'homeWait(5.25)' in home and 'homeWait(4.25)' in home and 'homeWait(0.1875)' in home,
 'Animations stop offscreen, sheets, Reduce Motion, power and thermal': all(x in home for x in ['homeVisible && !reduceMotion','scenePhase == .active','!lowPower','thermalState != .critical','tourSource == nil && !showAllFolders','homeVisible = false','.task(id: enabled)','Task.isCancelled']),
 'Vault 66 points, gradient border, halo and bounded shine': all(x in home for x in ['onOpenVault()','frame(minHeight: 66)','BloomVaultSurface(enabled: motionEnabled)','AngularGradient','BloomVaultLock','shine * (proxy.size.width + 80)']),
 'Both original storage tours and all folders accessible': all(x in home for x in ['tourSource = .iCloud','tourSource = .iPhone','HomeFolderTourView(source: source','HomeAllFoldersView(locations: locations)','Todas mis carpetas','onOpenExplorer(.files)']),
 'Both quick actions and saved paths': 'onOpenExplorer(.smb)' in home and 'HomeQuickAccessRow(title: "Documents"' in home and 'savedFavorites.resolve' in home and 'recentFolders.prefix(4)' in home,
 'All and six category actions': all(x in home for x in ['onOpenExplorer(.global(.all))','onOpenExplorer(.global(category.filter))','symbol: "music.note"','symbol: "photo.fill"','symbol: "film.fill"','symbol: "doc.text.fill"','symbol: "shippingbox.fill"','symbol: "doc.fill"','count: 3']),
 'Existing text category preserved and Other real': 'case .text: return ExplorerFileKinds.text.contains(pathExtension)' in filters and 'case .other:' in filters,
}
for n in ['BloomMascotBody','BloomMascotEyes','BloomMascotHelmet','BloomMascotTool']:
 folder=root/'SolidSecViewer/Assets.xcassets'/(n+'.imageset')
 spec=json.loads((folder/'Contents.json').read_text());png=(folder/spec['images'][0]['filename']).read_bytes()
 checks[n+' transparent 256px asset']=png[:8]==b'\x89PNG\r\n\x1a\n' and struct.unpack('>II',png[16:24])==(256,256) and png[25] == 6 and f'layer("{n}")' in home
for name, passed in checks.items(): print(('OK ' if passed else 'FAIL ')+name)
assert all(checks.values())
