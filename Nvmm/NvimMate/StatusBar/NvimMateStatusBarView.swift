//
//  NvimMate
//  NvimMateStatusBarView.swift
//
//  Native bottom-window presentation for Neovim status state.
//

import Cocoa

@MainActor final class NvimMateStatusBarView: NSVisualEffectView {
    private let stack = NSStackView()
    private let modeLabel = NSTextField(labelWithString: "")
    private let fileLabel = NSTextField(labelWithString: "")
    private let modifiedLabel = NSTextField(labelWithString: "●")
    private let readOnlyLabel = NSTextField(labelWithString: "READ ONLY")
    private let spacer = NSView()
    private let branchLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")
    private let warningLabel = NSTextField(labelWithString: "")
    private let lspLabel = NSTextField(labelWithString: "")
    private let positionLabel = NSTextField(labelWithString: "")
    private let separator = CALayer()
    private var modeWidthConstraint: NSLayoutConstraint!
    private var positionWidthConstraint: NSLayoutConstraint!
    private(set) var preferredHeight: CGFloat = 28
    private var showsModeIndicator = true

    /// Exposed for tests: the mode pill only ever renders on the bar for the
    /// active split (or the active window bar), never on every bar at once.
    var isModeIndicatorVisible: Bool { !modeLabel.isHidden }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .headerView
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(separator)

        let labels = [modeLabel, fileLabel, modifiedLabel, readOnlyLabel,
                      branchLabel, errorLabel, warningLabel, lspLabel,
                      positionLabel]
        for label in labels {
            label.font = .systemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.setContentCompressionResistancePriority(
                .required, for: .vertical)
        }
        modeLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        modeLabel.alignment = .center
        modeLabel.wantsLayer = true
        modeLabel.layer?.cornerRadius = 5
        modeLabel.layer?.cornerCurve = .continuous
        modeLabel.layer?.masksToBounds = true
        fileLabel.font = .systemFont(ofSize: 11, weight: .medium)
        fileLabel.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        fileLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        modifiedLabel.textColor = .controlAccentColor
        readOnlyLabel.font = .systemFont(ofSize: 9, weight: .semibold)
        readOnlyLabel.textColor = .secondaryLabelColor
        branchLabel.textColor = .secondaryLabelColor
        lspLabel.textColor = .secondaryLabelColor
        positionLabel.font = .monospacedDigitSystemFont(
            ofSize: 10, weight: .regular)
        positionLabel.textColor = .secondaryLabelColor
        positionLabel.alignment = .right
        errorLabel.textColor = .systemRed
        warningLabel.textColor = .systemOrange

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(modeLabel)
        stack.addArrangedSubview(fileLabel)
        stack.addArrangedSubview(modifiedLabel)
        stack.addArrangedSubview(readOnlyLabel)
        stack.addArrangedSubview(spacer)
        stack.addArrangedSubview(branchLabel)
        stack.addArrangedSubview(errorLabel)
        stack.addArrangedSubview(warningLabel)
        stack.addArrangedSubview(lspLabel)
        stack.addArrangedSubview(positionLabel)
        addSubview(stack)

        modeWidthConstraint = modeLabel.widthAnchor.constraint(
            greaterThanOrEqualToConstant: 54)
        positionWidthConstraint = positionLabel.widthAnchor.constraint(
            equalToConstant: 104)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(
                equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeWidthConstraint,
            spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 4),
            positionWidthConstraint,
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Editor Status"))
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    nonisolated deinit {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        separator.frame = CGRect(x: 0, y: bounds.maxY - 1,
                                 width: bounds.width, height: 1)
    }

    override func updateLayer() {
        super.updateLayer()
        separator.backgroundColor = NSColor.separatorColor
            .withAlphaComponent(0.7).cgColor
    }

