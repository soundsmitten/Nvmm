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
}
