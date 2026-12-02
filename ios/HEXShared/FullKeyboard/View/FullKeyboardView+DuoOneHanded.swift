import UIKit

/// Encapsulated runtime state and floating views for the unfolded Duo one-handed layout.
@MainActor
struct DuoOneHandedState {
    var isEnabled = false
    var loadedProfile: DuoUnfoldedProfile?
    var hand: DuoHand = .right
    var preferences = DuoOneHandedPreferences()
    var editingFrame: CGRect?
    var editingInitialHeight: DuoCanvasHeight?
    var previousBoundsSize: CGSize = .zero
    var handButton: UIButton?
    var layoutButton: UIButton?
    var layoutEditor: DuoLayoutEditorView?
}

/// One-handed resizable iPhone Duo layout integration.
/// Active only when Settings › Labs › One-handed Duo layout is enabled and the Duo is unfolded.
@MainActor
extension FullKeyboardView {
    /// Current unfolded Duo profile when the feature is enabled on an unfolded Duo; nil otherwise.
    var activeDuoProfile: DuoUnfoldedProfile? {
        guard duoOneHanded.isEnabled else { return nil }
        return DuoUnfoldedProfile(posture: engine.posture)
    }

    var isDuoOneHandedActive: Bool { activeDuoProfile != nil }

    var isEditingDuoLayout: Bool { duoOneHanded.editingFrame != nil }

    /// Extra canvas height requested by the current unfolded Duo hand's `canvasHeight` setting.
    var duoCanvasHeightDelta: CGFloat {
        guard let profile = activeDuoProfile else { return 0 }
        ensureDuoProfileLoaded(profile)
        return duoOneHanded.preferences.canvasHeight.heightDelta(for: profile)
    }

    /// Ensures `duoOneHanded.hand` and `duoOneHanded.preferences` reflect `profile` from the App Group.
    func ensureDuoProfileLoaded(_ profile: DuoUnfoldedProfile, force: Bool = false) {
        guard force || duoOneHanded.loadedProfile != profile else { return }
        if duoOneHanded.loadedProfile != nil && duoOneHanded.loadedProfile != profile {
            finishDuoLayoutEditing(save: false)
        }
        duoOneHanded.loadedProfile = profile
        duoOneHanded.hand = DuoOneHandedPreferences.savedHand(for: profile)
        duoOneHanded.preferences = DuoOneHandedPreferences.load(profile: profile, hand: duoOneHanded.hand)
        updateDuoSideButtons()
    }

    /// Lazily installs the two floating glass side buttons (hand switcher + layout menu)
    /// above Hex's typing views.
    func setupDuoOneHandedControlsIfNeeded() {
        guard duoOneHanded.handButton == nil else { return }

        let handButton = UIButton(type: .system)
        var handStyle: UIButton.Configuration
        if #available(iOS 26.0, *) { handStyle = .glass() }
        else { handStyle = .tinted() }
        handStyle.baseForegroundColor = .secondaryLabel
        handStyle.cornerStyle = .capsule
        handButton.configuration = handStyle
        handButton.accessibilityIdentifier = "duo.switchHand"
        handButton.addAction(UIAction { [weak self] _ in self?.toggleDuoHand() }, for: .touchUpInside)
        handButton.isHidden = true
        addSubview(handButton)
        duoOneHanded.handButton = handButton

        let layoutButton = UIButton(type: .system)
        var gearStyle: UIButton.Configuration
        if #available(iOS 26.0, *) { gearStyle = .glass() }
        else { gearStyle = .tinted() }
        gearStyle.image = UIImage(systemName: "slider.horizontal.3")
        gearStyle.baseForegroundColor = .secondaryLabel
        gearStyle.cornerStyle = .capsule
        layoutButton.configuration = gearStyle
        layoutButton.accessibilityIdentifier = "duo.layoutMenu"
        layoutButton.accessibilityLabel = String(localized: "Adjust one-handed layout")
        layoutButton.showsMenuAsPrimaryAction = true
        layoutButton.isHidden = true
        addSubview(layoutButton)
        duoOneHanded.layoutButton = layoutButton

        updateDuoSideButtons()
    }

