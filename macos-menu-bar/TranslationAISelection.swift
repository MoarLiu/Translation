import AppKit
import ApplicationServices
import Foundation

struct TranslationDisplayGeometry {
    let cgBounds: CGRect
    let appKitFrame: CGRect
}

enum TranslationAccessibilityPermission {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func request() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }
}

enum TranslationScreenCoordinateConverter {
    static func appKitPoint(
        fromAccessibilityPoint point: CGPoint,
        cgDisplayBounds: CGRect,
        appKitScreenFrame: CGRect
    ) -> CGPoint {
        guard cgDisplayBounds.width > 0, cgDisplayBounds.height > 0 else {
            return point
        }

        let horizontalProgress = (point.x - cgDisplayBounds.minX) / cgDisplayBounds.width
        let verticalProgress = (point.y - cgDisplayBounds.minY) / cgDisplayBounds.height
        return CGPoint(
            x: appKitScreenFrame.minX + horizontalProgress * appKitScreenFrame.width,
            y: appKitScreenFrame.maxY - verticalProgress * appKitScreenFrame.height
        )
    }

    static func appKitPoint(fromAccessibilityPoint point: CGPoint) -> CGPoint? {
        guard let geometry = displayGeometry(containingAccessibilityPoint: point) else {
            return nil
        }
        return appKitPoint(
            fromAccessibilityPoint: point,
            cgDisplayBounds: geometry.cgBounds,
            appKitScreenFrame: geometry.appKitFrame
        )
    }

    static func appKitAnchor(
        fromAccessibilityBounds bounds: CGRect,
        geometries: [TranslationDisplayGeometry],
        downwardOffset: CGFloat = 10
    ) -> CGPoint? {
        guard let geometry = geometries.first(where: {
            $0.cgBounds.containsInclusive(CGPoint(x: bounds.midX, y: bounds.midY))
        }) else {
            return nil
        }
        let screenFrame = geometry.appKitFrame
        let convertedPoint = appKitPoint(
            fromAccessibilityPoint: CGPoint(x: bounds.midX, y: bounds.maxY + downwardOffset),
            cgDisplayBounds: geometry.cgBounds,
            appKitScreenFrame: screenFrame
        )
        return CGPoint(
            x: min(max(convertedPoint.x, screenFrame.minX + 1), screenFrame.maxX - 1),
            y: min(max(convertedPoint.y, screenFrame.minY + 1), screenFrame.maxY - 1)
        )
    }

    static func clampedPanelOrigin(
        near anchor: CGPoint,
        panelSize: CGSize,
        visibleFrame: CGRect,
        margin: CGFloat = 6
    ) -> CGPoint {
        let preferredOrigin = CGPoint(
            x: anchor.x + 10,
            y: anchor.y - panelSize.height - 10
        )
        let minimumX = visibleFrame.minX + margin
        let minimumY = visibleFrame.minY + margin
        let maximumX = max(minimumX, visibleFrame.maxX - panelSize.width - margin)
        let maximumY = max(minimumY, visibleFrame.maxY - panelSize.height - margin)
        return CGPoint(
            x: min(max(preferredOrigin.x, minimumX), maximumX),
            y: min(max(preferredOrigin.y, minimumY), maximumY)
        )
    }

    static func screen(containingAppKitPoint point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.containsInclusive(point) }
    }

    static func currentDisplayGeometries() -> [TranslationDisplayGeometry] {
        NSScreen.screens.compactMap { screen in
            guard
                let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else {
                return nil
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            let bounds = CGDisplayBounds(displayID)
            guard !bounds.isNull, !bounds.isEmpty else {
                return nil
            }
            return TranslationDisplayGeometry(cgBounds: bounds, appKitFrame: screen.frame)
        }
    }

    private static func displayGeometry(
        containingAccessibilityPoint point: CGPoint
    ) -> TranslationDisplayGeometry? {
        currentDisplayGeometries().first { $0.cgBounds.containsInclusive(point) }
    }
}

