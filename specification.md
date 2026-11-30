# Project Specification: Universal Sports & Motion Video Reviewer (iOS/iPadOS)

## 1. Project Overview
A high-performance, local-first video recording and review application designed for individual athletes and coaches across various sports (e.g., golf, tennis, baseball, fitness/weightlifting). The app prioritizes high-frame-rate (HFR) capture, frame-by-frame scrubbing, precise visual annotation tools, dual-video comparison with horizontal flipping, and seamless large-screen adaptation (iPad, tablets, and external monitors).

---

## 2. Core Target Audience & Use Cases
- **Solo Athletes & Self-Coached Players:** Golfers, tennis players, and fitness enthusiasts who record their own sessions to analyze form, compare with professional reference videos, and track progress.
- **Local Coaches:** Trainers working with students on-site who need instant, lag-free playback, drawing tools, and side-by-side comparisons on an iPad or external display without relying on heavy cloud workflows.

---

## 3. Core Features & Requirements

### A. High-Frame-Rate (HFR) Capture
- **Frame Rate Support:** Capture video at 60 FPS, 120 FPS, or 240 FPS (device hardware dependent) via `AVFoundation`.
- **Quick Record & Auto-Trim:** Fast capture startup, countdown timers, and optional auto-trimming based on motion detection or manual triggers.

### B. Precision Frame-by-Frame Scrubber
- **Smooth Scrubbing:** Frame-accurate timeline control to pinpoint exact moments (e.g., impact point in golf/tennis, peak of a lift).
- **Variable Speed Playback:** Slow-motion (0.1x to 1.0x) and frame-stepping buttons (+1 frame, -1 frame).

### C. Annotation & Measurement Tools
- **Drawing Tools:** Freehand lines, straight lines, circles, and bounding boxes.
- **Angle Measurement:** 3-point angle tool to measure joint angles (e.g., knee bend, elbow angle, spine tilt).
- **Apple Pencil Support:** High-precision drawing and erasing optimized for iPadOS.

### D. Dual-Video Comparison & Mirroring (Key Differentiator)
- **Side-by-Side / Split-Screen Layout:** Compare user video directly against a reference video (e.g., a professional athlete).
- **Synchronized Scrubbing:** Lock timelines so both videos scrub and play simultaneously.
- **Horizontal Flip / Mirroring:** Instantly flip videos horizontally. Essential for left-handed users comparing against right-handed reference footage, or matching stances.

### E. Multi-Platform & Large-Screen Layout (iPad & Tablets)
- **Adaptive UI:** Fully responsive layouts built with Swift/SwiftUI using Size Classes and Split View Controller.
- **Optimized Tablet Layout:** Expanded view for dual-video comparison, larger annotation toolbars, and file management sidebar.
- **External Display / AirPlay Support:** Output the review screen to an external TV or monitor in training facilities.

---

## 4. Tech Stack (iOS / iPadOS)
- **Language & UI:** Swift, SwiftUI / UIKit (hybrid for fine-grained AVKit/AVFoundation control).
- **Capture & Playback:** `AVFoundation`, `AVPlayer`, `AVAssetWriter`.
- **Graphics & Rendering:** `CoreGraphics`, `Metal` (if custom shader-based filters or heavy drawing rendering is needed).
- **Storage:** Local file system (`FileManager`) organized by sport/session tags. No mandatory cloud backend required for MVP.

---

## 5. Development Roadmap (MVP to V1)
- **Phase 1: Core Camera & Local Storage**
  - Implement HFR recording with AVFoundation and local gallery saving.
- **Phase 2: Playback & Frame Scrubber**
  - Build custom AVPlayer wrapper with frame-accurate stepping and slow-motion.
- **Phase 3: Annotation & Measurement**
  - Add basic drawing (lines, circles) and angle calculation tools.
- **Phase 4: Dual Video & Mirroring**
  - Implement side-by-side comparison, timeline sync, and horizontal flip (mirror).
- **Phase 5: iPad / Large Screen Optimization**
  - Adapt layouts for iPadOS, Apple Pencil support, and responsive multi-window UI.
