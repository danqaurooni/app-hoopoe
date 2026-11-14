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