    func setEditorMetrics(
        cellSize: CGSize, isActive: Bool,
        interfaceSize: EditorExtensionInterfaceSize
    ) {
        let bodySize: CGFloat
        let detailSize: CGFloat
        let modeSize: CGFloat
        switch interfaceSize {
        case .compact:
            preferredHeight = 26
            bodySize = 10
            detailSize = 9
            modeSize = 9
            stack.spacing = 7
            modeWidthConstraint.constant = 50
            positionWidthConstraint.constant = 96
        case .automatic:
            preferredHeight = max(26, min(36, ceil(cellSize.height + 4)))
            bodySize = 11
            detailSize = 10
            modeSize = 10
            stack.spacing = 9
            modeWidthConstraint.constant = 54
            positionWidthConstraint.constant = 104
        case .comfortable:
            preferredHeight = 34
            bodySize = 13
            detailSize = 11
            modeSize = 11
            stack.spacing = 11
            modeWidthConstraint.constant = 64
            positionWidthConstraint.constant = 120
        }
        for label in [branchLabel, errorLabel, warningLabel, lspLabel] {
            label.font = .systemFont(ofSize: bodySize)
        }
        fileLabel.font = .systemFont(ofSize: bodySize, weight: .medium)
        modifiedLabel.font = .systemFont(ofSize: bodySize)
        modeLabel.font = .systemFont(ofSize: modeSize, weight: .semibold)
        readOnlyLabel.font = .systemFont(ofSize: detailSize, weight: .semibold)
        positionLabel.font = .monospacedDigitSystemFont(
            ofSize: detailSize, weight: .regular)
        state = isActive ? .active : .inactive
        showsModeIndicator = isActive
        modeLabel.isHidden = !showsModeIndicator
    }

    func apply(_ status: NvimMateStatusBarState) {
        guard status.isVisible else {
            isHidden = true
            setAccessibilityValue(nil)
            return
        }
        modeLabel.stringValue = status.mode.label
        modeLabel.textColor = modeForeground(for: status.mode)
        modeLabel.layer?.backgroundColor = modeBackground(for: status.mode).cgColor
        fileLabel.stringValue = status.fileName
        modifiedLabel.isHidden = !status.isModified
        readOnlyLabel.isHidden = !status.isReadOnly
        branchLabel.stringValue = status.branch
        branchLabel.isHidden = status.branch.isEmpty
        errorLabel.stringValue = status.diagnostics.errors == 0
            ? "" : "error  \(status.diagnostics.errors)"
        errorLabel.isHidden = status.diagnostics.errors == 0
        warningLabel.stringValue = status.diagnostics.warnings == 0
            ? "" : "warning  \(status.diagnostics.warnings)"
        warningLabel.isHidden = status.diagnostics.warnings == 0
        lspLabel.stringValue = status.lspClients.joined(separator: ", ")
        lspLabel.isHidden = status.lspClients.isEmpty
        positionLabel.stringValue = "\(status.line):\(status.column)  of  \(status.lineCount)"
        isHidden = false

        var accessibility = showsModeIndicator
            ? [status.mode.label, status.fileName] : [status.fileName]
        if status.isModified { accessibility.append("Modified") }
        if status.isReadOnly { accessibility.append("Read only") }
        if !status.branch.isEmpty { accessibility.append("Branch \(status.branch)") }
        if status.diagnostics.errors > 0 {
            accessibility.append("\(status.diagnostics.errors) errors")
        }
        if status.diagnostics.warnings > 0 {
            accessibility.append("\(status.diagnostics.warnings) warnings")
        }
        accessibility.append("Line \(status.line), column \(status.column)")
        setAccessibilityValue(accessibility.joined(separator: ", "))
    }

    private func modeBackground(for mode: NvimMateEditorMode) -> NSColor {
        switch mode {
        case .insert: .systemGreen.withAlphaComponent(0.75)
        case .visual, .select: .systemPurple.withAlphaComponent(0.75)
        case .replace: .systemRed.withAlphaComponent(0.75)
        case .command: .systemOrange.withAlphaComponent(0.75)
        case .terminal: .systemBlue.withAlphaComponent(0.75)
        case .normal, .other: .controlAccentColor.withAlphaComponent(0.72)
        }
    }

    private func modeForeground(for mode: NvimMateEditorMode) -> NSColor {
        switch mode {
        case .command: .black
        default: .white
        }
    }
}
