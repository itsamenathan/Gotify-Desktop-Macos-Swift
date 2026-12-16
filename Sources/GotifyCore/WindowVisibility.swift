/// Explicit show and close requests take precedence over the startup preference.
public struct WindowVisibility {
    private var requested: Bool?
    public init() {}
    public var visible: Bool { requested ?? true }
    public mutating func attach(minimized: Bool) {
        if requested == nil { requested = !minimized }
    }
    public mutating func show() { requested = true }
    public mutating func close() { requested = false }
}
