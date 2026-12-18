# VideoReviewer

Universal Sports & Motion Video Reviewer for iOS/iPadOS. Designed for athletes and coaches to analyze form, compare techniques, and track progress.

## Features

### Recording
- High frame rate capture: 30/60/120/240 FPS (device dependent)
- Front/back camera support
- Recording timer display

### Playback & Scrubbing
- Frame-accurate timeline scrubbing
- Variable speed playback (0.1x, 0.25x, 0.5x, 1.0x)
- Frame stepping (+1/-1 frame buttons)

### Annotation Tools
- Freehand drawing
- Straight lines
- Circles and rectangles
- 3-point angle measurement (displays degrees)
- Multiple colors (red, yellow, green, blue, white)
- Undo and clear functions

### Dual-Video Comparison
- Side-by-side or stacked layout (adapts to orientation)
- Synchronized timeline scrubbing
- Independent horizontal flip/mirror per video
- Import reference videos from Photos

### Storage
- Local-first storage (no cloud required)
- Import videos from Photos library
- Session management with sport tagging

## Requirements

- iOS 17.0+ / iPadOS 17.0+
- Xcode 15.0+
- Swift 5.9+

## Building

1. Open `ios/VideoReviewer.xcodeproj` in Xcode
2. Select your development team in Signing & Capabilities
3. Build and run on device (camera requires physical device)

## Project Structure

```
ios/
├── VideoReviewer.xcodeproj/
├── Sources/
│   ├── VideoReviewerApp/
│   │   ├── VideoReviewerApp.swift   # App entry point
│   │   ├── RecordView.swift         # Camera recording UI
│   │   ├── LibraryView.swift        # Video library browser
│   │   ├── ReviewView.swift         # Playback + annotations
│   │   └── CompareView.swift        # Dual-video comparison
│   └── VideoReviewerCore/
│       ├── CameraManager.swift      # AVFoundation HFR capture
│       ├── VideoPlayerController.swift
│       ├── DualVideoController.swift
│       ├── AnnotationEngine.swift
│       ├── VideoStorageManager.swift
│       └── MotionEngine.swift
├── Resources/
│   ├── Info.plist
│   └── Assets.xcassets/
├── Tests/
└── Package.swift
```

## Permissions

The app requires:
- Camera access (recording)
- Microphone access (audio recording)
- Speech Recognition (on-device, used only for voice control)
- Voice control: with the trigger mode set to Voice, say "ready" to start and "ok" to stop recording
- Voice control on the review screen: say "replay" to play the clip again, and "ready" to return to recording and start automatically
- Photo library access (import/export)

## License

MIT
