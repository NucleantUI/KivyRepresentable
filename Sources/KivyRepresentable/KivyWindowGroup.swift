//
//  KivyWindowGroup.swift
//  KivyRepresentable
//
//  A window whose content is a Kivy app, for a simple start: a
//  `KivyAppView` filling an ordinary NucleantUI window. For Kivy beside or
//  under other views, put a `KivyAppView` in any window instead.
//

import NucleantUI
import NucleantWindow

public struct KivyWindowGroup: Scene {
    let title: String
    let module: String

    /// A window running the Python module `module` as `__main__`.
    public init(_ title: String = "Kivy", module: String) {
        self.title = title
        self.module = module
    }

    public var body: Never { fatalError("KivyWindowGroup is a primitive scene") }

    public func _makeWindows<Node: NucleantContainerNode>() -> [HostingWindow<Node>] {
        [HostingWindow(title: title, root: KivyAppView(module: module))]
    }

    public func _lowerCommands(into menuBar: MenuBar) {}
}