private extension CGRect {
    func containsInclusive(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}

struct TranslationSelectionSnapshot: Equatable {
    let text: String
    let anchor: CGPoint
    let appName: String?
}

private struct TranslationForegroundApplication {
    let processIdentifier: pid_t
    let bundleIdentifier: String?
    let name: String?
}

private struct TranslationSelectionReadAnchor {
    let panelAnchor: CGPoint
    let accessibilityHitPoint: CGPoint
    let displayGeometries: [TranslationDisplayGeometry]
    let foregroundApplication: TranslationForegroundApplication?
}

final class TranslationSelectionReadOperation {
    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        terminateProcessLocked()
        lock.unlock()
    }

    func terminateRunningProcess() {
        lock.lock()
        terminateProcessLocked()
        lock.unlock()
    }

    func run(_ process: Process) -> Data? {
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        lock.lock()
        guard !cancelled else {
            lock.unlock()
            return nil
        }
        do {
            try process.run()
            self.process = process
        } catch {
            lock.unlock()
            return nil
        }
        lock.unlock()

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        lock.lock()
        self.process = nil
        let succeeded = !cancelled && process.terminationStatus == 0
        lock.unlock()
        return succeeded ? data : nil
    }

    private func terminateProcessLocked() {
        if let process, process.isRunning {
            process.terminate()
        }
    }
}

final class TranslationSelectionMonitor {
    var onSelectionChanged: ((TranslationSelectionSnapshot?) -> Void)?
    var shouldIgnoreMouseDown: ((CGPoint) -> Bool)?

    private let reader = TranslationSelectionReader()
    private let readQueue = DispatchQueue(label: "com.crazyjal.translation.selection-read", qos: .userInitiated)
    private var monitors: [Any] = []
    private var pendingRead: DispatchWorkItem?
    private var activeRead: TranslationSelectionReadOperation?
    private var pendingReadID = UUID()
    private var mouseDownLocation: CGPoint?
    private var draggedSinceMouseDown = false
    private static let readRetryDelays: [TimeInterval] = [0.12, 0.18, 0.28]

    var isRunning: Bool {
        !monitors.isEmpty
    }

