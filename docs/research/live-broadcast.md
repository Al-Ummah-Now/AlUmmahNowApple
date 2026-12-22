# Go live from Studio (spec 18.7, 19.7)

The contract for every Studio app is `docs/live-broadcast/APP-GO-LIVE.md` in
https://github.com/Al-Ummah-Now/AlUmmahNow: HTTPS HLS sent with `PUT` to the self-hosted live edge. It replaces the earlier
plan here (HaishinKit with RTMP or SRT); no third-party library is needed.

## Engine

`Packages/AUNStudio/Sources/AUNStudio/Live`:

| Type | Does |
|---|---|
| `LiveBroadcaster` | The state a page shows, and start, mute, switch camera and end |
| `LiveSender` | Order of the files, answers, retries, the settings read again on 403 or 404 |
| `LivePlaylist`, `LiveSegmentNumbers`, `LiveSegmentQueue`, `LiveBitrate` | The rules, without a camera or a server |
| `LiveEncoder`, `LiveEncoderRun`, `LiveAudioEncoder` | H.264 (VideoToolbox) and AAC, packaged by `AVAssetWriter` (`mpeg4AppleHLS`) |
| `LiveFrameSource` | Where frames come from; tests use a synthetic camera |
| `LiveStreamKey` (AUNCoreBridge) | The key; every text form of it is `[stream key]` |

- VideoToolbox encodes, not `AVAssetWriter` itself: the writer cannot change its bitrate without a new start, and each
  start is a discontinuity for viewers.
- The server marks a discontinuity in the recording where segment numbers have a hole, so each encoder start skips a number.
  `EXT-X-MEDIA-SEQUENCE` counts listed segments instead, as players need.
- The recording names one initialization file for all segments, so every encoder start uses the same settings.

## For the screens

`LiveCamera` is in the product `AUNStudioCapture`, because the Admin apps link `AUNStudio`. No app links it yet. The app that
does needs `NSCameraUsageDescription` and `NSMicrophoneUsageDescription` in English and Arabic, and on the Mac
the sandbox entitlements `com.apple.security.device.camera` and `com.apple.security.device.audio-input`.
