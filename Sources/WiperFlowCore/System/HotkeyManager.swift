import Foundation
import AppKit
import CoreGraphics
import Carbon.HIToolbox
import IOKit.hid

/// Global macOS hotkey engine matching real Wispr Flow's kernel-level `fn` architecture:
/// - Layer 1: `IOHIDManager` reading physical `AppleVendorTopCase_KeyboardFn` (`page=0xFF, usage=0x03`)
///            and external Consumer Globe (`page=0x0C, usage=0x029D/0x0003`) directly from hardware.
/// - Layer 2: `CGEventTap` at `.cghidEventTap` first (falling back to `.cgSessionEventTap` / `.listenOnly`)
///            so `fn` is intercepted BEFORE HIToolbox/WindowServer emoji/dictation can swallow it.
/// - Layer 3: `NSEvent` global+local monitors only if both hardware layers are unavailable.
///
/// All layers deduplicate cleanly through `triggerKeyDown` so a physical press fires strictly once.
public final class HotkeyManager: @unchecked Sendable {
    public var onStart: ((DictationMode) -> Void)?
    public var onStop: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onSilentCancel: (() -> Void)?
    public var onLatchHandsFree: (() -> Void)?
    public var onRevertLast: (() -> Void)?
    public var onUserEditingKey: (() -> Void)?
    public var onDebugKeyEvent: ((String) -> Void)?

    private static let fnKeyCode: Int64 = 63           // kVK_Function
    private static let globeKeyCode: Int64 = 179       // kVK_Globe (0xB3 on Apple Silicon keyboards)
    private static let rightOptionKeyCode: Int64 = 61  // kVK_RightOption
    private static let rightCommandKeyCode: Int64 = 54 // kVK_RightCommand
    private static let spaceKeyCode: Int64 = 49        // kVK_Space
    private static let escapeKeyCode: Int64 = 53       // kVK_Escape

    // Other known modifier keyCodes to ignore when detecting `.fn` edge changes on `.flagsChanged`.
    private static let otherModifierKeyCodes: Set<Int64> = [54, 55, 56, 57, 58, 59, 60, 61, 62]

    // IOKit device-dependent modifier masks for distinguishing right-side keys.
    private static let deviceRightAltMask: UInt64 = 0x00000040
    private static let deviceRightCmdMask: UInt64 = 0x00000010

    // Exact Wispr Flow timings:
    // - 170ms hold threshold keeps Tap 1 of a double-tap 100% silent (no HUD flash or beep!)
    // - 420ms double-tap window cleanly locks hands-free mode
    // - < 280ms total hold after firing silently cancels as a slightly slow tap
    public static let holdStartDelaySec: TimeInterval = 0.17
    public static let accidentalKeyGuardSec: TimeInterval = 0.18
    public static let doubleTapWindowSec: TimeInterval = 0.42
    public static let quickTapMaxDurationSec: TimeInterval = 0.28

    private let lock = NSLock()
    private var trigger: HotkeyTrigger = .fn
    private var doubleTapEnabled: Bool = true

    private var hidManager: IOHIDManager?
    private var eventTap: CFMachPort?
    private var eventTapDescription: String = "none"
    private var runLoopSource: CFRunLoopSource?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    // Gesture state (protected by `lock`)
    private var isRunning: Bool = false
    private var triggerKeyDown: Bool = false
    private var lastObservedFnFlag: Bool = false
    private var isPendingHold: Bool = false
    private var isRecording: Bool = false
    private var isHandsFree: Bool = false
    private var ignoreNextRelease: Bool = false
    private var activeMode: DictationMode = .dictate
    private var pressTimestamp: CFAbsoluteTime = 0
    private var lastQuickTapUpTimestamp: CFAbsoluteTime = 0
    private var pendingHoldWorkItem: DispatchWorkItem?
    private var holdGeneration: UInt64 = 0