    func start() {
        guard monitors.isEmpty else {
            return
        }

        guard TranslationAccessibilityPermission.isTrusted else {
            return
        }

        let eventMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .keyUp
        ]

        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask, handler: { [weak self] event in
            if Thread.isMainThread {
                self?.handle(event)
            } else {
                DispatchQueue.main.async { [weak self] in self?.handle(event) }
            }
        }) {
            monitors.append(monitor)
        }
    }

    func stop() {
        invalidatePendingRead()
        mouseDownLocation = nil
        draggedSinceMouseDown = false

        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }

        monitors.removeAll()
    }

    private func handle(_ event: NSEvent) {
        guard isRunning else { return }
        switch event.type {
        case .leftMouseDown:
            invalidatePendingRead()
            let mouseLocation = NSEvent.mouseLocation
            if shouldIgnoreMouseDown?(mouseLocation) == true {
                return
            }

            mouseDownLocation = mouseLocation
            draggedSinceMouseDown = false
            onSelectionChanged?(nil)

        case .leftMouseDragged:
            draggedSinceMouseDown = true

        case .leftMouseUp:
            let shouldRead = draggedSinceMouseDown || event.clickCount >= 2 || mouseMovedEnough()
            mouseDownLocation = nil
            draggedSinceMouseDown = false

            if shouldRead {
                scheduleRead(anchor: currentReadAnchor())
            }

        case .rightMouseDown:
            invalidatePendingRead()
            onSelectionChanged?(nil)

        case .keyUp:
            if shouldReadAfterKeyUp(event) {
                scheduleRead(anchor: currentReadAnchor())
            }

        default:
            break
        }
    }

    private func mouseMovedEnough() -> Bool {
        guard let mouseDownLocation else {
            return false
        }

        let mouseLocation = NSEvent.mouseLocation
        let distance = hypot(mouseLocation.x - mouseDownLocation.x, mouseLocation.y - mouseDownLocation.y)
        return distance > 4
    }

    private func shouldReadAfterKeyUp(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.shift, .command, .option])
        let keyCode = event.keyCode
        if flags.contains(.command), keyCode == 0 { // Command-A
            return true
        }
        if flags.contains(.shift), [123, 124, 125, 126].contains(keyCode) { // Arrow keys
            return true
        }
        return false
    }

    private func currentReadAnchor() -> TranslationSelectionReadAnchor {
        let foreground = NSWorkspace.shared.frontmostApplication
        return TranslationSelectionReadAnchor(
            panelAnchor: NSEvent.mouseLocation,
            accessibilityHitPoint: CGEvent(source: nil)?.location ?? NSEvent.mouseLocation,
            displayGeometries: TranslationScreenCoordinateConverter.currentDisplayGeometries(),
            foregroundApplication: foreground.map {
                TranslationForegroundApplication(
                    processIdentifier: $0.processIdentifier,
                    bundleIdentifier: $0.bundleIdentifier,
                    name: $0.localizedName
                )
            }
        )
    }

    private func scheduleRead(anchor: TranslationSelectionReadAnchor) {
        invalidatePendingRead()
        let readID = UUID()
        pendingReadID = readID

        scheduleReadAttempt(anchor: anchor, readID: readID, attempt: 0)
    }

    private func scheduleReadAttempt(anchor: TranslationSelectionReadAnchor, readID: UUID, attempt: Int) {
        let operation = TranslationSelectionReadOperation()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            guard self.pendingReadID == readID else {
                return
            }

            self.activeRead = operation
            self.readQueue.async { [weak self] in
                guard let self else {
                    return
                }
                let snapshot = self.reader.read(anchor: anchor, operation: operation)
                DispatchQueue.main.async {
                    guard self.pendingReadID == readID else {
                        return
                    }
                    self.activeRead = nil
                    if let snapshot {
                        self.pendingRead = nil
                        self.onSelectionChanged?(snapshot)
                        return
                    }

                    let nextAttempt = attempt + 1
                    if nextAttempt < Self.readRetryDelays.count {
                        self.scheduleReadAttempt(anchor: anchor, readID: readID, attempt: nextAttempt)
                    } else {
                        self.pendingRead = nil
                        self.onSelectionChanged?(nil)
                    }
                }
            }
        }

        pendingRead = workItem
        let delay = Self.readRetryDelays[min(attempt, Self.readRetryDelays.count - 1)]
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func invalidatePendingRead() {
        pendingRead?.cancel()
        pendingRead = nil
        activeRead?.cancel()
        activeRead = nil
        pendingReadID = UUID()
    }
}

private final class TranslationSelectionReader {
    private struct SelectedTextResult {
        let text: String
        let anchor: CGPoint?
    }

    private enum WebAccessibility {
        static let activeElement = "AXActiveElement" as CFString
        static let selectedTextMarkerRange = "AXSelectedTextMarkerRange" as CFString
        static let stringForTextMarkerRange = "AXStringForTextMarkerRange" as CFString
        static let boundsForTextMarkerRange = "AXBoundsForTextMarkerRange" as CFString
    }

    private let maxParentDepth = 8
    private let maxChildSearchDepth = 3
    private let maxChildSearchCount = 80
    private let messagingTimeout: Float = 0.25
    private let browserSelectionReader = TranslationBrowserSelectionReader()

    func read(anchor fallbackAnchor: TranslationSelectionReadAnchor, operation: TranslationSelectionReadOperation) -> TranslationSelectionSnapshot? {
        guard !operation.isCancelled, TranslationAccessibilityPermission.isTrusted else {
            return nil
        }

        if let browserSelection = browserSelectionReader.read(anchor: fallbackAnchor, operation: operation) {
            return browserSelection
        }

        guard !operation.isCancelled else { return nil }
        let candidates = selectionCandidates(anchor: fallbackAnchor, operation: operation)
        for candidate in candidates {
            guard !operation.isCancelled else { return nil }
            if let snapshot = snapshot(from: candidate, fallbackAnchor: fallbackAnchor) {
                return snapshot
            }
        }

        return nil
    }

    private func selectionCandidates(anchor fallbackAnchor: TranslationSelectionReadAnchor, operation: TranslationSelectionReadOperation) -> [AXUIElement] {
        var candidates: [AXUIElement] = []

        if let focusedElement = focusedElement() {
            candidates.append(contentsOf: relatedCandidates(from: focusedElement, operation: operation))
        }

        guard !operation.isCancelled else { return [] }
        if let pointedElement = element(at: fallbackAnchor.accessibilityHitPoint) {
            candidates.append(contentsOf: relatedCandidates(from: pointedElement, operation: operation))
        }

        return candidates
    }

