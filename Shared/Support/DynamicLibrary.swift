import Foundation

/// A system library opened at run time, and typed access to what it exports.
///
/// IOKit is a private framework on iOS and `libIOAccessoryManager` has no public
/// headers at all, so nothing here is linked: every symbol is looked up by name and
/// may be missing on any release. A lookup that fails is nil, never a crash.
///
/// `@unchecked Sendable`: `dlopen` handles are process-wide, `dlsym` is thread safe,
/// and nothing here ever closes one.
nonisolated struct DynamicLibrary: @unchecked Sendable {
    private let handle: UnsafeMutableRawPointer

    init?(path: String) {
        guard let handle = dlopen(path, RTLD_NOW) else { return nil }
        self.handle = handle
    }

    /// The function called `name`, as the C type the caller declares for it. Nothing can
    /// check that declaration, so each one is copied from the framework's own headers.
    func symbol<Function>(_ name: String, as type: Function.Type = Function.self) -> Function? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }

    /// Whether the library still exports `name`, without calling it.
    func exports(_ name: String) -> Bool { dlsym(handle, name) != nil }

    static let ioKit = DynamicLibrary(path: "/System/Library/Frameworks/IOKit.framework/IOKit")
}
