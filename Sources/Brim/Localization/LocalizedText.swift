// LocalizedText.swift
// Brim
//
// SwiftUI's `Text("literal")` is localized automatically, but `Text(someString)` is not. Most of the
// island builds its copy in enums and helpers (`title`, `note(_:)`), so these module-level overloads
// route those through the same string table. A string with no entry (a track title, a file name)
// renders unchanged, so dynamic content is safe.
//
// Each overload takes a plain `String` and is `@_disfavoredOverload`. That keeps it out of the way
// of literals: `Text("Hello \(name)")` still picks `LocalizedStringKey`, whose key carries format
// specifiers ("Hello %@") that match the table. Were an overload generic and favoured, it would win
// for literals too, interpolate first and look up "Hello Ana", which has no entry. Between it and
// SwiftUI's own disfavoured `StringProtocol` overload, the non-generic one is more specific and wins
// for `String` arguments.

import SwiftUI

extension Text {
  @_disfavoredOverload
  init(_ content: String) {
    self.init(verbatim: L10n.tr(content))
  }
}

extension Toggle where Label == Text {
  @_disfavoredOverload
  init(_ title: String, isOn: Binding<Bool>) {
    self.init(isOn: isOn) { Text(verbatim: L10n.tr(title)) }
  }
}

extension Label where Title == Text, Icon == Image {
  @_disfavoredOverload
  init(_ title: String, systemImage name: String) {
    self.init { Text(verbatim: L10n.tr(title)) } icon: { Image(systemName: name) }
  }
}

extension Button where Label == Text {
  @_disfavoredOverload
  init(_ title: String, action: @escaping @MainActor () -> Void) {
    self.init(action: action) { Text(verbatim: L10n.tr(title)) }
  }

  @_disfavoredOverload
  init(_ title: String, role: ButtonRole?, action: @escaping @MainActor () -> Void) {
    self.init(role: role, action: action) { Text(verbatim: L10n.tr(title)) }
  }
}

extension Menu where Label == Text {
  @_disfavoredOverload
  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.init(content: content) { Text(verbatim: L10n.tr(title)) }
  }
}

// Tooltips and VoiceOver labels built in code (`help: String` parameters, `item.title`).

extension View {
  @_disfavoredOverload
  func help(_ text: String) -> some View {
    help(Text(verbatim: L10n.tr(text)))
  }

  @_disfavoredOverload
  func accessibilityLabel(_ label: String) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    accessibilityLabel(Text(verbatim: L10n.tr(label)))
  }
}
