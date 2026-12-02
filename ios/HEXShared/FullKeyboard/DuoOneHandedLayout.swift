import CoreGraphics
import Foundation

/// Which unfolded iPhone Duo orientation owns a saved one-handed layout.
nonisolated enum DuoUnfoldedProfile: String, CaseIterable, Sendable {
    /// Duo unfolded and held upright (inner screen wider than tall, ~951 × 669 pt, keyboard ~801 pt wide).
    case wide
    /// Duo unfolded and turned (inner screen taller than wide, ~669 × 951 pt, keyboard ~655 pt wide).
    case tall

    init?(posture: KeyboardPosture) {
        switch posture {
        case .unfoldedWide: self = .wide
        case .unfoldedTall: self = .tall
        case .phone, .cover: return nil
        }
    }

    var gridUnit: CGFloat { self == .wide ? 9 : 5 }
}

/// Which hand the unfolded Duo one-handed keyboard sits toward.
nonisolated enum DuoHand: String, CaseIterable, Codable, Sendable {
    case right
    case left

    var opposite: Self { self == .right ? .left : .right }
}

/// Five canvas height steps around Hex's measured unfolded Duo height.
nonisolated enum DuoCanvasHeight: Int, CaseIterable, Codable, Sendable {
    case shortest = 0
    case shorter = 1
    case standard = 2
    case taller = 3
    case tallest = 4

    var title: String {
        switch self {
        case .shortest: "Shortest"
        case .shorter: "Shorter"
        case .standard: "Standard"
        case .taller: "Taller"
        case .tallest: "Tallest"
        }
    }

    func stepped(by delta: Int) -> Self {
        Self(rawValue: min(4, max(0, rawValue + delta))) ?? .standard
    }

    /// Height offset in points relative to Hex's standard unfolded Duo height,
    /// quantized to each posture's dot-grid interval (9 pt wide, 5 pt tall).
    func heightDelta(for profile: DuoUnfoldedProfile) -> CGFloat {
        switch (profile, self) {
        case (.wide, .shortest): -36
        case (.wide, .shorter): -18
        case (.wide, .standard): 0
        case (.wide, .taller): 27
        case (.wide, .tallest): 54
        case (.tall, .shortest): -35
        case (.tall, .shorter): -20
        case (.tall, .standard): 0
        case (.tall, .taller): 30
        case (.tall, .tallest): 60
        }
    }
}