    private func focusedElement() -> AXUIElement? {
        let systemWideElement = AXUIElementCreateSystemWide()
        setMessagingTimeout(for: systemWideElement)
        var focusedElementValue: CFTypeRef?

        guard AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElementValue
        ) == .success,
            let focusedElementValue,
            CFGetTypeID(focusedElementValue) == AXUIElementGetTypeID()
        else {
            return nil
        }

        return (focusedElementValue as! AXUIElement)
    }

    private func relatedCandidates(from element: AXUIElement, operation: TranslationSelectionReadOperation) -> [AXUIElement] {
        var candidates: [AXUIElement] = []
        candidates.append(element)

        let parents = parentChain(from: element, operation: operation)
        candidates.append(contentsOf: parents)

        for base in [element] + parents {
            guard !operation.isCancelled else { return [] }
            if let activeElement = activeElement(in: base) {
                candidates.append(activeElement)
                candidates.append(contentsOf: parentChain(from: activeElement, operation: operation))
            }
        }

        candidates.append(contentsOf: descendantCandidates(from: candidates, operation: operation))
        return candidates
    }

    private func snapshot(from element: AXUIElement, fallbackAnchor: TranslationSelectionReadAnchor) -> TranslationSelectionSnapshot? {
        setMessagingTimeout(for: element)
        guard let selectedText = selectedText(in: element, geometries: fallbackAnchor.displayGeometries) else {
            return nil
        }

        return TranslationSelectionSnapshot(
            text: selectedText.text,
            anchor: selectedText.anchor ?? selectedTextAnchor(in: element, geometries: fallbackAnchor.displayGeometries) ?? fallbackAnchor.panelAnchor,
            appName: appName(for: element, foreground: fallbackAnchor.foregroundApplication)
        )
    }

    private func element(at point: CGPoint) -> AXUIElement? {
        let systemWideElement = AXUIElementCreateSystemWide()
        setMessagingTimeout(for: systemWideElement)
        var elementValue: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            systemWideElement,
            Float(point.x),
            Float(point.y),
            &elementValue
        ) == .success else {
            return nil
        }

        return elementValue
    }

    private func parentChain(from element: AXUIElement, operation: TranslationSelectionReadOperation) -> [AXUIElement] {
        var parents: [AXUIElement] = []
        var currentElement = element

        for _ in 0..<maxParentDepth {
            guard !operation.isCancelled else { break }
            guard let parent = parent(of: currentElement) else {
                break
            }

            parents.append(parent)
            currentElement = parent
        }

        return parents
    }

    private func parent(of element: AXUIElement) -> AXUIElement? {
        setMessagingTimeout(for: element)
        var parentValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXParentAttribute as CFString,
            &parentValue
        ) == .success,
            let parentValue,
            CFGetTypeID(parentValue) == AXUIElementGetTypeID()
        else {
            return nil
        }

        return (parentValue as! AXUIElement)
    }

    private func activeElement(in element: AXUIElement) -> AXUIElement? {
        setMessagingTimeout(for: element)
        var activeElementValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            WebAccessibility.activeElement,
            &activeElementValue
        ) == .success,
            let activeElementValue,
            CFGetTypeID(activeElementValue) == AXUIElementGetTypeID()
        else {
            return nil
        }

        return (activeElementValue as! AXUIElement)
    }

    private func descendantCandidates(from roots: [AXUIElement], operation: TranslationSelectionReadOperation) -> [AXUIElement] {
        var results: [AXUIElement] = []
        var queue = roots.map { (element: $0, depth: 0) }
        var visitedCount = 0

        while !queue.isEmpty,
              visitedCount < maxChildSearchCount,
              !operation.isCancelled {
            let item = queue.removeFirst()
            guard item.depth < maxChildSearchDepth else {
                continue
            }

            for child in children(of: item.element) {
                results.append(child)
                queue.append((element: child, depth: item.depth + 1))
                visitedCount += 1

                if visitedCount >= maxChildSearchCount {
                    break
                }
            }
        }

        return results
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        setMessagingTimeout(for: element)
        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXChildrenAttribute as CFString,
            &childrenValue
        ) == .success,
            let rawChildren = childrenValue as? [Any]
        else {
            return []
        }

        return rawChildren.compactMap { child in
            guard CFGetTypeID(child as CFTypeRef) == AXUIElementGetTypeID() else {
                return nil
            }

            return (child as! AXUIElement)
        }
    }

    private func selectedText(in element: AXUIElement, geometries: [TranslationDisplayGeometry]) -> SelectedTextResult? {
        if let selectedText = selectedTextAttribute(in: element) {
            return SelectedTextResult(text: selectedText, anchor: nil)
        }

        if let selectedText = selectedTextFromRanges(in: element, geometries: geometries) {
            return selectedText
        }

        return selectedTextFromWebMarkerRange(in: element, geometries: geometries)
    }

    private func selectedTextAttribute(in element: AXUIElement) -> String? {
        setMessagingTimeout(for: element)
        var selectedTextValue: CFTypeRef?

        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selectedTextValue
        ) == .success,
            let selectedText = string(from: selectedTextValue)
        else {
            return nil
        }

        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selectedText
    }

    private func selectedTextFromRanges(in element: AXUIElement, geometries: [TranslationDisplayGeometry]) -> SelectedTextResult? {
        setMessagingTimeout(for: element)
        var rangesValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangesAttribute as CFString,
            &rangesValue
        ) == .success,
            let ranges = rangesValue as? [Any],
            !ranges.isEmpty
        else {
            return nil
        }

        var selectedStrings: [String] = []
        var anchor: CGPoint?

        for range in ranges {
            guard CFGetTypeID(range as CFTypeRef) == AXValueGetTypeID() else {
                continue
            }

            if anchor == nil {
                anchor = boundsAnchor(for: range as CFTypeRef, in: element, attribute: kAXBoundsForRangeParameterizedAttribute as CFString, geometries: geometries)
            }

            var stringValue: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                range as CFTypeRef,
                &stringValue
            ) == .success,
                let selectedString = stringValue as? String
            else {
                continue
            }

            let trimmed = selectedString.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                selectedStrings.append(selectedString)
            }
        }

        let text = selectedStrings.joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return SelectedTextResult(text: text, anchor: anchor)
    }

    private func selectedTextFromWebMarkerRange(in element: AXUIElement, geometries: [TranslationDisplayGeometry]) -> SelectedTextResult? {
        setMessagingTimeout(for: element)
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            WebAccessibility.selectedTextMarkerRange,
            &rangeValue
        ) == .success,
            let rangeValue,
            CFGetTypeID(rangeValue) == AXTextMarkerRangeGetTypeID()
        else {
            return nil
        }

        var stringValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            WebAccessibility.stringForTextMarkerRange,
            rangeValue,
            &stringValue
        ) == .success,
            let selectedText = stringValue as? String
        else {
            return nil
        }

        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let anchor = boundsAnchor(
            for: rangeValue,
            in: element,
            attribute: WebAccessibility.boundsForTextMarkerRange,
            geometries: geometries
        )
        return SelectedTextResult(text: selectedText, anchor: anchor)
    }

    private func string(from value: CFTypeRef?) -> String? {
        if let string = value as? String {
            return string
        }

        if let attributedString = value as? NSAttributedString {
            return attributedString.string
        }

        return nil
    }

    private func selectedTextAnchor(in element: AXUIElement, geometries: [TranslationDisplayGeometry]) -> CGPoint? {
        setMessagingTimeout(for: element)
        var selectedRangeValue: CFTypeRef?

        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &selectedRangeValue
        ) == .success,
            let selectedRangeValue
        else {
            return nil
        }

        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            selectedRangeValue,
            &boundsValue
        ) == .success,
            let boundsValue,
            CFGetTypeID(boundsValue) == AXValueGetTypeID()
        else {
            return nil
        }

        let bounds = boundsValue as! AXValue
        var rect = CGRect.zero
        guard AXValueGetValue(bounds, .cgRect, &rect), !rect.isNull, !rect.isEmpty else {
            return nil
        }

        return TranslationScreenCoordinateConverter.appKitAnchor(fromAccessibilityBounds: rect, geometries: geometries)
    }

    private func boundsAnchor(for range: CFTypeRef, in element: AXUIElement, attribute: CFString, geometries: [TranslationDisplayGeometry]) -> CGPoint? {
        setMessagingTimeout(for: element)
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            attribute,
            range,
            &boundsValue
        ) == .success,
            let boundsValue,
            let rect = rect(from: boundsValue),
            !rect.isNull,
            !rect.isEmpty
        else {
            return nil
        }

        return TranslationScreenCoordinateConverter.appKitAnchor(fromAccessibilityBounds: rect, geometries: geometries)
    }

    private func rect(from value: CFTypeRef) -> CGRect? {
        if let nsValue = value as? NSValue {
            return nsValue.rectValue
        }

        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }

        let axValue = value as! AXValue
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else {
            return nil
        }

        return rect
    }

    private func appName(for element: AXUIElement, foreground: TranslationForegroundApplication?) -> String? {
        setMessagingTimeout(for: element)
        var processIdentifier: pid_t = 0
        guard AXUIElementGetPid(element, &processIdentifier) == .success else {
            return nil
        }

        return processIdentifier == foreground?.processIdentifier ? foreground?.name : nil
    }

    private func setMessagingTimeout(for element: AXUIElement) {
        _ = AXUIElementSetMessagingTimeout(element, messagingTimeout)
    }
}

