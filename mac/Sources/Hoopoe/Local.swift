import AppKit
import SwiftUI

/// View-owned state, like @State. In recent SDKs @State is a macro whose plugin ships only with full
/// Xcode, so builds with just the Command Line Tools fail on it; this wraps SwiftUI's State type directly.
@propertyWrapper
struct Local<Value>: DynamicProperty {
    private let storage: State<Value>
    init(wrappedValue: Value) { storage = State(initialValue: wrappedValue) }
    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }
    var projectedValue: Binding<Value> { storage.projectedValue }
}

/// Hoopoe's motions, slower than the Mac's (0.44.59, motion-speeds.html's Slow: a card opens in 0.70 s). Every motion
/// goes through here, with its usual time; as --slow in the web pages. Not the opener, which keeps time with its call,
/// nor progress. With Reduce Motion on in System Settings, next to none.
enum Motion {
    static var slow: Double { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.05 : 2.5 }
    static func t(_ s: Double) -> Double { s * slow }
    static func snappy(_ s: Double = 0.28) -> Animation { .snappy(duration: t(s)) }
    static func smooth(_ s: Double = 0.28) -> Animation { .smooth(duration: t(s)) }
    static func easeOut(_ s: Double) -> Animation { .easeOut(duration: t(s)) }
    static func easeInOut(_ s: Double) -> Animation { .easeInOut(duration: t(s)) }
}