/// Saved one-handed keyboard rectangle and canvas height for one unfolded Duo posture + hand.
/// Persisted as one JSON value (`settings.duoOneHandedLayout`) in the shared App Group.
nonisolated struct DuoOneHandedPreferences: Codable, Equatable, Sendable {
    static let defaultWidth: Double = 420
    static let minimumWidth: Double = 260
    static let minimumHeight: Double = 200

    var width: Double = Self.defaultWidth
    var height: Double = 320
    var horizontalPosition: Double = 1
    var verticalPosition: Double = 1
    var usesDefaultPlacement = true
    var fillsAvailableHeight = true
    var fillsAvailableWidth = false
    var snapToGrid = true
    var canvasHeight: DuoCanvasHeight = .standard

    private static let storageKey = "settings.duoOneHandedLayout"

    private struct Storage: Codable {
        var activeHand: [String: DuoHand] = [:]
        var layouts: [String: DuoOneHandedPreferences] = [:]
        var snapToGrid: Bool = true
    }

    private static func slotKey(_ profile: DuoUnfoldedProfile, _ hand: DuoHand) -> String {
        "\(profile.rawValue).\(hand.rawValue)"
    }

    private static func loadStorage(from defaults: UserDefaults?) -> Storage {
        guard let data = defaults?.data(forKey: storageKey),
              let storage = try? JSONDecoder().decode(Storage.self, from: data)
        else { return Storage() }
        return storage
    }

    private static func saveStorage(_ storage: Storage, to defaults: UserDefaults?) {
        guard let defaults, let data = try? JSONEncoder().encode(storage) else { return }
        defaults.set(data, forKey: storageKey)
    }

    private func sanitized(snapToGrid: Bool) -> Self {
        Self(
            width: width.isFinite && width > 0 ? width : Self.defaultWidth,
            height: height.isFinite && height > 0 ? height : 320,
            horizontalPosition: horizontalPosition.isFinite ? min(1, max(0, horizontalPosition)) : 1,
            verticalPosition: verticalPosition.isFinite ? min(1, max(0, verticalPosition)) : 1,
            usesDefaultPlacement: usesDefaultPlacement,
            fillsAvailableHeight: fillsAvailableHeight,
            fillsAvailableWidth: fillsAvailableWidth,
            snapToGrid: snapToGrid,
            canvasHeight: canvasHeight
        )
    }

    static func defaultLayout(hand: DuoHand = .right) -> Self {
        Self(
            width: Self.defaultWidth,
            height: 320,
            horizontalPosition: hand == .right ? 1 : 0,
            verticalPosition: 1,
            usesDefaultPlacement: true,
            fillsAvailableHeight: true,
            fillsAvailableWidth: false,
            snapToGrid: true,
            canvasHeight: .standard
        )
    }

    static func load(
        from defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup),
        profile: DuoUnfoldedProfile,
        hand: DuoHand
    ) -> Self {
        var storage = loadStorage(from: defaults)
        let key = slotKey(profile, hand)
        if let saved = storage.layouts[key] {
            return saved.sanitized(snapToGrid: storage.snapToGrid)
        }
        // Seed left hand once by mirroring the saved right-hand fit when available.
        var initial: Self
        if hand == .left, let right = storage.layouts[slotKey(profile, .right)] {
            initial = right.sanitized(snapToGrid: storage.snapToGrid)
            initial.horizontalPosition = 1 - initial.horizontalPosition
        } else {
            initial = defaultLayout(hand: hand)
            initial.snapToGrid = storage.snapToGrid
        }
        storage.layouts[key] = initial
        saveStorage(storage, to: defaults)
        return initial
    }

    func save(
        to defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup),
        profile: DuoUnfoldedProfile,
        hand: DuoHand
    ) {
        var storage = Self.loadStorage(from: defaults)
        storage.snapToGrid = snapToGrid
        storage.layouts[Self.slotKey(profile, hand)] = sanitized(snapToGrid: snapToGrid)
        Self.saveStorage(storage, to: defaults)
    }

    static func savedHand(
        for profile: DuoUnfoldedProfile,
        defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)
    ) -> DuoHand {
        loadStorage(from: defaults).activeHand[profile.rawValue] ?? .right
    }

    static func saveHand(
        _ hand: DuoHand,
        for profile: DuoUnfoldedProfile,
        defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)
    ) {
        var storage = loadStorage(from: defaults)
        storage.activeHand[profile.rawValue] = hand
        saveStorage(storage, to: defaults)
    }

    /// Resets every saved unfolded Duo one-handed fit back to defaults.
    static func resetAll(in defaults: UserDefaults? = UserDefaults(suiteName: KeyboardBridge.appGroup)) {
        defaults?.removeObject(forKey: storageKey)
    }

    func activeWidth(available: Double) -> Double {
        if fillsAvailableWidth { return max(0, available) }
        let fitted = clampedWidth(width, available: available)
        guard usesDefaultPlacement else { return fitted }
        if available >= 700 {
            return min(fitted, max(Self.minimumWidth, available / 2 - 12))
        }
        return min(fitted, max(Self.minimumWidth, available - 64))
    }

    func clampedWidth(_ proposed: Double, available: Double) -> Double {
        let maximum = max(0, available)
        let minimum = min(Self.minimumWidth, maximum)
        let finiteWidth = proposed.isFinite ? proposed : Self.defaultWidth
        return min(maximum, max(minimum, finiteWidth))
    }

    func frame(available: CGSize, hand: DuoHand) -> CGRect {
        guard available.width > 0, available.height > 0 else { return .zero }
        let w = activeWidth(available: Double(available.width))
        let finiteHeight = height.isFinite ? height : Double(available.height)
        let h = fillsAvailableHeight
            ? Double(available.height)
            : min(Double(available.height), max(min(Self.minimumHeight, Double(available.height)), finiteHeight))
        if usesDefaultPlacement {
            let edgeMargin = 6.0
            let maxX = max(0, Double(available.width) - w)
            let x = hand == .left ? min(edgeMargin, maxX) : max(0, maxX - edgeMargin)
            return CGRect(x: x, y: 0, width: w, height: Double(available.height))
        }
        let horizontal = horizontalPosition.isFinite ? min(1, max(0, horizontalPosition)) : (hand == .right ? 1 : 0)
        let vertical = verticalPosition.isFinite ? min(1, max(0, verticalPosition)) : 1
        return CGRect(
            x: max(0, Double(available.width) - w) * horizontal,
            y: max(0, Double(available.height) - h) * vertical,
            width: w,
            height: h
        )
    }

    mutating func setFrame(_ frame: CGRect, available: CGSize) {
        guard frame.minX.isFinite, frame.minY.isFinite,
              frame.width.isFinite, frame.height.isFinite,
              available.width.isFinite, available.height.isFinite,
              frame.width > 0, frame.height > 0,
              available.width > 0, available.height > 0
        else { return }
        usesDefaultPlacement = false
        fillsAvailableHeight = abs(frame.height - available.height) < 0.5
        fillsAvailableWidth = abs(frame.width - available.width) < 0.5
        width = Double(min(available.width, frame.width))
        height = Double(min(available.height, frame.height))
        let horizontalRoom = available.width - frame.width
        let verticalRoom = available.height - frame.height
        horizontalPosition = horizontalRoom > 0 ? min(1, max(0, Double(frame.minX / horizontalRoom))) : 1
        verticalPosition = verticalRoom > 0 ? min(1, max(0, Double(frame.minY / verticalRoom))) : 0
    }
}