    public var isUsingEventTap: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eventTap != nil
    }

    public var isHIDActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hidManager != nil
    }

    public var isGlobalListenerActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eventTap != nil || hidManager != nil
    }

    public var listenerSummary: String {
        lock.lock()
        defer { lock.unlock() }
        let hid = hidManager != nil ? "IOHID=ON" : "IOHID=OFF"
        let tap = eventTap != nil ? "Tap=\(eventTapDescription)" : "Tap=OFF"
        return "\(hid) \(tap)"
    }

    public init() {}

    deinit {
        stop()
    }

    public func start(trigger: HotkeyTrigger, doubleTapEnabled: Bool = true) {
        stop()

        lock.lock()
        self.trigger = trigger
        self.doubleTapEnabled = doubleTapEnabled
        self.isRunning = true
        self.lastObservedFnFlag = CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
        resetGestureStateLocked()
        lock.unlock()

        let hidOK = (trigger == .fn) ? installHIDManager() : false
        let tapOK = installEventTap()

        if !hidOK && !tapOK {
            DiagnosticLog.write("HotkeyManager fallback to NSEvent monitors (trigger=\(trigger.rawValue))")
            installFallbackMonitors()
        } else {
            DiagnosticLog.write("HotkeyManager started trigger=\(trigger.rawValue) \(listenerSummary)")
        }
    }

    @discardableResult
    public func upgradeToEventTapIfPossible() -> Bool {
        lock.lock()
        let running = isRunning
        let curTrigger = trigger
        let hadTap = eventTap != nil
        let hadHID = hidManager != nil
        lock.unlock()
        guard running else { return false }

        var changed = false
        if curTrigger == .fn && !hadHID {
            if installHIDManager() {
                changed = true
            }
        }
        if !hadTap {
            if installEventTap() {
                changed = true
            }
        }

        if changed {
            lock.lock()
            let gMon = globalMonitor
            let lMon = localMonitor
            globalMonitor = nil
            localMonitor = nil
            lock.unlock()
            if let gMon { NSEvent.removeMonitor(gMon) }
            if let lMon { NSEvent.removeMonitor(lMon) }
            DiagnosticLog.write("HotkeyManager upgraded: \(listenerSummary)")
        }
        return isGlobalListenerActive
    }

    /// Destroys and recreates the CGEventTap + IOHIDManager cleanly (required on macOS after AX is granted
    /// because an earlier `.listenOnly` tap created pre-AX receives ZERO events until recreated!).
    public func recreateListeners() {
        lock.lock()
        let curTrigger = trigger
        let curDouble = doubleTapEnabled
        lock.unlock()
        DiagnosticLog.write("HotkeyManager recreating listeners after permission change")
        start(trigger: curTrigger, doubleTapEnabled: curDouble)
    }

    public func updateTrigger(_ trigger: HotkeyTrigger, doubleTapEnabled: Bool = true) {
        start(trigger: trigger, doubleTapEnabled: doubleTapEnabled)
    }

    public func stop() {
        lock.lock()
        isRunning = false
        pendingHoldWorkItem?.cancel()
        pendingHoldWorkItem = nil
        holdGeneration &+= 1
        resetGestureStateLocked()
        let hid = hidManager
        let tap = eventTap
        let source = runLoopSource
        let gMonitor = globalMonitor
        let lMonitor = localMonitor
        hidManager = nil
        eventTap = nil
        eventTapDescription = "none"
        runLoopSource = nil
        globalMonitor = nil
        localMonitor = nil
        lock.unlock()

        if let hid {
            IOHIDManagerRegisterInputValueCallback(hid, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(hid, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let gMonitor {
            NSEvent.removeMonitor(gMonitor)
        }
        if let lMonitor {
            NSEvent.removeMonitor(lMonitor)
        }
    }

    /// Synchronizes internal state if recording was started/stopped externally (e.g. from HUD or Menu Bar).
    public func syncRecordingState(isRecording: Bool, isHandsFree: Bool = false) {
        lock.lock()
        self.isRecording = isRecording
        self.isHandsFree = isRecording ? isHandsFree : false
        if !isRecording {
            self.isPendingHold = false
            self.pendingHoldWorkItem?.cancel()
            self.pendingHoldWorkItem = nil
            self.holdGeneration &+= 1
            self.ignoreNextRelease = false
        }
        lock.unlock()
    }

    // MARK: - Layer 1: IOHIDManager (Kernel Hardware Fn / Globe Key)

    @discardableResult
    private func installHIDManager() -> Bool {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard],
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keypad],
            [kIOHIDDeviceUsagePageKey: 0xFF, kIOHIDDeviceUsageKey: 0x03],
            [kIOHIDDeviceUsagePageKey: kHIDPage_Consumer, kIOHIDDeviceUsageKey: 0x01]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let hm = Unmanaged<HotkeyManager>.fromOpaque(context).takeUnretainedValue()
            let element = IOHIDValueGetElement(value)
            let page = IOHIDElementGetUsagePage(element)
            let usage = IOHIDElementGetUsage(element)

            let isFnTopCase = (page == 0x00FF && usage == 0x0003)
            let isConsumerGlobe = (page == 0x000C && (usage == 0x029D || usage == 0x0003))
            guard isFnTopCase || isConsumerGlobe else { return }

            let isDown = IOHIDValueGetIntegerValue(value) != 0
            let flags = CGEventSource.flagsState(.combinedSessionState)
            hm.handleFnPhysicalEdge(isDown: isDown, flags: flags, source: String(format: "IOHID(0x%X:0x%X)", page, usage))
        }, refcon)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            DiagnosticLog.write("IOHIDManagerOpen failed code=\(result)")
            return false
        }

        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.count ?? 0
        lock.lock()
        self.hidManager = manager
        lock.unlock()
        DiagnosticLog.write("IOHIDManagerOpen OK devices=\(devices)")
        return true
    }

    // MARK: - Layer 2: CGEventTap (.cghidEventTap first -> .cgSessionEventTap -> .listenOnly)

    @discardableResult
    private func installEventTap() -> Bool {
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
            manager.handleCGEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        let candidates: [(CGEventTapLocation, CGEventTapOptions, String)] = [
            (.cghidEventTap, .defaultTap, "HID/default"),
            (.cgSessionEventTap, .defaultTap, "Session/default"),
            (.cghidEventTap, .listenOnly, "HID/listen"),
            (.cgSessionEventTap, .listenOnly, "Session/listen")
        ]

        var chosenTap: CFMachPort?
        var chosenDesc = "none"
        for (loc, opts, desc) in candidates {
            if let t = CGEvent.tapCreate(
                tap: loc,
                place: .headInsertEventTap,
                options: opts,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: refcon
            ) {
                chosenTap = t
                chosenDesc = desc
                break
            }
        }

        guard let tap = chosenTap else {
            DiagnosticLog.write("CGEvent.tapCreate returned nil for all candidates (AX=\(AXIsProcessTrusted()) Listen=\(CGPreflightListenEventAccess()))")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        lock.lock()
        self.eventTap = tap
        self.eventTapDescription = chosenDesc
        self.runLoopSource = source
        lock.unlock()
        DiagnosticLog.write("CGEventTap OK mode=\(chosenDesc)")
        return true
    }

    private func installFallbackMonitors() {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]
        let gMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleNSEvent(event)
        }
        let lMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleNSEvent(event)
            return event
        }
        lock.lock()
        self.globalMonitor = gMonitor
        self.localMonitor = lMonitor
        lock.unlock()
    }

    // MARK: - Event Dispatch

    private func handleCGEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = eventTap
            lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                DiagnosticLog.write("CGEventTap re-enabled after timeout/userInput")
            }
            return
        }

        // Ignore synthetic events posted by TextInjector.
        if event.getIntegerValueField(.eventSourceUserData) == TextInjector.syntheticEventTag {
            return
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        switch type {
        case .flagsChanged:
            handleFlagsChanged(keyCode: keyCode, flags: flags, source: "CGEventTap(kc=\(keyCode))")
        case .keyDown:
            handleKeyDown(keyCode: keyCode, flags: flags, isAutoRepeat: isAutoRepeat)
        case .keyUp:
            handleKeyUp(keyCode: keyCode, flags: flags)
        default:
            break
        }
    }

    private func handleNSEvent(_ event: NSEvent) {
        if let cgEvent = event.cgEvent,
           cgEvent.getIntegerValueField(.eventSourceUserData) == TextInjector.syntheticEventTag {
            return
        }
        let keyCode = Int64(event.keyCode)
        var flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
        if event.modifierFlags.contains(.function) {
            flags.insert(.maskSecondaryFn)
        }

        switch event.type {
        case .flagsChanged:
            handleFlagsChanged(keyCode: keyCode, flags: flags, source: "NSEvent(kc=\(keyCode))")
        case .keyDown:
            handleKeyDown(keyCode: keyCode, flags: flags, isAutoRepeat: event.isARepeat)
        case .keyUp:
            handleKeyUp(keyCode: keyCode, flags: flags)
        default:
            break
        }
    }

    // Internal test hooks for deterministic state-machine verification.
    func _testSimulateTriggerDown(flags: CGEventFlags = .maskSecondaryFn, trigger: HotkeyTrigger = .fn) {
        lock.lock()
        isRunning = true
        self.trigger = trigger
        self.doubleTapEnabled = true
        lock.unlock()
        handleModifierTriggerDown(flags: flags, trigger: trigger)
    }

    func _testSimulateTriggerUp() {
        handleModifierTriggerUp()
    }

    func _testSimulateFnEdge(isDown: Bool, flags: CGEventFlags = .maskSecondaryFn, source: String = "test") {
        lock.lock()
        isRunning = true
        self.trigger = .fn
        self.doubleTapEnabled = true
        lock.unlock()
        handleFnPhysicalEdge(isDown: isDown, flags: flags, source: source)
    }

    func _testFirePendingHoldNow() {
        lock.lock()
        let gen = holdGeneration
        pendingHoldWorkItem?.cancel()
        pendingHoldWorkItem = nil
        lock.unlock()
        firePendingHold(generation: gen)
    }

    var _testState: (isRecording: Bool, isHandsFree: Bool, isPendingHold: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (isRecording, isHandsFree, isPendingHold)
    }

    // MARK: - Unified Physical Fn Edge Handler (Deduplicated across IOHID + CGEventTap + NSEvent)

    private func handleFnPhysicalEdge(isDown: Bool, flags: CGEventFlags, source: String) {
        lock.lock()
        guard isRunning, trigger == .fn else {
            lock.unlock()
            return
        }
        lastObservedFnFlag = isDown
        lock.unlock()

        let debugMsg = "fn \(isDown ? "↓" : "↑") (\(source))"
        if let cb = onDebugKeyEvent {
            DispatchQueue.main.async { cb(debugMsg) }
        }
        DiagnosticLog.write("FN \(isDown ? "DOWN" : "UP") src=\(source)")

        if isDown {
            handleModifierTriggerDown(flags: flags, trigger: .fn)
        } else {
            handleModifierTriggerUp()
        }
    }

    // MARK: - Modifier Key Handling (Fn / Right Option / Right Command)

    private func handleFlagsChanged(keyCode: Int64, flags: CGEventFlags, source: String) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        let currentTrigger = trigger
        let prevFn = lastObservedFnFlag
        lock.unlock()

        switch currentTrigger {
        case .fn:
            let isExplicitFn = (keyCode == Self.fnKeyCode || keyCode == Self.globeKeyCode)
            let isOtherModifier = Self.otherModifierKeyCodes.contains(keyCode)
            let isDown = flags.contains(.maskSecondaryFn)

            // Fire on explicit Fn/Globe keyCode OR any non-modifier-keyCode Fn flag edge transition.
            if isExplicitFn || (!isOtherModifier && isDown != prevFn) {
                handleFnPhysicalEdge(isDown: isDown, flags: flags, source: source)
            }

        case .rightOption:
            guard keyCode == Self.rightOptionKeyCode else { return }
            let isDown = (flags.rawValue & Self.deviceRightAltMask) != 0 ||
                (flags.contains(.maskAlternate) && !triggerKeyDown)
            if isDown && !triggerKeyDown {
                handleModifierTriggerDown(flags: flags, trigger: .rightOption)
            } else if !isDown && triggerKeyDown {
                handleModifierTriggerUp()
            }

        case .rightCommand:
            guard keyCode == Self.rightCommandKeyCode else { return }
            let isDown = (flags.rawValue & Self.deviceRightCmdMask) != 0 ||
                (flags.contains(.maskCommand) && !triggerKeyDown)
            if isDown && !triggerKeyDown {
                handleModifierTriggerDown(flags: flags, trigger: .rightCommand)
            } else if !isDown && triggerKeyDown {
                handleModifierTriggerUp()
            }

        case .optionSpace:
            return
        }
    }

    private func handleModifierTriggerDown(flags: CGEventFlags, trigger: HotkeyTrigger) {
        let now = CFAbsoluteTimeGetCurrent()

        lock.lock()
        // Deduplicates simultaneous IOHID + CGEventTap events for the same physical press.
        if triggerKeyDown {
            lock.unlock()
            return
        }
        triggerKeyDown = true

        // If already recording in hands-free mode, tapping the trigger stops & pastes.
        if isRecording && isHandsFree {
            isRecording = false
            isHandsFree = false
            ignoreNextRelease = true
            let stopCb = onStop
            lock.unlock()
            DiagnosticLog.write("GESTURE=HANDS_FREE_STOP")
            dispatchCallback(stopCb)
            return
        }

        // Cmd + Fn toggles hands-free immediately (FreeFlow parity).
        if trigger == .fn && flags.contains(.maskCommand) {
            let mode = resolveMode(flags: flags, trigger: trigger)
            activeMode = mode
            isPendingHold = false
            pendingHoldWorkItem?.cancel()
            pendingHoldWorkItem = nil
            holdGeneration &+= 1
            ignoreNextRelease = true

            if isRecording {
                isRecording = false
                isHandsFree = false
                let stopCb = onStop
                lock.unlock()
                DiagnosticLog.write("GESTURE=CMD_FN_STOP")
                dispatchCallback(stopCb)
            } else {
                isRecording = true
                isHandsFree = true
                let startCb = onStart
                let latchCb = onLatchHandsFree
                lock.unlock()
                DiagnosticLog.write("GESTURE=CMD_FN_START mode=\(mode.rawValue)")
                dispatchCallback {
                    startCb?(mode)
                    latchCb?()
                }
            }
            return
        }

        // Double-tap hands-free check.
        let sinceLastTap = now - lastQuickTapUpTimestamp
        if doubleTapEnabled && sinceLastTap > 0 && sinceLastTap < Self.doubleTapWindowSec {
            lastQuickTapUpTimestamp = 0
            let mode = resolveMode(flags: flags, trigger: trigger)
            activeMode = mode
            isPendingHold = false
            pendingHoldWorkItem?.cancel()
            pendingHoldWorkItem = nil
            holdGeneration &+= 1
            isRecording = true
            isHandsFree = true
            ignoreNextRelease = true
            let startCb = onStart
            let latchCb = onLatchHandsFree
            lock.unlock()
            DiagnosticLog.write("GESTURE=DOUBLE_TAP_LOCK mode=\(mode.rawValue) dt=\(Int(sinceLastTap * 1000))ms")
            dispatchCallback {
                startCb?(mode)
                latchCb?()
            }
            return
        }

        // Push-to-talk hold with 170ms silent tap threshold.
        let mode = resolveMode(flags: flags, trigger: trigger)
        activeMode = mode
        pressTimestamp = now
        ignoreNextRelease = false
        isPendingHold = true
        holdGeneration &+= 1
        let gen = holdGeneration

        pendingHoldWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.firePendingHold(generation: gen)
        }
        pendingHoldWorkItem = work
        lock.unlock()

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdStartDelaySec, execute: work)
    }

    private func firePendingHold(generation: UInt64) {
        lock.lock()
        guard isRunning, holdGeneration == generation, isPendingHold, triggerKeyDown, !isRecording else {
            lock.unlock()
            return
        }
        isPendingHold = false
        isRecording = true
        isHandsFree = false
        let mode = activeMode
        let startCb = onStart
        lock.unlock()

        DiagnosticLog.write("GESTURE=HOLD_START mode=\(mode.rawValue)")
        dispatchCallback { startCb?(mode) }
    }

    private func handleModifierTriggerUp() {
        let now = CFAbsoluteTimeGetCurrent()

        lock.lock()
        guard triggerKeyDown else {
            lock.unlock()
            return
        }
        triggerKeyDown = false

        if ignoreNextRelease {
            ignoreNextRelease = false
            lock.unlock()
            return
        }

        // If latched into hands-free via double-tap or Fn+Space, keep recording on release!
        if isRecording && isHandsFree {
            lock.unlock()
            return
        }

        let heldDuration = now - pressTimestamp

        if isPendingHold {
            isPendingHold = false
            pendingHoldWorkItem?.cancel()
            pendingHoldWorkItem = nil
            holdGeneration &+= 1
            if heldDuration < Self.quickTapMaxDurationSec {
                lastQuickTapUpTimestamp = now
            }
            lock.unlock()
            DiagnosticLog.write("GESTURE=QUICK_TAP heldMs=\(Int(heldDuration * 1000))")
            return
        }

        if isRecording {
            isRecording = false
            isHandsFree = false
            if heldDuration < Self.quickTapMaxDurationSec {
                lastQuickTapUpTimestamp = now
                let silentCb = onSilentCancel ?? onCancel
                lock.unlock()
                DiagnosticLog.write("GESTURE=SILENT_CANCEL heldMs=\(Int(heldDuration * 1000))")
                dispatchCallback(silentCb)
            } else {
                let stopCb = onStop
                lock.unlock()
                DiagnosticLog.write("GESTURE=HOLD_STOP heldMs=\(Int(heldDuration * 1000))")
                dispatchCallback(stopCb)
            }
            return
        }

        lock.unlock()
    }

    // MARK: - Key Down / Up Handling

    private func handleKeyDown(keyCode: Int64, flags: CGEventFlags, isAutoRepeat: Bool) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        let currentTrigger = trigger
        let currentlyRecording = isRecording
        let editingCb = onUserEditingKey
        lock.unlock()

        // Clear consecutive-dictation spacing memory when the user hits Enter/Tab/Delete/Esc/Cmd+A/X/Z while idle.
        // Synthetic TextInjector events are already filtered out before handleKeyDown runs.
        if !currentlyRecording && !isAutoRepeat {
            let isNavEditKey = (keyCode == 36 || keyCode == 76 || keyCode == 48 || keyCode == 51 || keyCode == 117 || keyCode == 53)
            let isCmdEditKey = flags.contains(.maskCommand) && (keyCode == 0 || keyCode == 7 || keyCode == 6)
            if isNavEditKey || isCmdEditKey {
                dispatchCallback(editingCb)
            }
        }

        if keyCode == Self.escapeKeyCode && !isAutoRepeat {
            lock.lock()
            if isRecording || isPendingHold {
                let wasRecording = isRecording
                isRecording = false
                isHandsFree = false
                isPendingHold = false
                pendingHoldWorkItem?.cancel()
                pendingHoldWorkItem = nil
                holdGeneration &+= 1
                ignoreNextRelease = triggerKeyDown
                let cancelCb = onCancel
                lock.unlock()
                if wasRecording {
                    DiagnosticLog.write("GESTURE=ESC_CANCEL")
                    dispatchCallback(cancelCb)
                }
                return
            }
            lock.unlock()
        }

        if currentTrigger == .optionSpace && keyCode == Self.spaceKeyCode && !isAutoRepeat {
            if flags.contains(.maskAlternate) {
                lock.lock()
                if isRecording {
                    isRecording = false
                    isHandsFree = false
                    let stopCb = onStop
                    lock.unlock()
                    dispatchCallback(stopCb)
                } else {
                    let mode: DictationMode = flags.contains(.maskShift) ? .translate : .dictate
                    activeMode = mode
                    isRecording = true
                    isHandsFree = true
                    let startCb = onStart
                    let latchCb = onLatchHandsFree
                    lock.unlock()
                    dispatchCallback {
                        startCb?(mode)
                        latchCb?()
                    }
                }
                return
            }
        }

        if currentTrigger != .optionSpace && !isAutoRepeat {
            lock.lock()
            guard triggerKeyDown else {
                lock.unlock()
                return
            }

            if keyCode == Self.spaceKeyCode {
                if isRecording {
                    if !isHandsFree {
                        isHandsFree = true
                        ignoreNextRelease = true
                        let latchCb = onLatchHandsFree
                        lock.unlock()
                        DiagnosticLog.write("GESTURE=FN_SPACE_LATCH")
                        dispatchCallback(latchCb)
                        return
                    }
                    lock.unlock()
                    return
                } else if isPendingHold {
                    isPendingHold = false
                    pendingHoldWorkItem?.cancel()
                    pendingHoldWorkItem = nil
                    holdGeneration &+= 1
                    isRecording = true
                    isHandsFree = true
                    ignoreNextRelease = true
                    let mode = activeMode
                    let startCb = onStart
                    let latchCb = onLatchHandsFree
                    lock.unlock()
                    DiagnosticLog.write("GESTURE=FN_SPACE_START")
                    dispatchCallback {
                        startCb?(mode)
                        latchCb?()
                    }
                    return
                }
                lock.unlock()
                return
            }

            let elapsed = CFAbsoluteTimeGetCurrent() - pressTimestamp
            if elapsed < Self.accidentalKeyGuardSec && !isHandsFree {
                let wasRecording = isRecording
                isPendingHold = false
                isRecording = false
                pendingHoldWorkItem?.cancel()
                pendingHoldWorkItem = nil
                holdGeneration &+= 1
                ignoreNextRelease = true
                lastQuickTapUpTimestamp = 0
                let silentCb = onSilentCancel ?? onCancel
                lock.unlock()
                if wasRecording {
                    dispatchCallback(silentCb)
                }
                return
            }

            lock.unlock()
        }
    }

    private func handleKeyUp(keyCode: Int64, flags: CGEventFlags) {
        _ = keyCode
        _ = flags
    }

    // MARK: - Helpers

    private func resolveMode(flags: CGEventFlags, trigger: HotkeyTrigger) -> DictationMode {
        if flags.contains(.maskShift) {
            return .translate
        }
        if trigger != .rightOption && trigger != .optionSpace && flags.contains(.maskAlternate) {
            return .edit
        }
        return .dictate
    }

    private func resetGestureStateLocked() {
        triggerKeyDown = false
        isPendingHold = false
        isRecording = false
        isHandsFree = false
        ignoreNextRelease = false
        activeMode = .dictate
        pressTimestamp = 0
        lastQuickTapUpTimestamp = 0
        pendingHoldWorkItem?.cancel()
        pendingHoldWorkItem = nil
        holdGeneration &+= 1
    }

    private func dispatchCallback(_ block: (() -> Void)?) {
        guard let block else { return }
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
