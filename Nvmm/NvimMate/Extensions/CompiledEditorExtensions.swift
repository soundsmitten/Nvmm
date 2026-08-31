//
//  NvimMate
//  CompiledEditorExtensions.swift
//
//  Registration for the native extensions compiled into this distribution.
//

import Foundation

@MainActor enum CompiledEditorExtensions {
    static var factories: [any EditorExtensionFactory] {
        [BlinkCompletionExtension(), NativeHoverExtension(),
         NativeStatusBarExtension(), NativeWhichKeyExtension()]
    }
}
