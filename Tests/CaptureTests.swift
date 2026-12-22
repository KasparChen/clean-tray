import AppKit
import ScreenCaptureKit

@main enum CaptureTests {
    static func main() async {
        let empty = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        precondition(!TrayItems.hasPixels(empty.makeImage()!))
        empty.setFillColor(CGColor(gray: 0, alpha: 1))
        empty.fill(CGRect(x: 13, y: 12, width: 1, height: 1))
        precondition(TrayItems.hasPixels(empty.makeImage()!))
        let start = Date()
        let missing: Int? = await TrayItems.bounded(seconds: 0.05) { _ in }
        precondition(missing == nil && Date().timeIntervalSince(start) < 1)
        let ok: Int? = await TrayItems.bounded { done in done(17) }
        precondition(ok == 17)
        let denied = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.userDeclined.rawValue)
        precondition(TrayItems.CaptureFailure.classify(denied) == .denied)
        precondition(TrayItems.CaptureFailure.classify(NSError(domain: "Other", code: denied.code)) == nil)
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let menu = CGRect(x: 640, y: 38, width: 204, height: 356)
        precondition(TrayItems.menuIsVisible(menu, on: screen))
        precondition(!TrayItems.menuIsVisible(menu.offsetBy(dx: -1831, dy: 0), on: screen))
        precondition(!TrayItems.menuIsVisible(menu.offsetBy(dx: 740, dy: 0), on: screen))
        precondition(TrayItems.menuIsVisible(menu.offsetBy(dx: -1470, dy: 0), on: screen.offsetBy(dx: -1470, dy: 0)))
        print("Capture tests passed")
    }
}
