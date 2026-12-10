import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "Talachabi"
    self.minSize = NSSize(width: 420, height: 600)
    // Default screen capture protection (Spec Section 3.3).
    self.sharingType = .none

    RegisterGeneratedPlugins(registry: flutterViewController)

    let securityChannel = FlutterMethodChannel(
      name: "com.talachabi/security",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    securityChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "setSecureScreen":
        let args = call.arguments as? [String: Any]
        let enabled = (args?["enabled"] as? Bool) ?? true
        self.sharingType = enabled ? .none : .readOnly
        result(true)

      case "copySensitiveToClipboard":
        let args = call.arguments as? [String: Any]
        guard let text = args?["text"] as? String else {
          result(false)
          return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        // Standard macOS password manager pasteboard markers so clipboard history
        // utilities ignore secrets and Handoff does not sync them.
        pb.setString(text, forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        result(true)

      case "clearClipboardIfMatches":
        let args = call.arguments as? [String: Any]
        let expected = args?["expected"] as? String ?? ""
        let pb = NSPasteboard.general
        if pb.string(forType: .string) == expected {
          pb.clearContents()
          result(true)
        } else {
          result(false)
        }

      case "isDeviceCompromised":
        result(false)

      case "getBootCount":
        result(-1)

      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
