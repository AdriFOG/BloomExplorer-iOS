"""Remote media UI and privacy contract. Actual AVFoundation behavior requires iPhone QA."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[2]
client = (root/'SolidSecViewer/TakopiRemoteVault.swift').read_text()
player = (root/'SolidSecViewer/PrivateVaultVideoPlayer.swift').read_text()
policy = client.split('private enum RemoteListingPolicy {', 1)[1].split('@MainActor',1)[0]
assert 'if entry.kind == .folder { return true }' in policy
assert 'entry.originalSize >= header + minimumBytes' in policy
assert 'sec ? Int64(SecCollectionCrypto.headerSize) : 0' in policy
threshold = int(re.search(r'minimumBytes: Int64 = ([\d_]+)', policy).group(1).replace('_',''))
assert threshold == 100000
for header in (0, 32):
    for size, expected in [(0,False),(99999,False),(100000,True),(100001,True)]:
        assert ((size+header) >= header+threshold) == expected
assert client.count('RemoteListingPolicy.visible(') >= 6
assert 'session.setCategory(.playback, mode: .moviePlayback, options: [])' in client
assert 'try session.setActive(true)' in client
assert 'self.beginAudio()\n                    playback.play()' in client
assert 'playback = nil\n        endAudio()' in client
assert 'session.setCategory(previous.0, mode: previous.1, options: previous.2)' in client
assert 'posterQueue.count < 32' in client and 'posterOrder.count >= 24' in client
assert 'private var remaining = 24 * 1024 * 1024' in client
assert 'try posterBudget?.consume($1)' in client
assert 'entry.blobChunkSHA256 != nil || entry.originalSize <= 12 * 1024 * 1024' in client
assert 'return try reader(entry, verifyLegacy: true, posterBudget: budget)' in client
assert 'RemoteSecVideoReader(outer: outer, key: key, salt: salt, iv: iv)' in client
assert 'posterGeneration == generation' in client
assert 'posterBudget?.cancel()' in client and 'posterWorker?.cancel()' in client
assert 'posters.removeAll()' in client and 'func closePreview() {\n        selection = UUID()\n        stopPosters()' in client
assert 'func closeSec() {\n        stopPosters()' in client
assert 'PrivateVaultVideoThumbnailOperation(loader: loader)' in client
assert 'generation' in client and 'generateJPEG(seconds: 0.25)' in client
assert 'generator.maximumSize = CGSize(width: 512, height: 512)' in player
assert 'func generateJPEG(seconds: Double = 1.0)' in player
for forbidden in ('FileManager','write(to:', 'UIPasteboard','URLSession','print('):
    assert forbidden not in client, forbidden
print('REMOTE MEDIA: size boundaries, audio lifecycle, bounded authenticated posters and privacy wiring OK')
