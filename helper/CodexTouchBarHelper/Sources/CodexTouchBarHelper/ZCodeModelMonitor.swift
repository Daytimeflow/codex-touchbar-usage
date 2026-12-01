import ApplicationServices
import AppKit
import CodexTouchBarCore
import CoreFoundation
import Foundation

@MainActor
final class ZCodeModelMonitor {
    private static let permissionLock = NSLock()
    private static var didRequestPermission = false

    private let onChange: (ZCodeModelSelection?) -> Void
    private var generation: UInt64 = 0
    private var isRunning = false
    private var worker: ZCodeAXMonitorWorker?
    private var lastSelection: ZCodeModelSelection?
    private var hasDelivered = false

    init(onChange: @escaping (ZCodeModelSelection?) -> Void) {
        self.onChange = onChange
    }

    func start() {
        guard !isRunning else { return }
        generation &+= 1
        let currentGeneration = generation
        lastSelection = nil
        hasDelivered = false

        guard AXIsProcessTrusted() else {
            Self.requestPermissionOnce()
            deliver(nil)
            return
        }
        guard let application = NSWorkspace.shared.frontmostApplication,
              application.bundleIdentifier == "dev.zcode.app", !application.isTerminated else {
            deliver(nil)
            return
        }

        isRunning = true
        let worker = ZCodeAXMonitorWorker(pid: application.processIdentifier) { [weak self] selection in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning, self.generation == currentGeneration else { return }
                self.deliver(selection)
            }
        }
        self.worker = worker
        worker.start()
    }

    func stop() {
        generation &+= 1
        isRunning = false
        worker?.stop()
        worker = nil
    }

    private func deliver(_ selection: ZCodeModelSelection?) {
        guard !hasDelivered || selection != lastSelection else { return }
        hasDelivered = true
        lastSelection = selection
        onChange(selection)
    }

    private static func requestPermissionOnce() {
        permissionLock.lock()
        defer { permissionLock.unlock() }
        guard !didRequestPermission else { return }
        didRequestPermission = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

private final class ZCodeAXMonitorWorker {
    private static let lifecycleQueue = DispatchQueue(label: "com.local.codex-touchbar-helper.zcode-model-monitor", qos: .utility)
    private static let messagingTimeout: Float = 0.12
    private static let scanTimeLimit: CFTimeInterval = 0.55
    private static let scanNodeLimit = 80

    private enum PopupRead {
        case selection(ZCodeModelSelection)
        case invalid
        case ambiguous
        case failed
    }

    private enum AXReadFailure: Equatable {
        case none
        case timedOut
        case invalidElement
        case stopped
    }

    private let pid: pid_t
    private let onSelection: (ZCodeModelSelection?) -> Void
    private let stateLock = NSLock()
    private var stopped = false
    private var runLoop: CFRunLoop?

    // The following state is owned by the worker thread.
    private var applicationElement: AXUIElement?
    private var observer: AXObserver?
    private var pickerElement: AXUIElement?
    private var needsScan = true
    private var needsPickerRead = false

    init(pid: pid_t, onSelection: @escaping (ZCodeModelSelection?) -> Void) {
        self.pid = pid
        self.onSelection = onSelection
    }

    func start() {
        Self.lifecycleQueue.async { [self] in run() }
    }

    func stop() {
        stateLock.lock()
        stopped = true
        let loop = runLoop
        stateLock.unlock()
        if let loop {
            CFRunLoopStop(loop)
            CFRunLoopWakeUp(loop)
        }
    }

    fileprivate func receive(notification: String, element: AXUIElement) {
        guard isActive else { return }
        if notification == (kAXFocusedUIElementChangedNotification as String) {
            needsScan = true
        } else if notification == (kAXValueChangedNotification as String)
                    || notification == (kAXTitleChangedNotification as String) {
            if let pickerElement, CFEqual(element, pickerElement) {
                needsPickerRead = true
            }
        } else if notification == (kAXUIElementDestroyedNotification as String) {
            if let pickerElement, CFEqual(element, pickerElement) {
                setPicker(nil)
                needsScan = true
            }
        }
    }

    private var isActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !stopped
    }

    private func run() {
        guard isActive else { return }
        let loop = CFRunLoopGetCurrent()
        stateLock.lock()
        guard !stopped else {
            stateLock.unlock()
            return
        }
        runLoop = loop
        stateLock.unlock()
        defer {
            stateLock.lock()
            runLoop = nil
            stateLock.unlock()
        }

        // Keep the fallback wait asleep even when AXObserverCreate fails.
        var sourceContext = CFRunLoopSourceContext(
            version: 0, info: nil, retain: nil, release: nil, copyDescription: nil,
            equal: nil, hash: nil, schedule: nil, cancel: nil, perform: { _ in }
        )
        guard let keepAliveSource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &sourceContext) else {
            publish(nil)
            return
        }
        CFRunLoopAddSource(loop, keepAliveSource, .defaultMode)
        defer {
            CFRunLoopRemoveSource(loop, keepAliveSource, .defaultMode)
            CFRunLoopSourceInvalidate(keepAliveSource)
        }
        guard isActive else { return }

        let app = AXUIElementCreateApplication(pid)
        applicationElement = app
        setShortTimeout(on: app)
        var createdObserver: AXObserver?
        if isActive, AXObserverCreate(pid, zcodeAXObserverCallback, &createdObserver) == .success,
           let createdObserver {
            observer = createdObserver
            CFRunLoopAddSource(loop, AXObserverGetRunLoopSource(createdObserver), .defaultMode)
            if isActive {
                _ = AXObserverAddNotification(createdObserver, app, kAXFocusedUIElementChangedNotification as CFString,
                                              Unmanaged.passUnretained(self).toOpaque())
            }
        }

        var nextFallback = CFAbsoluteTimeGetCurrent() + 0.5
        var nextScanRetry = CFAbsoluteTimeGetCurrent()
        while isActive {
            if !needsScan && !needsPickerRead {
                let now = CFAbsoluteTimeGetCurrent()
                let nextWake = pickerElement == nil ? nextScanRetry : nextFallback
                _ = CFRunLoopRunInMode(.defaultMode, max(0, nextWake - now), true)
            }
            guard isActive else { break }

            if needsScan {
                needsScan = false
                guard isZCodeForeground else {
                    publish(nil)
                    setPicker(nil)
                    nextScanRetry = CFAbsoluteTimeGetCurrent() + 2
                    continue
                }
                let found = findPicker(in: app)
                guard isActive else { break }
                setPicker(found?.element)
                publish(found?.selection)
                needsPickerRead = false
                nextFallback = CFAbsoluteTimeGetCurrent() + 0.5
                nextScanRetry = CFAbsoluteTimeGetCurrent() + 2
            } else if needsPickerRead {
                needsPickerRead = false
                if isZCodeForeground, !refreshCachedPicker() {
                    nextScanRetry = CFAbsoluteTimeGetCurrent() + 2
                }
                nextFallback = CFAbsoluteTimeGetCurrent() + 0.5
            }

            let now = CFAbsoluteTimeGetCurrent()
            if pickerElement != nil, now >= nextFallback {
                nextFallback = now + 0.5
                // Fallback reads only the already-cached popup label; it never walks the window tree.
                if isZCodeForeground, pickerElement != nil {
                    if !refreshCachedPicker() { nextScanRetry = now + 2 }
                }
            }
            if pickerElement == nil, now >= nextScanRetry {
                nextScanRetry = now + 2
                if isZCodeForeground {
                    let found = findPicker(in: app)
                    guard isActive else { break }
                    setPicker(found?.element)
                    publish(found?.selection)
                    nextFallback = CFAbsoluteTimeGetCurrent() + 0.5
                }
            }
        }

        removePickerNotifications()
        if let observer {
            if let app = applicationElement {
                _ = AXObserverRemoveNotification(observer, app, kAXFocusedUIElementChangedNotification as CFString)
            }
            CFRunLoopRemoveSource(loop, AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        applicationElement = nil
    }

    private var isZCodeForeground: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func findPicker(in app: AXUIElement) -> (element: AXUIElement, selection: ZCodeModelSelection)? {
        guard isActive else { return nil }
        let started = CFAbsoluteTimeGetCurrent()
        var examined = 0
        defer {
            if ProcessInfo.processInfo.environment["CODEX_TOUCHBAR_SELECTION_DEBUG"] == "1" {
                fputs("Model picker scan: nodes=\(examined) duration=\(CFAbsoluteTimeGetCurrent() - started)\n", stderr)
            }
        }
        let deadline = CFAbsoluteTimeGetCurrent() + Self.scanTimeLimit
        var failure = AXReadFailure.none
        var current = copyElement(kAXFocusedUIElementAttribute as CFString, from: app, deadline: deadline,
                                  failure: &failure)
        guard failure == .none else { return nil }
        var window: AXUIElement?
        for _ in 0..<24 {
            guard isActive else { return nil }
            examined += 1
            guard let element = current else { break }
            guard !deadlinePassed(deadline) else { return nil }
            guard let role = copyString(kAXRoleAttribute as CFString, from: element, deadline: deadline,
                                        failure: &failure), failure == .none else { return nil }
            if role == (kAXPopUpButtonRole as String) {
                switch readPopupLabel(from: element, deadline: deadline, failure: &failure) {
                case .selection(let selection): return (element, selection)
                case .ambiguous, .failed: return nil
                case .invalid: break
                }
            }
            if role == (kAXWindowRole as String) {
                window = element
                break
            }
            current = copyElement(kAXParentAttribute as CFString, from: element, deadline: deadline,
                                  failure: &failure)
            if failure != .none { return nil }
        }

        if window == nil {
            window = copyElement(kAXFocusedWindowAttribute as CFString, from: app, deadline: deadline,
                                 failure: &failure)
        }
        guard let window, failure == .none else { return nil }

        var stack = [window]
        var visited = 0
        while let element = stack.popLast() {
            guard isActive, visited < Self.scanNodeLimit, !deadlinePassed(deadline), failure == .none else { return nil }
            visited += 1
            examined += 1
            guard let role = copyString(kAXRoleAttribute as CFString, from: element, deadline: deadline,
                                        failure: &failure), failure == .none else { return nil }
            if role == (kAXPopUpButtonRole as String) {
                switch readPopupLabel(from: element, deadline: deadline, failure: &failure) {
                case .selection(let selection): return (element, selection)
                case .ambiguous, .failed: return nil
                case .invalid: break
                }
            }
            guard let children = copyElements(kAXChildrenAttribute as CFString, from: element,
                                               deadline: deadline, failure: &failure), failure == .none else { return nil }
            let available = Self.scanNodeLimit - visited
            let childBudget = min(children.count, available)
            let pendingBudget = available - childBudget
            if stack.count > pendingBudget { stack.removeFirst(stack.count - pendingBudget) }
            if childBudget > 0 { stack.append(contentsOf: children.suffix(childBudget)) }
        }
        return nil
    }

    @discardableResult
    private func refreshCachedPicker() -> Bool {
        guard isActive else { return false }
        guard let pickerElement else {
            publish(nil)
            return false
        }
        let deadline = CFAbsoluteTimeGetCurrent() + 0.5
        var failure = AXReadFailure.none
        let result = readPopupLabel(from: pickerElement, deadline: deadline, failure: &failure)
        guard isActive else { return false }
        switch result {
        case .selection(let selection):
            publish(selection)
            return true
        case .invalid, .ambiguous, .failed:
            publish(nil)
            setPicker(nil)
            needsScan = true
            return false
        }
    }

    private func readPopupLabel(from element: AXUIElement, deadline: CFAbsoluteTime,
                                failure: inout AXReadFailure) -> PopupRead {
        var parsed: [ZCodeModelSelection] = []
        for attribute in [kAXTitleAttribute as CFString, kAXDescriptionAttribute as CFString,
                          kAXValueAttribute as CFString] {
            guard isActive else { failure = .stopped; return .failed }
            guard !deadlinePassed(deadline) else { failure = .timedOut; return .failed }
            guard let value = copyString(attribute, from: element, deadline: deadline, failure: &failure) else {
                if failure != .none { return .failed }
                continue
            }
            if let selection = ZCodeModelSelection.parseControlLabel(value), !parsed.contains(selection) {
                parsed.append(selection)
            }
        }
        if parsed.count == 1, let selection = parsed.first { return .selection(selection) }
        return parsed.isEmpty ? .invalid : .ambiguous
    }

    private func copyString(_ attribute: CFString, from element: AXUIElement, deadline: CFAbsoluteTime,
                           failure: inout AXReadFailure) -> String? {
        guard !deadlinePassed(deadline) else { failure = .timedOut; return nil }
        guard let value = copyValue(attribute, from: element, failure: &failure) else { return nil }
        guard !deadlinePassed(deadline) else { failure = .timedOut; return nil }
        return value as? String
    }

    private func copyElement(_ attribute: CFString, from element: AXUIElement, deadline: CFAbsoluteTime,
                             failure: inout AXReadFailure) -> AXUIElement? {
        guard !deadlinePassed(deadline) else { failure = .timedOut; return nil }
        guard let value = copyValue(attribute, from: element, failure: &failure) else { return nil }
        guard !deadlinePassed(deadline) else { failure = .timedOut; return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func copyElements(_ attribute: CFString, from element: AXUIElement, deadline: CFAbsoluteTime,
                              failure: inout AXReadFailure) -> [AXUIElement]? {
        guard !deadlinePassed(deadline) else { failure = .timedOut; return nil }
        guard let value = copyValue(attribute, from: element, failure: &failure) else {
            return failure == .none ? [] : nil
        }
        guard !deadlinePassed(deadline) else { failure = .timedOut; return nil }
        let children = value as? [AXUIElement] ?? []
        return Array(children.suffix(Self.scanNodeLimit))
    }

    private func copyValue(_ attribute: CFString, from element: AXUIElement,
                           failure: inout AXReadFailure) -> CFTypeRef? {
        guard isActive else { failure = .stopped; return nil }
        setShortTimeout(on: element)
        guard isActive else { failure = .stopped; return nil }
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard isActive else { failure = .stopped; return nil }
        if error == .cannotComplete {
            failure = .timedOut
        } else if error == .invalidUIElement {
            failure = .invalidElement
        }
        return error == .success ? value : nil
    }

    private func setPicker(_ element: AXUIElement?) {
        if let previous = pickerElement, let element, CFEqual(previous, element) { return }
        if let previous = pickerElement {
            removePickerNotifications(from: previous)
        }
        pickerElement = element
        guard isActive, let element, let observer else { return }
        for notification in [kAXValueChangedNotification, kAXTitleChangedNotification, kAXUIElementDestroyedNotification] {
            guard isActive else { return }
            _ = AXObserverAddNotification(observer, element, notification as CFString,
                                          Unmanaged.passUnretained(self).toOpaque())
        }
    }

    private func removePickerNotifications() {
        if let pickerElement { removePickerNotifications(from: pickerElement) }
        pickerElement = nil
    }

    private func removePickerNotifications(from element: AXUIElement) {
        guard let observer else { return }
        for notification in [kAXValueChangedNotification, kAXTitleChangedNotification, kAXUIElementDestroyedNotification] {
            _ = AXObserverRemoveNotification(observer, element, notification as CFString)
        }
    }

    private func publish(_ selection: ZCodeModelSelection?) {
        guard isActive else { return }
        onSelection(selection)
    }

    private func setShortTimeout(on element: AXUIElement) {
        guard isActive else { return }
        _ = AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
    }

    private func deadlinePassed(_ deadline: CFAbsoluteTime) -> Bool {
        if CFAbsoluteTimeGetCurrent() <= deadline { return false }
        return true
    }
}

private func zcodeAXObserverCallback(_ observer: AXObserver, _ element: AXUIElement,
                                    _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let worker = Unmanaged<ZCodeAXMonitorWorker>.fromOpaque(refcon).takeUnretainedValue()
    worker.receive(notification: notification as String, element: element)
}
