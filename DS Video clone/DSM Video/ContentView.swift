//
//  ContentView.swift
//  DS Video clone
//
//  Created by Ryan on 1/7/26.
//

import SwiftUI
import os.log
#if canImport(UIKit)
import UIKit  // UIAccessibility.isReduceMotionEnabled
#endif

// Debug logger — filter by subsystem "com.dsm.launch" or "com.dsm.orientation" in Console.app
private let launchLog = Logger(subsystem: "com.dsm.launch", category: "animation")
private let orientLog = Logger(subsystem: "com.dsm.orientation", category: "lock")

// MARK: - Root

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    // launchVisible controls whether the launch overlay is in the view tree.
    // App content is always inserted so .task{} fires immediately and the
    // cache loads during the animation — content is ready when the overlay fades out.
    @State private var launchVisible = true

    // Freeze the layout after first computed value so orientation changes from the
    // video player (landscape lock/unlock) don't recreate MainView and re-trigger load().
    @State private var frozenLayout: MainView.Layout?

    private var resolvedLayout: MainView.Layout {
        if let frozen = frozenLayout { return frozen }
        return (horizontalSizeClass ?? .regular) == .regular ? .split : .tabs
    }

    var body: some View {
        ZStack {
            // App content — always in tree so .task{} fires immediately and
            // the cache is loaded before the animation completes.
            // The launch overlay sits on top and covers it until fade-out.
            #if os(tvOS)
            TVMainView()
            #else
            if appState.sessionToken == nil {
                // One screen for everyone. The returning-user branch used to route around a
                // four-screen wizard to reach its final step; with the wizard gone there is
                // nothing to route around — ServerSetupView prefills the saved address and
                // credentials and skips the network scan when it recognises the user.
                ServerSetupView()
            } else if appState.needsProfilePicker {
                // FR-260: after sign-in, on "Switch profile", or when the remembered profile
                // is gone. Home is not built behind it, so nothing from another profile shows.
                ProfilePickerView()
            } else {
                MainView(layout: resolvedLayout)
                    .onAppear {
                        if frozenLayout == nil {
                            frozenLayout = resolvedLayout
                        }
                    }
            }
            #endif

            // Launch overlay — kept in tree until fade-out completes so the
            // animation Task owns its @State for its full lifetime.
            if launchVisible {
                LaunchAnimationView {
                    // Fade out overlay to reveal already-loaded app content
                    withAnimation(.easeIn(duration: 0.18)) {
                        launchVisible = false
                    }
                }
                .ignoresSafeArea()
            }
        }
        // FR-152: "Found N libraries, M videos", once per server, after the first sync that
        // finds something. On the root so it appears over whatever screen sign-in landed on;
        // not focusable and it never blocks input, so it cannot slow sign-in or move focus.
        .overlay(alignment: .bottom) {
            TransientNoticeBanner(message: Bindable(appState).firstConnectionNotice)
                #if os(tvOS)
                .padding(.bottom, .dsSpaceTitleSafe)
                #else
                .padding(.horizontal, .dsSpaceXXL)
                .padding(.bottom, .dsSpaceGiant)
                #endif
        }
        // FR-206: the server said the active profile no longer exists. A fresh list drops it
        // and brings the picker back (refreshProfiles).
        .onReceive(NotificationCenter.default.publisher(for: .activeProfileRejected)) { _ in
            Task { @MainActor in await appState.refreshProfiles() }
        }
        .onChange(of: appState.sessionToken) { _, newToken in
            if newToken == nil {
                frozenLayout = nil
            }
        }
        #if DEBUG
        .dsShotScreen()  // -DSShotScreen <name>: design-evidence screenshots (DSShotScreen.swift)
        // -UITestProfileScreen picker|pin|editor: the profile screens on fixture data, no NAS
        // (ProfileScreenPreview; the same hook TVMainView honours on tvOS). TASK-1066 evidence.
        .overlay {
            if let screen = ProfileScreenPreview.requested {
                ProfileScreenPreviewHost(screen: screen)
            }
        }
        #endif
        .tint(Color.dsAccentText)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Launch Animation

private struct LaunchAnimationView: View {
    let onComplete: () -> Void

    // Ring animation state
    @State private var ring1Rotation: Double = 0
    @State private var ring2Rotation: Double = 0
    @State private var ring3Rotation: Double = 0

    // Sequence state
    @State private var ring1Aligned = false
    @State private var ring2Aligned = false
    @State private var ring3Aligned = false
    @State private var laserVisible = false
    @State private var flashIntensity: Double = 0

    // Each ring gap size (degrees)
    private let gapDegrees: Double = 14

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.dsBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    Spacer()

                    ZStack {
                        // Outer ring (ring 3) — spins clockwise
                        RingArc(gapDegrees: gapDegrees, radius: 96, lineWidth: 4)
                            .foregroundStyle(Color.white.opacity(0.5))
                            .rotationEffect(.degrees(ring3Rotation))

                        // Middle ring (ring 2) — spins counter-clockwise
                        RingArc(gapDegrees: gapDegrees, radius: 72, lineWidth: 4)
                            .foregroundStyle(Color.white.opacity(0.7))
                            .rotationEffect(.degrees(ring2Rotation))

                        // Inner ring (ring 1) — spins clockwise
                        RingArc(gapDegrees: gapDegrees, radius: 50, lineWidth: 4)
                            .foregroundStyle(Color.white.opacity(0.9))
                            .rotationEffect(.degrees(ring1Rotation))

                        ZStack {
                            Circle()
                                .fill(Color.dsTextPrimary)
                                .frame(width: 64, height: 64)
                            Image(systemName: "play.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(Color.dsBackground)
                                .offset(x: 2)
                        }
                    }
                    .frame(width: 220, height: 220)

                    Spacer()
                }
                .frame(maxWidth: .infinity)

                // Laser beam: fires right from center once rings align
                if laserVisible {
                    LaserView(screenWidth: geo.size.width, screenHeight: geo.size.height)
                }

                // White flash overlay
                Color.white
                    .opacity(flashIntensity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        // .task is used instead of onAppear + Task{} because SwiftUI ties .task
        // lifetime to the view — it cancels automatically if the view is removed,
        // preventing state mutations on a deallocated view node.
        .task {
            launchLog.info("LaunchAnimationView appeared — starting sequence")
            await runSequence()
        }
        .accessibilityHidden(true)
    }

    /// Animation sequence using structured concurrency so sleep intervals are
    /// relative to the *previous step finishing*, not wall-clock launch time.
    /// DispatchQueue.asyncAfter was unreliable — when the main thread was busy
    /// at launch (keychain reads, URL init, etc.) all deadlines fired at once,
    /// compressing or skipping the entire sequence.
    @MainActor
    private func runSequence() async {
        // Reduce Motion: skip the whole sequence.
        //
        // The full run is ~2.4s of counter-rotating rings, a laser, and a FULL-SCREEN
        // WHITE FLASH, on every cold launch, with no way to skip. For a vestibular- or
        // photosensitive user that is a hostile way to open an app. .accessibilityHidden
        // hides it from VoiceOver but does nothing here. Hand off immediately instead —
        // the app content is already in the view tree behind the overlay, so there is
        // nothing to wait for.
        if UIAccessibility.isReduceMotionEnabled {
            launchLog.info("Reduce Motion enabled — skipping launch animation")
            onComplete()
            return
        }
        launchLog.info("Phase 1: rings spinning")
        withAnimation(.linear(duration: 1.2)) {
            ring1Rotation = 360 * 2.5    // inner: clockwise fast
            ring2Rotation = -(360 * 1.8) // middle: counter-clockwise
            ring3Rotation = 360 * 1.3    // outer: clockwise slow
        }

        try? await Task.sleep(for: .milliseconds(1250))
        launchLog.info("Phase 2: snapping ring 1 (inner)")
        withAnimation(.easeOut(duration: 0.18)) {
            ring1Rotation = snapToGapAngle(current: ring1Rotation, target: 0)
            ring1Aligned = true
        }

        try? await Task.sleep(for: .milliseconds(230))
        launchLog.info("Phase 3: snapping ring 2 (middle)")
        withAnimation(.easeOut(duration: 0.15)) {
            ring2Rotation = snapToGapAngle(current: ring2Rotation, target: 0)
            ring2Aligned = true
        }

        try? await Task.sleep(for: .milliseconds(170))
        launchLog.info("Phase 4: snapping ring 3 (outer)")
        withAnimation(.easeOut(duration: 0.15)) {
            ring3Rotation = snapToGapAngle(current: ring3Rotation, target: 0)
            ring3Aligned = true
        }

        try? await Task.sleep(for: .milliseconds(200))
        launchLog.info("Phase 5: laser firing")
        laserVisible = true

        try? await Task.sleep(for: .milliseconds(200))
        launchLog.info("Phase 6: white flash")
        withAnimation(.easeIn(duration: 0.08)) {
            flashIntensity = 1.0
        }

        // Fade flash back out before handing off — prevents white linger over app content
        withAnimation(.easeOut(duration: 0.15)) {
            flashIntensity = 0
        }
        try? await Task.sleep(for: .milliseconds(160))
        launchLog.info("Phase 7: sequence complete — handing off to app")
        onComplete()
    }

    /// Returns a rotation angle that puts the gap at `target` degrees,
    /// preserving full rotations already done so the animation feels continuous.
    private func snapToGapAngle(current: Double, target: Double) -> Double {
        let fullRotations = (current / 360).rounded(.towardZero) * 360
        let currentMod = current.truncatingRemainder(dividingBy: 360)
        var diff = target - currentMod
        if diff > 180  { diff -= 360 }
        if diff < -180 { diff += 360 }
        return fullRotations + currentMod + diff
    }
}

// MARK: - Ring Arc Shape

/// A circle with a gap. The gap is centered at 3 o'clock (the right side) at rest,
/// which is SwiftUI's native 0° for Circle().trim. Rotating the view by N degrees
/// moves the gap N degrees clockwise from the right — so a rotation of 0 = gap right,
/// which is exactly where the laser beam travels.
private struct RingArc: View {
    let gapDegrees: Double
    let radius: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        // SwiftUI Circle().trim: 0.0 = 3 o'clock, goes clockwise.
        // We want the gap centered at 3 o'clock, so the arc runs from
        // just past 3 o'clock (clockwise) all the way around back to just before 3 o'clock.
        let halfGapFraction = (gapDegrees / 2) / 360.0
        Circle()
            .trim(from: halfGapFraction, to: 1.0 - halfGapFraction)
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .frame(width: radius * 2, height: radius * 2)
    }
}

// MARK: - Laser View

private struct LaserView: View {
    let screenWidth: CGFloat
    let screenHeight: CGFloat

    @State private var beamWidth: CGFloat = 0
    @State private var impactVisible = false

    var body: some View {
        ZStack {
            // Laser beam — grows from center to right edge
            HStack(spacing: 0) {
                Spacer()
                    .frame(width: screenWidth / 2)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color.dsTextPrimary.opacity(0.9), Color.dsTextPrimary.opacity(0.2)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: beamWidth, height: 3)
            }
            .frame(maxHeight: .infinity)

            // Impact flash at right edge
            if impactVisible {
                HStack {
                    Spacer()
                    RoundedRectangle(cornerRadius: 4)  // literal: 4pt impact-flash sliver, decorative
                        .fill(Color.white)
                        .frame(width: 12, height: 40)
                        .blur(radius: 4)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.14)) {
                beamWidth = screenWidth / 2
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.easeIn(duration: 0.06)) {
                    impactVisible = true
                }
            }
        }
    }
}

#Preview {
    RootView()
        .environment(AppState())
}