nonisolated enum DuoLayoutCorner: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

nonisolated enum DuoLayoutEdge: String, CaseIterable, Sendable {
    case left, right, top, bottom
}

/// Pure resize/move math for the one-handed layout editor.
nonisolated enum DuoLayoutGeometry {
    static func resize(_ start: CGRect, corner: DuoLayoutCorner, translation: CGPoint, available: CGSize) -> CGRect {
        guard available.width.isFinite, available.height.isFinite,
              available.width > 0, available.height > 0,
              translation.x.isFinite, translation.y.isFinite
        else { return start }
        let minWidth = min(CGFloat(DuoOneHandedPreferences.minimumWidth), available.width)
        let minHeight = min(CGFloat(DuoOneHandedPreferences.minimumHeight), available.height)
        var left = max(0, min(available.width, start.minX))
        var right = max(left, min(available.width, start.maxX))
        var top = max(0, min(available.height, start.minY))
        var bottom = max(top, min(available.height, start.maxY))
        if corner == .topLeft || corner == .bottomLeft {
            left = min(max(0, right - minWidth), max(0, left + translation.x))
        } else {
            right = max(min(available.width, left + minWidth), min(available.width, right + translation.x))
        }
        if corner == .topLeft || corner == .topRight {
            top = min(max(0, bottom - minHeight), max(0, top + translation.y))
        } else {
            bottom = max(min(available.height, top + minHeight), min(available.height, bottom + translation.y))
        }
        return CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    static func resize(_ start: CGRect, edge: DuoLayoutEdge, translation: CGPoint, available: CGSize) -> CGRect {
        let corner: DuoLayoutCorner = edge == .left || edge == .top ? .topLeft : .bottomRight
        let delta = CGPoint(
            x: edge == .left || edge == .right ? translation.x : 0,
            y: edge == .top || edge == .bottom ? translation.y : 0
        )
        return resize(start, corner: corner, translation: delta, available: available)
    }

    static func move(_ start: CGRect, translation: CGPoint, available: CGSize) -> CGRect {
        guard available.width.isFinite, available.height.isFinite,
              translation.x.isFinite, translation.y.isFinite
        else { return start }
        let w = max(0, min(available.width, start.width))
        let h = max(0, min(available.height, start.height))
        return CGRect(
            x: min(max(0, start.minX + translation.x), max(0, available.width - w)),
            y: min(max(0, start.minY + translation.y), max(0, available.height - h)),
            width: w,
            height: h
        )
    }
}

/// Dot lattice and optional grid snapping for the Duo layout editor.
nonisolated struct DuoDotGrid: Sendable {
    let size: CGSize
    let xLines: [CGFloat]
    let yLines: [CGFloat]

    init(size: CGSize, unit: CGFloat = 12) {
        self.size = size
        let step = max(5, unit.isFinite ? unit : 12)
        func axis(_ length: CGFloat) -> [CGFloat] {
            guard length.isFinite, length > 0 else { return [0] }
            let intervals = max(1, min(200, Int((length / step).rounded())))
            let spacing = length / CGFloat(intervals)
            return (0...intervals).map { $0 == intervals ? length : CGFloat($0) * spacing }
        }
        xLines = axis(size.width)
        yLines = axis(size.height)
    }

    var points: [CGPoint] {
        yLines.dropFirst().dropLast().flatMap { y in
            xLines.dropFirst().dropLast().map { CGPoint(x: $0, y: y) }
        }
    }

    func aligned(_ frame: CGRect) -> CGRect {
        func pair(_ lines: [CGFloat], _ lower: CGFloat, _ upper: CGFloat, _ minimum: CGFloat) -> (CGFloat, CGFloat) {
            var best = (lines.first ?? 0, lines.last ?? 0)
            var cost = CGFloat.infinity
            for left in lines {
                for right in lines where right - left >= minimum - 0.0001 {
                    let score = pow(left - lower, 2) + pow(right - upper, 2)
                    if score < cost {
                        cost = score
                        best = (left, right)
                    }
                }
            }
            return best
        }
        let x = pair(xLines, frame.minX, frame.maxX, min(CGFloat(DuoOneHandedPreferences.minimumWidth), size.width))
        let y = pair(yLines, frame.minY, frame.maxY, min(CGFloat(DuoOneHandedPreferences.minimumHeight), size.height))
        return CGRect(x: x.0, y: y.0, width: x.1 - x.0, height: y.1 - y.0)
    }

    private func nearest(_ value: CGFloat, lines: [CGFloat], lower: CGFloat, upper: CGFloat) -> CGFloat {
        lines.filter { $0 >= lower - 0.0001 && $0 <= upper + 0.0001 }
            .min { abs($0 - value) < abs($1 - value) } ?? min(upper, max(lower, value))
    }

    func resized(_ frame: CGRect, corner: DuoLayoutCorner) -> CGRect {
        var left = frame.minX
        var right = frame.maxX
        var top = frame.minY
        var bottom = frame.maxY
        let minimumWidth = min(CGFloat(DuoOneHandedPreferences.minimumWidth), size.width)
        let minimumHeight = min(CGFloat(DuoOneHandedPreferences.minimumHeight), size.height)
        if corner == .topLeft || corner == .bottomLeft {
            left = nearest(left, lines: xLines, lower: 0, upper: right - minimumWidth)
        } else {
            right = nearest(right, lines: xLines, lower: left + minimumWidth, upper: size.width)
        }
        if corner == .topLeft || corner == .topRight {
            top = nearest(top, lines: yLines, lower: 0, upper: bottom - minimumHeight)
        } else {
            bottom = nearest(bottom, lines: yLines, lower: top + minimumHeight, upper: size.height)
        }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    func resized(_ frame: CGRect, edge: DuoLayoutEdge) -> CGRect {
        let result = resized(frame, corner: edge == .left || edge == .top ? .topLeft : .bottomRight)
        if edge == .left || edge == .right {
            return CGRect(x: result.minX, y: frame.minY, width: result.width, height: frame.height)
        }
        return CGRect(x: frame.minX, y: result.minY, width: frame.width, height: result.height)
    }

    func moved(_ frame: CGRect) -> CGRect {
        let maxX = max(0, size.width - frame.width)
        let maxY = max(0, size.height - frame.height)
        let x = nearest(frame.minX, lines: xLines, lower: 0, upper: maxX)
        let y = nearest(frame.minY, lines: yLines, lower: 0, upper: maxY)
        return CGRect(x: x, y: y, width: frame.width, height: frame.height)
    }
}

extension KeyboardMetrics {
    /// Base metrics for the unfolded Duo one-handed keyboard, keeping Hex's standard 44 pt Duo
    /// strip (36 pt Hex key and recording controls) with compact side margins.
    static let duoOneHanded = KeyboardMetrics(
        side: 4, gap: 6, rowGap: 10, keyHeight: 42,
        stripTop: 0, stripHeight: insetStripHeight, stripBottom: 0,
        keysTop: 0, keysBottom: 5, cornerRadius: keyCornerRadius
    )

    /// Scales keycaps and row gaps both down and up to fill the user's custom Duo one-handed
    /// rectangle height while keeping the suggestion strip crisp at the top.
    func scaledForDuoOneHanded(toHeight height: CGFloat) -> KeyboardMetrics {
        guard height.isFinite, height > 0 else { return self }
        let keysRoom = height - stripArea - keysTop - keysBottom + bottomRowTrim
        guard keysRoom >= 100 else { return self }
        let hasNumbers = numberRowHeight > 0
        let gapCount: CGFloat = hasNumbers ? 4 : 3
        let nextRowGap = min(12, max(5, keysRoom * 10 / 210))
        let rowUnits: CGFloat = hasNumbers ? (4 + Self.numberRowPitchRatio) : 4
        let nextKeyHeight = max(24, (keysRoom - gapCount * nextRowGap) / rowUnits)
        let nextNumberHeight = hasNumbers ? max(20, Self.numberRowPitchRatio * nextKeyHeight) : 0
        var scaled = KeyboardMetrics(
            side: side, gap: gap, rowGap: nextRowGap, keyHeight: nextKeyHeight,
            stripTop: stripTop, stripHeight: stripHeight, stripBottom: stripBottom,
            keysTop: keysTop, keysBottom: keysBottom, cornerRadius: cornerRadius,
            bottomRowTrim: bottomRowTrim, bottomRowReturnColumn: bottomRowReturnColumn,
            bottomRowLeadColumn: bottomRowLeadColumn,
            modifierLetterRatio: modifierLetterRatio, pad: pad, accentCellWidth: accentCellWidth,
            numberRowHeight: nextNumberHeight
        )
        scaled.appleBar = appleBar
        return scaled
    }
}
