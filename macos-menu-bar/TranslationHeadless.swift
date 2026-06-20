import AppKit
import Foundation

func runHeadlessCommandIfNeeded() -> Int32? {
    nil
}

public func runTranslationApplication() {
    if let exitCode = runHeadlessCommandIfNeeded() {
        exit(exitCode)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