private final class TranslationBrowserSelectionReader {
    private static let chromeBundleIdentifiers: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
        "org.chromium.Chromium"
    ]
    private static let automationTimeoutSeconds = 3
    private static let automationErrorCooldown: TimeInterval = 20

    private var chromeAutomationCooldownUntil: Date?

    func read(anchor: TranslationSelectionReadAnchor, operation: TranslationSelectionReadOperation) -> TranslationSelectionSnapshot? {
        guard let application = anchor.foregroundApplication,
              let bundleIdentifier = application.bundleIdentifier,
              Self.chromeBundleIdentifiers.contains(bundleIdentifier)
        else {
            return nil
        }

        guard !operation.isCancelled, !isChromeAutomationCoolingDown else {
            return nil
        }

        guard let selectedText = selectedTextInChrome(bundleIdentifier: bundleIdentifier, operation: operation) else {
            return nil
        }

        return TranslationSelectionSnapshot(
            text: selectedText,
            anchor: anchor.panelAnchor,
            appName: application.name
        )
    }

    private func selectedTextInChrome(bundleIdentifier: String, operation: TranslationSelectionReadOperation) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", chromeSelectionScript(bundleIdentifier: bundleIdentifier)]

        // The script has its own three-second Apple Event timeout; this also bounds
        // launch and permission waits without blocking the UI or the read queue.
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { [weak operation] in
            operation?.terminateRunningProcess()
        }
        guard let data = operation.run(process), var selectedText = String(data: data, encoding: .utf8) else {
            if !operation.isCancelled {
                startChromeAutomationCooldown()
            }
            return nil
        }

        if selectedText.hasSuffix("\n") {
            selectedText.removeLast()
        }
        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selectedText
    }

    private var isChromeAutomationCoolingDown: Bool {
        guard let chromeAutomationCooldownUntil else {
            return false
        }

        if Date() < chromeAutomationCooldownUntil {
            return true
        }

        self.chromeAutomationCooldownUntil = nil
        return false
    }

    private func startChromeAutomationCooldown() {
        chromeAutomationCooldownUntil = Date().addingTimeInterval(Self.automationErrorCooldown)
    }

    private func chromeSelectionScript(bundleIdentifier: String) -> String {
        #"""
        with timeout of \#(Self.automationTimeoutSeconds) seconds
            tell application id "\#(bundleIdentifier)"
                if not (exists front window) then return ""
                set selectedText to execute active tab of front window javascript "(() => { const selection = window.getSelection(); const text = selection ? selection.toString() : String(); return text.length <= 65536 ? text : String(); })();"
                return selectedText
            end tell
        end timeout
        """#
    }
}
