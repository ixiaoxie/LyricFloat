import AppKit
import CoreGraphics
import LyricCore
import ApplicationServices

enum FullScreenMonitor {
    static var diagnostics: [String:Any] = [:]
    static func hasFullScreenWindow(on screen:NSScreen) -> Bool {
        // Read window bounds only, never window images, names or UI contents.
        guard let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return false }
        var candidates: [(owner:Int32,frame:CGRect)] = []
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? Int32,
                  owner != ProcessInfo.processInfo.processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String:Any],
                  let cg = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { continue }
            let rect = CGRect(x:cg.minX,y:primary.frame.maxY-cg.maxY,width:cg.width,height:cg.height)
            candidates.append((owner:owner,frame:rect))
        }
        let activeOwner = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let presentation = NSApp.currentSystemPresentationOptions.contains(.fullScreen)
        diagnostics = ["presentationFullScreen":presentation,"screen":NSStringFromRect(screen.frame),
            "centerWindows":candidates.filter { $0.frame.contains(CGPoint(x:screen.frame.midX,y:screen.frame.midY)) }.map {
                ["frame":NSStringFromRect($0.frame),"activeOwner":$0.owner == activeOwner] as [String:Any]
            }]
        if let foremost = candidates.first(where:{ $0.frame.contains(CGPoint(x:screen.frame.midX,y:screen.frame.midY)) }),
           let actual = fullScreenAttribute(owner:foremost.owner,frame:foremost.frame,primaryTop:primary.frame.maxY) {
            diagnostics["method"] = "AXFullScreen"
            diagnostics["confirmedFullScreen"] = actual
            return actual
        }
        // Below-notch geometry is ambiguous: keep lyrics when full-screen is unconfirmed.
        diagnostics["method"] = "conservativeGeometry"
        return WindowGeometry.hasFullScreenWindow(candidates,screen:screen.frame,topInset:screen.safeAreaInsets.top)
    }

    private static func fullScreenAttribute(owner:Int32,frame:CGRect,primaryTop:CGFloat) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app,0.1)
        func value(_ element:AXUIElement,_ name:String) -> CFTypeRef? {
            var result:CFTypeRef?
            guard AXUIElementCopyAttributeValue(element,name as CFString,&result) == .success else { return nil }
            return result
        }
        guard let windows = value(app,kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        for window in windows.prefix(20) {
            guard let p = value(window,kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
                  let s = value(window,kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { continue }
            var position = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(p as! AXValue,.cgPoint,&position),
                  AXValueGetValue(s as! AXValue,.cgSize,&size) else { continue }
            let rect = CGRect(x:position.x,y:primaryTop-position.y-size.height,width:size.width,height:size.height)
            guard abs(rect.minX-frame.minX) <= 2, abs(rect.minY-frame.minY) <= 2,
                  abs(rect.width-frame.width) <= 2, abs(rect.height-frame.height) <= 2 else { continue }
            return (value(window,"AXFullScreen") as? NSNumber)?.boolValue
        }
        return nil
    }
}
