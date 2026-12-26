import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

public final class AppContextService: Sendable {
    public static let shared = AppContextService()

    private static let totalBudgetSeconds: CFAbsoluteTime = 0.145
    private static let maxSurroundingCharacters = 1200
    private static let maxOCRCharacters = 500

    private static let browserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "company.thebrowser.browser",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        "com.microsoft.edgemac",
        "com.vivaldi.vivaldi",
        "com.kagi.kagimacos"
    ]

    public init() {}

    public func captureSnapshot(ocrFallback: Bool = false) -> AppContextSnapshot {
        let deadline = CFAbsoluteTimeGetCurrent() + Self.totalBudgetSeconds

        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            return .empty
        }

        let appName = frontApp.localizedName ?? ""
        let bundleID = frontApp.bundleIdentifier ?? ""
        let pid = frontApp.processIdentifier

        var windowTitle = ""
        var selectedText = ""
        var surroundingText = ""
        var charBeforeCaret: String? = nil
        var browserURL: String? = nil
        var ocrHint: String? = nil

        if AXIsProcessTrusted(), pid > 0 {
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.06)

            if hasBudget(until: deadline),
               let windowElement = copyElement(from: appElement, attribute: kAXFocusedWindowAttribute as CFString) {
                AXUIElementSetMessagingTimeout(windowElement, 0.05)

                if let title = copyString(from: windowElement, attribute: kAXTitleAttribute as CFString) {
                    windowTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                }

                if hasBudget(until: deadline),
                   Self.browserBundleIDs.contains(bundleID.lowercased()) {
                    browserURL = copyBrowserURL(from: windowElement)
                }
            }

            if hasBudget(until: deadline),
               let focusedElement = copyElement(from: appElement, attribute: kAXFocusedUIElementAttribute as CFString) {
                AXUIElementSetMessagingTimeout(focusedElement, 0.05)

                if let selected = copyString(from: focusedElement, attribute: kAXSelectedTextAttribute as CFString) {
                    selectedText = String(selected.prefix(4000))
                }

                if hasBudget(until: deadline),
                   let fullValue = copyString(from: focusedElement, attribute: kAXValueAttribute as CFString),
                   !fullValue.isEmpty {
                    let caretRange = copySelectedRange(from: focusedElement)
                    surroundingText = Self.truncateAroundCaret(
                        fullValue,
                        range: caretRange,
                        maxLength: Self.maxSurroundingCharacters
                    )
                    if let caretRange {
                        if caretRange.location == 0 {
                            charBeforeCaret = ""
                        } else if caretRange.location > 0 {
                            let utf16 = fullValue.utf16
                            let clampedLoc = min(caretRange.location, utf16.count)
                            let utf16Idx = utf16.index(utf16.startIndex, offsetBy: clampedLoc)
                            if let caretIdx = String.Index(utf16Idx, within: fullValue), caretIdx > fullValue.startIndex {
                                charBeforeCaret = String(fullValue[fullValue.index(before: caretIdx)])
                            }
                        }
                    }
                }

                if browserURL == nil,
                   hasBudget(until: deadline),
                   Self.browserBundleIDs.contains(bundleID.lowercased()) {
                    browserURL = copyBrowserURL(from: focusedElement)
                }
            }
        }

        if ocrFallback,
           selectedText.isEmpty,
           surroundingText.isEmpty,
           pid > 0,
           CGPreflightScreenCaptureAccess() {
            let remaining = deadline - CFAbsoluteTimeGetCurrent()
            if remaining >= 0.04 {
                ocrHint = captureWindowOCR(pid: pid, timeout: min(remaining, 0.11))
            }
        }

        return AppContextSnapshot(
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            selectedText: selectedText,
            surroundingText: surroundingText,
            browserURL: browserURL,
            ocrHint: ocrHint,
            charBeforeCaret: charBeforeCaret,
            capturedAt: Date()
        )
    }

    // MARK: - Accessibility Helpers

    private func hasBudget(until deadline: CFAbsoluteTime) -> Bool {
        CFAbsoluteTimeGetCurrent() < deadline
    }

    private func copyElement(from element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let ref = value, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(ref, to: AXUIElement.self)
    }

    private func copyString(from element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let ref = value else {
            return nil
        }
        if let string = ref as? String {
            return string
        }
        if let url = ref as? URL {
            return url.absoluteString
        }
        return nil
    }

    private func copyBrowserURL(from element: AXUIElement) -> String? {
        let attributes: [CFString] = [kAXDocumentAttribute as CFString, "AXURL" as CFString]
        for attr in attributes {
            if let raw = copyString(from: element, attribute: attr) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                    return trimmed
                }
            }
        }
        return nil
    }

    private func copySelectedRange(from element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value)
        guard status == .success,
              let ref = value,
              CFGetTypeID(ref) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeDowncast(ref, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axValue, .cfRange, &range), range.location >= 0 else {
            return nil
        }
        return range
    }

    static func truncateAroundCaret(_ text: String, range: CFRange?, maxLength: Int) -> String {
        let utf16 = text.utf16
        let totalUTF16 = utf16.count
        guard totalUTF16 > maxLength else {
            return text
        }

        let center: Int
        if let range {
            let safeLoc = max(0, min(range.location, totalUTF16))
            let safeLen = max(0, min(range.length, totalUTF16 - safeLoc))
            center = safeLoc + safeLen / 2
        } else {
            // Default to end of field when caret position isn't exposed.
            center = totalUTF16
        }

        let half = maxLength / 2
        var startOffset = max(0, center - half)
        var endOffset = min(totalUTF16, startOffset + maxLength)
        if endOffset - startOffset < maxLength {
            startOffset = max(0, endOffset - maxLength)
        }

        let startUTF16 = utf16.index(utf16.startIndex, offsetBy: startOffset)
        let endUTF16 = utf16.index(utf16.startIndex, offsetBy: endOffset)

        let startIndex = String.Index(startUTF16, within: text) ?? text.startIndex
        let endIndex = String.Index(endUTF16, within: text) ?? text.endIndex
        guard startIndex <= endIndex else { return "" }
        return String(text[startIndex..<endIndex])
    }

    // MARK: - Lightweight OCR Fallback (ScreenCaptureKit + Vision)

    private func captureWindowOCR(pid: pid_t, timeout: TimeInterval) -> String? {
        guard let bounds = frontmostWindowBounds(for: pid),
              bounds.width >= 40,
              bounds.height >= 40 else {
            return nil
        }

        let captureStart = CFAbsoluteTimeGetCurrent()
        let captureRect = CGRect(
            x: bounds.origin.x,
            y: bounds.origin.y,
            width: min(bounds.width, 1440),
            height: min(bounds.height, 900)
        )

        guard let cgImage = captureImageSafe(in: captureRect, timeout: timeout) else {
            return nil
        }

        let remaining = timeout - (CFAbsoluteTimeGetCurrent() - captureStart)
        guard remaining > 0.015 else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.015

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observations = request.results, !observations.isEmpty else {
            return nil
        }

        let lines = observations
            .compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !lines.isEmpty else { return nil }
        let joined = lines.joined(separator: " ")
        return String(joined.prefix(Self.maxOCRCharacters))
    }

    private func frontmostWindowBounds(for pid: pid_t) -> CGRect? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for info in infoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            if rect.width >= 80 && rect.height >= 80 {
                return rect
            }
        }
        return nil
    }

    private final class CapturedImageBox: @unchecked Sendable {
        var image: CGImage?
    }

    private func captureImageSafe(in rect: CGRect, timeout: TimeInterval) -> CGImage? {
        guard #available(macOS 15.2, *) else {
            return nil
        }
        guard timeout > 0.01 else { return nil }

        let semaphore = DispatchSemaphore(value: 0)
        let box = CapturedImageBox()

        SCScreenshotManager.captureImage(in: rect) { image, _ in
            box.image = image
            semaphore.signal()
        }

        let result = semaphore.wait(timeout: .now() + timeout)
        guard result == .success else { return nil }
        return box.image
    }
}
