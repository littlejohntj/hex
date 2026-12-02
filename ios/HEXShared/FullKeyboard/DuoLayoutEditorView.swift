import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Interactive drag/resize overlay for positioning and sizing Hex's one-handed Duo keyboard.
/// Consumes all touches while visible.
@MainActor
final class DuoLayoutEditorView: UIView, UIGestureRecognizerDelegate {
    var onFrameChanged: ((CGRect) -> Void)?
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    var onSnapChanged: ((Bool) -> Void)?
    var onHeightStep: ((Int) -> Void)?

    var gridUnit: CGFloat = 12 { didSet { if gridUnit != oldValue { setNeedsLayout() } } }
    var canvasHeight: DuoCanvasHeight = .standard { didSet { updateHeightControls() } }
    private(set) var snapToGrid = true
    var keyboardFrame = CGRect.zero { didSet { setNeedsLayout() } }

    private let gridLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let controlPanel = UIView()
    private let panelMaterial = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let controls = UIStackView()
    private let snapRow = UIControl()
    private let snapLabel = UILabel()
    private let snapSwitch = UISwitch()
    private let heightRow = UIView()
    private let heightLabel = UILabel()
    private let lowerHeight = UIButton(type: .system)
    private let raiseHeight = UIButton(type: .system)
    private var corners: [DuoLayoutCorner: DuoLayoutCornerHandle] = [:]
    private var edges: [DuoLayoutEdge: UIView] = [:]
    private var dragStart: CGRect?
    private var previousTranslation = CGPoint.zero
    private var continuousFrame = CGRect.zero
    private var cachedGridSize = CGSize.zero
    private var cachedGridUnit: CGFloat = 0
    private var cachedGrid: DuoDotGrid?
    private lazy var moveGesture = DuoLayoutDragGesture(target: self, action: #selector(moveChanged(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "duo.layout.editor"
        backgroundColor = UIColor.black.withAlphaComponent(0.14)
        tintColor = .systemBlue

        gridLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.55).cgColor
        gridLayer.strokeColor = UIColor.clear.cgColor
        layer.addSublayer(gridLayer)

        selectionLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.08).cgColor
        selectionLayer.strokeColor = UIColor.systemBlue.cgColor
        selectionLayer.lineWidth = 2
        layer.addSublayer(selectionLayer)

        // Invisible interior edge drag bands (56 pt inside the rectangle). Corners are added
        // afterward so they take hit priority where they overlap.
        for edge in DuoLayoutEdge.allCases {
            let handle = UIView()
            handle.isAccessibilityElement = true
            handle.accessibilityIdentifier = "duo.layout.edge.\(edge.rawValue)"
            handle.accessibilityLabel = "\(edge.rawValue) edge"
            handle.accessibilityHint = "Drag from inside this edge to resize."
            handle.addGestureRecognizer(DuoLayoutDragGesture(target: self, action: #selector(edgeChanged(_:))))
            edges[edge] = handle
            addSubview(handle)
        }
        for corner in DuoLayoutCorner.allCases {
            let handle = DuoLayoutCornerHandle()
            handle.accessibilityIdentifier = "duo.layout.\(corner.rawValue)"
            handle.accessibilityLabel = corner.rawValue
            handle.addGestureRecognizer(DuoLayoutDragGesture(target: self, action: #selector(cornerChanged(_:))))
            corners[corner] = handle
            addSubview(handle)
        }

        if #available(iOS 26.0, *) {
            panelMaterial.effect = UIGlassEffect(style: .regular)
        }
        panelMaterial.layer.cornerRadius = 26
        panelMaterial.clipsToBounds = true
        controlPanel.addSubview(panelMaterial)

        heightLabel.text = String(localized: "Height")
        heightLabel.font = .systemFont(ofSize: 15)
        heightLabel.textColor = .label
        heightRow.addSubview(heightLabel)

        for (button, image, delta, id) in [(lowerHeight, "arrow.down", -1, "lower"), (raiseHeight, "arrow.up", 1, "raise")] {
            var style = UIButton.Configuration.plain()
            style.image = UIImage(systemName: image)
            style.baseForegroundColor = .label
            button.configuration = style
            button.accessibilityIdentifier = "duo.layout.height.\(id)"
            button.accessibilityLabel = delta < 0
                ? String(localized: "Lower keyboard height")
                : String(localized: "Raise keyboard height")
            button.addAction(UIAction { [weak self] _ in self?.onHeightStep?(delta) }, for: .touchUpInside)
            heightRow.addSubview(button)
        }
        panelMaterial.contentView.addSubview(heightRow)
        updateHeightControls()

        controls.axis = .horizontal
        controls.spacing = 14
        controls.distribution = .fillEqually

        let cancel = UIButton(type: .system)
        var cancelStyle: UIButton.Configuration
        if #available(iOS 26.0, *) {
            cancelStyle = .glass()
        } else {
            cancelStyle = .tinted()
        }
        cancelStyle.title = String(localized: "Cancel")
        cancelStyle.baseForegroundColor = .label
        cancelStyle.cornerStyle = .capsule
        cancelStyle.buttonSize = .large
        cancel.configuration = cancelStyle
        cancel.accessibilityIdentifier = "duo.layout.cancel"
        cancel.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        controls.addArrangedSubview(cancel)

        let done = UIButton(type: .system)
        var doneStyle: UIButton.Configuration
        if #available(iOS 26.0, *) {
            doneStyle = .prominentGlass()
        } else {
            doneStyle = .filled()
        }
        doneStyle.title = String(localized: "Done")
        doneStyle.baseBackgroundColor = .systemBlue
        doneStyle.baseForegroundColor = .white
        doneStyle.cornerStyle = .capsule
        doneStyle.buttonSize = .large
        done.configuration = doneStyle
        done.accessibilityIdentifier = "duo.layout.done"
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        controls.addArrangedSubview(done)
        controlPanel.addSubview(controls)

        snapLabel.font = .systemFont(ofSize: 15)
        snapLabel.textColor = .label
        snapLabel.isAccessibilityElement = false
        snapRow.addSubview(snapLabel)
        snapSwitch.onTintColor = .systemBlue
        snapSwitch.accessibilityIdentifier = "duo.layout.snap"
        snapSwitch.accessibilityLabel = String(localized: "Snap to grid")
        snapSwitch.addTarget(self, action: #selector(snapTapped), for: .valueChanged)
        snapRow.addSubview(snapSwitch)
        snapRow.addTarget(self, action: #selector(snapTapped), for: .touchUpInside)
        panelMaterial.contentView.addSubview(snapRow)

        addSubview(controlPanel)
        updateSnapSwitch()
        moveGesture.delegate = self
        addGestureRecognizer(moveGesture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func currentDotGrid() -> DuoDotGrid {
        if let cachedGrid, cachedGridSize == bounds.size, cachedGridUnit == gridUnit {
            return cachedGrid
        }
        let grid = DuoDotGrid(size: bounds.size, unit: gridUnit)
        cachedGrid = grid
        cachedGridSize = bounds.size
        cachedGridUnit = gridUnit
        return grid
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        // Rebuild the dot lattice path only when canvas size or grid unit changes — never per drag frame.
        if cachedGridSize != bounds.size || cachedGridUnit != gridUnit || gridLayer.path == nil {
            let dotGrid = currentDotGrid()
            let cgPath = CGMutablePath()
            let radius: CGFloat = 1.25
            let diameter = radius * 2
            for point in dotGrid.points {
                cgPath.addEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: diameter, height: diameter))
            }
            gridLayer.frame = bounds
            gridLayer.path = cgPath
        }

        selectionLayer.frame = bounds
        selectionLayer.path = UIBezierPath(roundedRect: keyboardFrame, cornerRadius: 10).cgPath

        let edgeFrames: [DuoLayoutEdge: CGRect] = [
            .left: CGRect(x: keyboardFrame.minX - 12, y: keyboardFrame.minY, width: 68, height: keyboardFrame.height),
            .right: CGRect(x: keyboardFrame.maxX - 56, y: keyboardFrame.minY, width: 68, height: keyboardFrame.height),
            .top: CGRect(x: keyboardFrame.minX, y: keyboardFrame.minY - 12, width: keyboardFrame.width, height: 68),
            .bottom: CGRect(x: keyboardFrame.minX, y: keyboardFrame.maxY - 56, width: keyboardFrame.width, height: 68),
        ]
        for (edge, frame) in edgeFrames {
            edges[edge]?.frame = frame.intersection(bounds)
        }

        let points: [DuoLayoutCorner: CGPoint] = [
            .topLeft: CGPoint(x: keyboardFrame.minX, y: keyboardFrame.minY),
            .topRight: CGPoint(x: keyboardFrame.maxX, y: keyboardFrame.minY),
            .bottomLeft: CGPoint(x: keyboardFrame.minX, y: keyboardFrame.maxY),
            .bottomRight: CGPoint(x: keyboardFrame.maxX, y: keyboardFrame.maxY),
        ]
        for (corner, point) in points {
            let target = CGRect(
                x: min(max(0, point.x - 48), max(0, bounds.width - 96)),
                y: min(max(0, point.y - 48), max(0, bounds.height - 96)),
                width: 96,
                height: 96
            )
            corners[corner]?.frame = target
            corners[corner]?.markerCenter = CGPoint(x: point.x - target.minX, y: point.y - target.minY)
        }

        // Place the floating control panel in whichever empty side has enough room (left or right),
        // falling back to centered inside the keyboard frame when wide.
        let maxPanelWidth = min(250, max(0, bounds.width - 24))
        let leftSpace = keyboardFrame.minX - 20
        let rightSpace = bounds.width - keyboardFrame.maxX - 20
        let controlWidth: CGFloat
        let centerX: CGFloat
        let centerY: CGFloat
        if leftSpace >= 190 && leftSpace >= rightSpace {
            controlWidth = min(maxPanelWidth, leftSpace)
            centerX = keyboardFrame.minX / 2
            centerY = bounds.midY
        } else if rightSpace >= 190 {
            controlWidth = min(maxPanelWidth, rightSpace)
            centerX = keyboardFrame.maxX + (bounds.width - keyboardFrame.maxX) / 2
            centerY = bounds.midY
        } else {
            controlWidth = min(maxPanelWidth, max(136, keyboardFrame.width - 136))
            centerX = keyboardFrame.midX
            centerY = keyboardFrame.midY
        }

        controlPanel.frame = CGRect(
            x: max(8, min(bounds.width - controlWidth - 8, centerX - controlWidth / 2)),
            y: max(4, min(bounds.height - 160, centerY - 78)),
            width: controlWidth,
            height: 156
        )
        panelMaterial.frame = CGRect(x: 0, y: 0, width: controlWidth, height: 104)
        heightRow.frame = CGRect(x: 0, y: 0, width: controlWidth, height: 52)
        heightLabel.isHidden = controlWidth < 190
        heightLabel.frame = CGRect(x: 16, y: 0, width: max(0, controlWidth - 112), height: 52)
        lowerHeight.frame = CGRect(x: controlWidth - 100, y: 4, width: 44, height: 44)
        raiseHeight.frame = CGRect(x: controlWidth - 52, y: 4, width: 44, height: 44)

        snapRow.frame = CGRect(x: 0, y: 52, width: controlWidth, height: 52)
        snapLabel.text = controlWidth >= 190 ? String(localized: "Snap to grid") : String(localized: "Snap")
        snapLabel.frame = CGRect(x: 16, y: 0, width: max(0, controlWidth - 91), height: 52)
        let switchSize = snapSwitch.sizeThatFits(.zero)
        snapSwitch.frame = CGRect(
            x: controlWidth - 16 - switchSize.width,
            y: (52 - switchSize.height) / 2,
            width: switchSize.width,
            height: switchSize.height
        )
        controls.frame = CGRect(x: 0, y: 112, width: controlWidth, height: 44)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        return keyboardFrame.contains(point)
            && !controlPanel.frame.contains(point)
            && !corners.values.contains { $0.frame.contains(point) }
            && !edges.values.contains { $0.frame.contains(point) }
    }

    @objc private func cornerChanged(_ gesture: DuoLayoutDragGesture) {
        guard let corner = corners.first(where: { $0.value === gesture.view })?.key else { return }
        switch gesture.state {
        case .began:
            dragStart = keyboardFrame
            previousTranslation = .zero
            continuousFrame = keyboardFrame
        case .changed, .ended:
            guard dragStart != nil else { return }
            continuousFrame = DuoLayoutGeometry.resize(continuousFrame, corner: corner, translation: dragDelta(gesture), available: bounds.size)
            setFrame(snapToGrid ? currentDotGrid().resized(continuousFrame, corner: corner) : continuousFrame)
            if gesture.state == .ended { dragStart = nil }
        case .cancelled, .failed:
            if let start = dragStart { setFrame(start) }
            dragStart = nil
        default: break
        }
    }

    @objc private func edgeChanged(_ gesture: DuoLayoutDragGesture) {
        guard let edge = edges.first(where: { $0.value === gesture.view })?.key else { return }
        switch gesture.state {
        case .began:
            dragStart = keyboardFrame
            previousTranslation = .zero
            continuousFrame = keyboardFrame
        case .changed, .ended:
            guard dragStart != nil else { return }
            continuousFrame = DuoLayoutGeometry.resize(continuousFrame, edge: edge, translation: dragDelta(gesture), available: bounds.size)
            setFrame(snapToGrid ? currentDotGrid().resized(continuousFrame, edge: edge) : continuousFrame)
            if gesture.state == .ended { dragStart = nil }
        case .cancelled, .failed:
            if let start = dragStart { setFrame(start) }
            dragStart = nil
        default: break
        }
    }

    private func dragDelta(_ gesture: DuoLayoutDragGesture) -> CGPoint {
        let translation = gesture.translation(in: self)
        defer { previousTranslation = translation }
        return CGPoint(x: translation.x - previousTranslation.x, y: translation.y - previousTranslation.y)
    }

    @objc private func moveChanged(_ gesture: DuoLayoutDragGesture) {
        switch gesture.state {
        case .began:
            dragStart = keyboardFrame
            previousTranslation = .zero
            continuousFrame = keyboardFrame
        case .changed, .ended:
            guard dragStart != nil else { return }
            continuousFrame = DuoLayoutGeometry.move(continuousFrame, translation: dragDelta(gesture), available: bounds.size)
            setFrame(snapToGrid ? currentDotGrid().moved(continuousFrame) : continuousFrame)
            if gesture.state == .ended { dragStart = nil }
        case .cancelled, .failed:
            if let start = dragStart { setFrame(start) }
            dragStart = nil
        default: break
        }
    }

    func beginEditing(frame: CGRect, snapToGrid: Bool) {
        self.snapToGrid = snapToGrid
        updateSnapSwitch()
        setFrame(snapToGrid ? currentDotGrid().aligned(frame) : frame)
    }

    @objc private func snapTapped() {
        snapToGrid.toggle()
        updateSnapSwitch()
        if snapToGrid {
            setFrame(currentDotGrid().aligned(keyboardFrame))
        }
        onSnapChanged?(snapToGrid)
    }

    private func updateSnapSwitch() {
        snapSwitch.setOn(snapToGrid, animated: window != nil)
    }

    private func updateHeightControls() {
        lowerHeight.isEnabled = canvasHeight != .shortest
        raiseHeight.isEnabled = canvasHeight != .tallest
        heightRow.accessibilityValue = canvasHeight.title
        lowerHeight.accessibilityValue = canvasHeight.title
        raiseHeight.accessibilityValue = canvasHeight.title
    }

    private func setFrame(_ frame: CGRect) {
        keyboardFrame = frame
        onFrameChanged?(frame)
        layoutIfNeeded()
    }

    @objc private func doneTapped() { onDone?() }
    @objc private func cancelTapped() { onCancel?() }
}

@MainActor
private final class DuoLayoutCornerHandle: UIView {
    private let marker = UIView()
    var markerCenter = CGPoint.zero { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityHint = "Drag anywhere in this corner area to resize."
        marker.backgroundColor = .systemBlue
        marker.layer.cornerRadius = 8
        marker.layer.borderWidth = 2
        marker.layer.borderColor = UIColor.systemBackground.cgColor
        marker.isUserInteractionEnabled = false
        addSubview(marker)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        marker.frame = CGRect(x: markerCenter.x - 8, y: markerCenter.y - 8, width: 16, height: 16)
    }
}

/// Begins on contact, with no pan threshold or initial-direction requirement.
@MainActor
private final class DuoLayoutDragGesture: UIGestureRecognizer {
    private var trackedTouch: UITouch?
    private var startPoint = CGPoint.zero
    private var currentPoint = CGPoint.zero

    override func location(in view: UIView?) -> CGPoint {
        guard let view else { return currentPoint }
        return view.convert(currentPoint, from: nil)
    }

    func translation(in view: UIView) -> CGPoint {
        let start = view.convert(startPoint, from: nil)
        let current = view.convert(currentPoint, from: nil)
        return CGPoint(x: current.x - start.x, y: current.y - start.y)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            guard trackedTouch == nil else { ignore(touch, for: event); continue }
            trackedTouch = touch
            startPoint = touch.location(in: nil)
            currentPoint = startPoint
            state = .began
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        currentPoint = touch.location(in: nil)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        currentPoint = touch.location(in: nil)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
    override func reset() { super.reset(); trackedTouch = nil }
}