    private func makeDuoLayoutEditor() -> DuoLayoutEditorView {
        if let existing = duoOneHanded.layoutEditor { return existing }
        let editor = DuoLayoutEditorView()
        editor.isHidden = true
        editor.onFrameChanged = { [weak self] frame in
            guard let self else { return }
            self.duoOneHanded.editingFrame = frame
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        editor.onSnapChanged = { [weak self] enabled in
            guard let self, let profile = self.activeDuoProfile else { return }
            self.duoOneHanded.preferences.snapToGrid = enabled
            self.duoOneHanded.preferences.save(profile: profile, hand: self.duoOneHanded.hand)
        }
        editor.onHeightStep = { [weak self] delta in
            self?.stepDuoCanvasHeight(by: delta)
        }
        editor.onDone = { [weak self] in self?.finishDuoLayoutEditing(save: true) }
        editor.onCancel = { [weak self] in self?.finishDuoLayoutEditing(save: false) }
        addSubview(editor)
        duoOneHanded.layoutEditor = editor
        return editor
    }

    func tearDownDuoLayoutEditor() {
        duoOneHanded.layoutEditor?.removeFromSuperview()
        duoOneHanded.layoutEditor = nil
    }

    func updateDuoSideButtons() {
        let target = duoOneHanded.hand.opposite
        duoOneHanded.handButton?.configuration?.image = UIImage(systemName: target == .left ? "arrow.left" : "arrow.right")
        duoOneHanded.handButton?.accessibilityLabel = target == .left
            ? String(localized: "Switch to left-handed keyboard")
            : String(localized: "Switch to right-handed keyboard")

        let adjust = UIAction(title: String(localized: "Adjust layout"), image: UIImage(systemName: "crop")) { [weak self] _ in
            self?.beginDuoLayoutEditing()
        }
        let reset = UIAction(title: String(localized: "Reset this hand"), image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
            self?.resetCurrentDuoHandLayout()
        }
        duoOneHanded.layoutButton?.menu = UIMenu(children: [adjust, reset])
    }

    /// Computes the keyboard content rect inside `bounds` (below `lift`).
    func computeContentRect(lift: CGFloat) -> CGRect {
        let available = CGSize(width: bounds.width, height: max(0, bounds.height - lift))
        guard let profile = activeDuoProfile, available.width > 0, available.height > 0 else {
            return CGRect(x: 0, y: lift, width: bounds.width, height: available.height)
        }
        ensureDuoProfileLoaded(profile)

        // Preserve edge attachment when height steps resize the keyboard canvas while editing.
        if let edited = duoOneHanded.editingFrame, duoOneHanded.previousBoundsSize != .zero, duoOneHanded.previousBoundsSize != bounds.size {
            if abs(duoOneHanded.previousBoundsSize.width - bounds.width) < 1 && duoOneHanded.previousBoundsSize.height > 0 {
                let prevAvailable = CGSize(width: duoOneHanded.previousBoundsSize.width, height: max(0, duoOneHanded.previousBoundsSize.height - lift))
                var draft = duoOneHanded.preferences
                draft.setFrame(edited, available: prevAvailable)
                let fitted = draft.frame(available: available, hand: duoOneHanded.hand)
                duoOneHanded.editingFrame = duoOneHanded.preferences.snapToGrid
                    ? DuoDotGrid(size: available, unit: profile.gridUnit).aligned(fitted)
                    : fitted
            } else {
                finishDuoLayoutEditing(save: false)
            }
        }
        duoOneHanded.previousBoundsSize = bounds.size

        let rect = duoOneHanded.editingFrame ?? duoOneHanded.preferences.frame(available: available, hand: duoOneHanded.hand)
        return rect.offsetBy(dx: 0, dy: lift)
    }

    /// Positions the floating side buttons and layout editor overlay.
    func layoutDuoOneHandedControls(content: CGRect, lift: CGFloat) {
        guard let profile = activeDuoProfile else {
            duoOneHanded.handButton?.isHidden = true
            duoOneHanded.layoutButton?.isHidden = true
            if duoOneHanded.editingFrame != nil {
                duoOneHanded.editingFrame = nil
                duoOneHanded.editingInitialHeight = nil
                setTypingViewsDimmedForDuoEdit(false)
            }
            tearDownDuoLayoutEditor()
            return
        }
        setupDuoOneHandedControlsIfNeeded()

        let editing = duoOneHanded.editingFrame != nil
        let showControls = !editing && emojiPanel == nil
        let buttonSize: CGFloat = 44
        let edgeInset: CGFloat = 4
        let oppositeX: CGFloat = duoOneHanded.hand == .right ? edgeInset : max(edgeInset, bounds.width - buttonSize - edgeInset)
        let oppositeMargin: CGFloat = duoOneHanded.hand == .right ? content.minX : (bounds.width - content.maxX)

        if let handButton = duoOneHanded.handButton, let layoutButton = duoOneHanded.layoutButton {
            if oppositeMargin >= buttonSize + 6 {
                // Plenty of empty space on the opposite side: place both controls stacked at bottom corner.
                handButton.frame = CGRect(
                    x: oppositeX,
                    y: max(lift, bounds.height - buttonSize - 6),
                    width: buttonSize,
                    height: buttonSize
                )
                layoutButton.frame = CGRect(
                    x: oppositeX,
                    y: max(lift, handButton.frame.minY - buttonSize - 8),
                    width: buttonSize,
                    height: buttonSize
                )
                handButton.isHidden = !showControls
                layoutButton.isHidden = !showControls
            } else {
                // Full-width custom fit: tuck a compact menu button at top-opposite corner so Adjust stays available.
                let compact: CGFloat = 34
                let compactX = duoOneHanded.hand == .right ? edgeInset : max(edgeInset, bounds.width - compact - edgeInset)
                layoutButton.frame = CGRect(x: compactX, y: lift + 4, width: compact, height: compact)
                handButton.isHidden = true
                layoutButton.isHidden = !showControls
            }
            // Keep side buttons above typing views without triggering unnecessary layout passes.
            if showControls {
                let topTwo = subviews.suffix(2)
                if !topTwo.contains(where: { $0 === handButton }) || !topTwo.contains(where: { $0 === layoutButton }) {
                    bringSubviewToFront(handButton)
                    bringSubviewToFront(layoutButton)
                }
            }
        }

        if let editor = duoOneHanded.layoutEditor {
            let editorArea = CGRect(x: 0, y: lift, width: bounds.width, height: max(0, bounds.height - lift))
            editor.frame = editorArea
            editor.gridUnit = profile.gridUnit
            editor.canvasHeight = duoOneHanded.preferences.canvasHeight
            if let edited = duoOneHanded.editingFrame {
                editor.keyboardFrame = edited
            }
            if editing, subviews.last !== editor {
                bringSubviewToFront(editor)
            }
        }
    }

    private func toggleDuoHand() {
        guard let profile = activeDuoProfile else { return }
        typingLog?.ui("duo_hand")
        plane.cancelAllTouches()
        dismissStyleMenu()
        finishDuoLayoutEditing(save: false)
        let nextHand = duoOneHanded.hand.opposite
        let previousDelta = duoOneHanded.preferences.canvasHeight.heightDelta(for: profile)
        duoOneHanded.hand = nextHand
        DuoOneHandedPreferences.saveHand(nextHand, for: profile)
        duoOneHanded.preferences = DuoOneHandedPreferences.load(profile: profile, hand: nextHand)
        updateDuoSideButtons()
        setNeedsLayout()
        if duoOneHanded.preferences.canvasHeight.heightDelta(for: profile) != previousDelta {
            onPreferredHeightChange?()
        }
    }

    private func resetCurrentDuoHandLayout() {
        guard let profile = activeDuoProfile else { return }
        typingLog?.ui("duo_layout_reset")
        plane.cancelAllTouches()
        dismissStyleMenu()
        let previousDelta = duoOneHanded.preferences.canvasHeight.heightDelta(for: profile)
        let snap = duoOneHanded.preferences.snapToGrid
        duoOneHanded.preferences = DuoOneHandedPreferences.defaultLayout(hand: duoOneHanded.hand)
        duoOneHanded.preferences.snapToGrid = snap
        duoOneHanded.preferences.save(profile: profile, hand: duoOneHanded.hand)
        setNeedsLayout()
        if duoOneHanded.preferences.canvasHeight.heightDelta(for: profile) != previousDelta {
            onPreferredHeightChange?()
        }
    }

    func beginDuoLayoutEditing() {
        guard let profile = activeDuoProfile, duoOneHanded.editingFrame == nil else { return }
        typingLog?.ui("duo_layout_edit")
        setupDuoOneHandedControlsIfNeeded()
        plane.cancelAllTouches()
        dismissStyleMenu()
        closeEmojiPanel()

        let available = CGSize(width: bounds.width, height: max(0, bounds.height - appliedLift))
        guard available.width > 0, available.height > 0 else { return }

        let initialFrame = duoOneHanded.preferences.frame(available: available, hand: duoOneHanded.hand)
        duoOneHanded.editingInitialHeight = duoOneHanded.preferences.canvasHeight
        duoOneHanded.editingFrame = initialFrame
        duoOneHanded.previousBoundsSize = bounds.size

        setTypingViewsDimmedForDuoEdit(true)
        let editor = makeDuoLayoutEditor()
        editor.frame = CGRect(x: 0, y: appliedLift, width: available.width, height: available.height)
        editor.gridUnit = profile.gridUnit
        editor.canvasHeight = duoOneHanded.preferences.canvasHeight
        editor.beginEditing(frame: initialFrame, snapToGrid: duoOneHanded.preferences.snapToGrid)
        editor.isHidden = false
        bringSubviewToFront(editor)
        setNeedsLayout()
        layoutIfNeeded()
    }

    func finishDuoLayoutEditing(save: Bool) {
        guard let frame = duoOneHanded.editingFrame else { return }
        duoOneHanded.editingFrame = nil
        tearDownDuoLayoutEditor()
        setTypingViewsDimmedForDuoEdit(false)

        if let profile = activeDuoProfile {
            let previousDelta = duoOneHanded.preferences.canvasHeight.heightDelta(for: profile)
            if save {
                let available = CGSize(width: bounds.width, height: max(0, bounds.height - appliedLift))
                duoOneHanded.preferences.setFrame(frame, available: available)
                duoOneHanded.preferences.save(profile: profile, hand: duoOneHanded.hand)
            } else if let initial = duoOneHanded.editingInitialHeight {
                duoOneHanded.preferences.canvasHeight = initial
                if duoOneHanded.preferences.canvasHeight.heightDelta(for: profile) != previousDelta {
                    onPreferredHeightChange?()
                }
            }
        }
        duoOneHanded.editingInitialHeight = nil
        setNeedsLayout()
    }

    private func stepDuoCanvasHeight(by delta: Int) {
        guard activeDuoProfile != nil else { return }
        let next = duoOneHanded.preferences.canvasHeight.stepped(by: delta)
        guard next != duoOneHanded.preferences.canvasHeight else { return }
        duoOneHanded.preferences.canvasHeight = next
        duoOneHanded.layoutEditor?.canvasHeight = next
        onPreferredHeightChange?()
        setNeedsLayout()
    }

    private func setTypingViewsDimmedForDuoEdit(_ dimmed: Bool) {
        let alpha: CGFloat = dimmed ? 0.5 : 1
        let interactive = !dimmed
        plane.alpha = alpha
        plane.isUserInteractionEnabled = interactive
        stripView.alpha = alpha
        stripView.isUserInteractionEnabled = interactive
        hexKey.alpha = alpha
        hexKey.isUserInteractionEnabled = interactive
        globeButton.alpha = alpha
        globeButton.isUserInteractionEnabled = interactive
    }
}
