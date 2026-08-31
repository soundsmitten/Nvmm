//
//  Nvmm
//  EditorExtensionSettingsView.swift
//
//  Settings controls for compile-time editor extensions.
//

import Cocoa

@MainActor final class EditorExtensionSettingsView: NSStackView {
    private let registry: EditorExtensionRegistry
    private let descriptors: [String: EditorExtensionDescriptor]

    init(registry: EditorExtensionRegistry) {
        self.registry = registry
        descriptors = Dictionary(uniqueKeysWithValues:
            registry.factories.map { ($0.descriptor.id, $0.descriptor) })
        super.init(frame: .zero)

        orientation = .vertical
        alignment = .leading
        spacing = 6

        let sizeLabel = NSTextField(labelWithString:
            String(localized: "Interface size"))
        let size = NSPopUpButton(frame: .zero, pullsDown: false)
        size.identifier = .init("extensionInterfaceSize")
        for value in EditorExtensionInterfaceSize.allCases {
            size.addItem(withTitle: value.title)
            size.lastItem?.representedObject = value.rawValue
        }
        size.selectItem(withTitle: registry.interfaceSize.title)
        size.target = self
        size.action = #selector(interfaceSizeChanged(_:))
        let sizeRow = NSStackView(views: [sizeLabel, size])
        sizeRow.orientation = .horizontal
        sizeRow.alignment = .firstBaseline
        sizeRow.spacing = 8
        addArrangedSubview(sizeRow)

        for factory in registry.factories {
            let descriptor = factory.descriptor
            let button = NSButton(
                checkboxWithTitle: descriptor.name,
                target: self,
                action: #selector(extensionChanged(_:)))
            button.identifier = .init(descriptor.id)
            button.state = registry.isEnabled(descriptor) ? .on : .off
            button.toolTip = descriptor.summary
            addArrangedSubview(button)
            if let settings = factory.makeSettingsView(
                settingsDidChange: { [weak registry] in
                    registry?.settingsDidChange()
                }) {
                let indented = NSStackView(views: [settings])
                indented.edgeInsets = NSEdgeInsets(
                    top: 0, left: 21, bottom: 2, right: 0)
                addArrangedSubview(indented)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func extensionChanged(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let descriptor = descriptors[id] else { return }
        registry.setEnabled(sender.state == .on, for: descriptor)
    }

    @objc private func interfaceSizeChanged(_ sender: NSPopUpButton) {
        guard let rawValue = sender.selectedItem?.representedObject as? String,
              let value = EditorExtensionInterfaceSize(rawValue: rawValue)
        else { return }
        registry.setInterfaceSize(value)
    }
}
