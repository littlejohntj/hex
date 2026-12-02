import CoreGraphics
import Foundation
import XCTest
@testable import HEX

@MainActor
final class DuoOneHandedLayoutTests: XCTestCase {
    private func makeDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "anomaly.hex.tests.duo-one-handed.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testUnfoldedProfileMapsOnlyUnfoldedDuoPostures() {
        XCTAssertNil(DuoUnfoldedProfile(posture: .phone))
        XCTAssertNil(DuoUnfoldedProfile(posture: .cover))
        XCTAssertEqual(DuoUnfoldedProfile(posture: .unfoldedWide), .wide)
        XCTAssertEqual(DuoUnfoldedProfile(posture: .unfoldedTall), .tall)
    }

    func testCanvasHeightSteppingAndDeltasStayBounded() {
        XCTAssertEqual(DuoCanvasHeight.shortest.stepped(by: -1), .shortest)
        XCTAssertEqual(DuoCanvasHeight.tallest.stepped(by: 1), .tallest)
        XCTAssertEqual(DuoCanvasHeight.standard.stepped(by: 1), .taller)
        XCTAssertEqual(DuoCanvasHeight.standard.stepped(by: -1), .shorter)

        for profile in DuoUnfoldedProfile.allCases {
            let deltas = DuoCanvasHeight.allCases.map { $0.heightDelta(for: profile) }
            XCTAssertEqual(deltas, deltas.sorted(), "height steps must be monotonically increasing")
            XCTAssertEqual(DuoCanvasHeight.standard.heightDelta(for: profile), 0)
        }
    }

    func testDefaultPlacementAndLeftHandMirroring() {
        let defaults = makeDefaults()
        let availableWide = CGSize(width: 801, height: 243)
        let right = DuoOneHandedPreferences.load(from: defaults, profile: .wide, hand: .right)
        XCTAssertTrue(right.snapToGrid, "Snap to grid defaults to on")
        XCTAssertTrue(right.usesDefaultPlacement)

        let rightFrame = right.frame(available: availableWide, hand: .right)
        XCTAssertGreaterThan(rightFrame.minX, availableWide.width / 2 - 20)
        XCTAssertLessThanOrEqual(rightFrame.maxX, availableWide.width)
        XCTAssertEqual(rightFrame.height, availableWide.height, accuracy: 0.5)

        // Customize right-hand placement, then verify left hand mirrors horizontalPosition on first seed.
        var customRight = right
        customRight.setFrame(CGRect(x: 420, y: 20, width: 340, height: 210), available: availableWide)
        customRight.canvasHeight = .taller
        customRight.save(to: defaults, profile: .wide, hand: .right)

        let left = DuoOneHandedPreferences.load(from: defaults, profile: .wide, hand: .left)
        XCTAssertEqual(left.width, 340, accuracy: 0.5)
        XCTAssertEqual(left.height, 210, accuracy: 0.5)
        XCTAssertEqual(left.canvasHeight, .taller)
        XCTAssertEqual(left.horizontalPosition, 1 - customRight.horizontalPosition, accuracy: 0.001)
    }

    func testSetFrameRejectsNonFiniteAndZeroBounds() {
        var prefs = DuoOneHandedPreferences.defaultLayout(hand: .right)
        let before = prefs
        prefs.setFrame(.zero, available: CGSize(width: 801, height: 243))
        XCTAssertEqual(prefs, before)
        prefs.setFrame(CGRect(x: CGFloat.nan, y: 0, width: 350, height: 220), available: CGSize(width: 801, height: 243))
        XCTAssertEqual(prefs, before)
        prefs.setFrame(CGRect(x: 100, y: 0, width: 350, height: 220), available: .zero)
        XCTAssertEqual(prefs, before)
    }

    func testResetAllClearsSavedFitsAndHandSelection() {
        let defaults = makeDefaults()
        var custom = DuoOneHandedPreferences.load(from: defaults, profile: .tall, hand: .right)
        custom.setFrame(CGRect(x: 100, y: 10, width: 320, height: 220), available: CGSize(width: 655, height: 274))
        custom.snapToGrid = false
        custom.save(to: defaults, profile: .tall, hand: .right)
        DuoOneHandedPreferences.saveHand(.left, for: .tall, defaults: defaults)

        DuoOneHandedPreferences.resetAll(in: defaults)

        XCTAssertEqual(DuoOneHandedPreferences.savedHand(for: .tall, defaults: defaults), .right)
        let reloaded = DuoOneHandedPreferences.load(from: defaults, profile: .tall, hand: .right)
        XCTAssertTrue(reloaded.usesDefaultPlacement)
        XCTAssertTrue(reloaded.snapToGrid)
    }

    func testGeometryResizeAndMoveStayWithinAvailableBounds() {
        let available = CGSize(width: 801, height: 270)
        let start = CGRect(x: 400, y: 20, width: 380, height: 240)

        for corner in DuoLayoutCorner.allCases {
            let huge = DuoLayoutGeometry.resize(start, corner: corner, translation: CGPoint(x: 2000, y: 2000), available: available)
            XCTAssertGreaterThanOrEqual(huge.minX, 0)
            XCTAssertGreaterThanOrEqual(huge.minY, 0)
            XCTAssertLessThanOrEqual(huge.maxX, available.width + 0.001)
            XCTAssertLessThanOrEqual(huge.maxY, available.height + 0.001)
            XCTAssertGreaterThanOrEqual(huge.width, CGFloat(DuoOneHandedPreferences.minimumWidth) - 0.001)
            XCTAssertGreaterThanOrEqual(huge.height, CGFloat(DuoOneHandedPreferences.minimumHeight) - 0.001)
        }

        for edge in DuoLayoutEdge.allCases {
            let shrunk = DuoLayoutGeometry.resize(start, edge: edge, translation: CGPoint(x: -2000, y: -2000), available: available)
            XCTAssertGreaterThanOrEqual(shrunk.minX, 0)
            XCTAssertGreaterThanOrEqual(shrunk.minY, 0)
            XCTAssertGreaterThanOrEqual(shrunk.width, CGFloat(DuoOneHandedPreferences.minimumWidth) - 0.001)
            XCTAssertGreaterThanOrEqual(shrunk.height, CGFloat(DuoOneHandedPreferences.minimumHeight) - 0.001)
        }

        let moved = DuoLayoutGeometry.move(start, translation: CGPoint(x: -5000, y: 5000), available: available)
        XCTAssertEqual(moved.minX, 0, accuracy: 0.001)
        XCTAssertEqual(moved.maxY, available.height, accuracy: 0.001)
        XCTAssertEqual(moved.size, start.size)

        // Non-finite translation returns start unchanged.
        XCTAssertEqual(
            DuoLayoutGeometry.resize(start, corner: .topLeft, translation: CGPoint(x: CGFloat.nan, y: 0), available: available),
            start
        )
    }

    func testDotGridSnapsToLatticeWithinBounds() {
        let available = CGSize(width: 801, height: 243)
        let grid = DuoDotGrid(size: available, unit: 9)
        let raw = CGRect(x: 412, y: 14, width: 353, height: 215)
        let snapped = grid.aligned(raw)
        XCTAssertGreaterThanOrEqual(snapped.minX, 0)
        XCTAssertLessThanOrEqual(snapped.maxX, available.width + 0.001)
        XCTAssertGreaterThanOrEqual(snapped.width, CGFloat(DuoOneHandedPreferences.minimumWidth) - 0.001)
        XCTAssertGreaterThanOrEqual(snapped.height, CGFloat(DuoOneHandedPreferences.minimumHeight) - 0.001)
    }

    func testKeyboardLayoutDuoOneHandedIsUnsplitFullStripAndContainmentSafe() {
        for posture in [KeyboardPosture.unfoldedWide, .unfoldedTall] {
            for size in [CGSize(width: 320, height: 210), CGSize(width: 400, height: 243), CGSize(width: 440, height: 310)] {
                for layer in [KeyboardLayer.letters, .numbers, .symbols] {
                    let layout = KeyboardLayout(
                        width: size.width,
                        layer: layer,
                        showsGlobe: true,
                        showsEmoji: true,
                        posture: posture,
                        duoOneHanded: true,
                        availableHeight: size.height
                    )
                    XCTAssertFalse(layout.isSplit, "One-handed Duo layout must never split")
                    XCTAssertTrue(layout.duoOneHanded)
                    XCTAssertEqual(layout.metrics.stripPillHeight, 36, accuracy: 0.01, "Recording controls and Hex key stay full size")
                    for key in layout.keys {
                        XCTAssertGreaterThanOrEqual(key.frame.minX, -0.5)
                        XCTAssertLessThanOrEqual(key.frame.maxX, size.width + 0.5)
                        XCTAssertGreaterThan(key.frame.width, 0)
                        XCTAssertGreaterThan(key.frame.height, 0)
                    }
                }
            }
        }

        // Numeric keypad on unfolded Duo in one-handed mode stays unsplit inside the custom width.
        let pad = KeyboardLayout(
            width: 380,
            layer: .numbers,
            field: .numberPad,
            showsGlobe: true,
            posture: .unfoldedWide,
            duoOneHanded: true,
            availableHeight: 243
        )
        XCTAssertFalse(pad.isSplit)
        for key in pad.keys {
            XCTAssertLessThanOrEqual(key.frame.maxX, 380.5)
        }
    }

    func testSettingsToggleAndLaunchArguments() {
        let defaults = makeDefaults()
        let settings = FullKeyboardSettings(defaults: defaults)
        XCTAssertFalse(settings.duoOneHandedLayout)
        XCTAssertFalse(FullKeyboardSettings(defaults: nil).duoOneHandedLayout)

        settings.applyLaunchArguments(["--duo-one-handed", "on"])
        XCTAssertTrue(settings.duoOneHandedLayout)

        settings.applyLaunchArguments(["--duo-one-handed", "off"])
        XCTAssertFalse(settings.duoOneHandedLayout)
    }
}
