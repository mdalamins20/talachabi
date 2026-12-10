import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var secureScreenEnabled: Bool = true
  private var privacyBlurView: UIVisualEffectView?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleWillResignActive),
      name: UIApplication.willResignActiveNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let securityChannel = FlutterMethodChannel(
      name: "com.talachabi/security",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    securityChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "setSecureScreen":
        let args = call.arguments as? [String: Any]
        self.secureScreenEnabled = (args?["enabled"] as? Bool) ?? true
        if !self.secureScreenEnabled {
          self.removePrivacyOverlay()
        }
        result(true)

      case "copySensitiveToClipboard":
        let args = call.arguments as? [String: Any]
        guard let text = args?["text"] as? String else {
          result(false)
          return
        }
        // Local-only pasteboard prevents secrets from syncing via Universal Clipboard / Handoff.
        let options: [UIPasteboard.OptionsKey: Any] = [
          .localOnly: true,
          .expirationDate: Date().addingTimeInterval(120),
        ]
        if #available(iOS 14.0, *) {
          UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: options)
        } else {
          UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: options)
        }
        result(true)

      case "clearClipboardIfMatches":
        let args = call.arguments as? [String: Any]
        let expected = args?["expected"] as? String ?? ""
        if UIPasteboard.general.string == expected {
          UIPasteboard.general.items = []
          result(true)
        } else {
          result(false)
        }

      case "isDeviceCompromised":
        // Non-blocking jailbreak indicator check (warn only, never block user access).
        result(self.checkJailbreakIndicators())

      case "getBootCount":
        // iOS Keychain `WhenPasscodeSetThisDeviceOnly` already enforces passcode after reboot.
        result(-1)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @objc private func handleWillResignActive() {
    guard secureScreenEnabled else { return }
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .flatMap({ $0.windows })
      .first(where: { $0.isKeyWindow }) else { return }

    if privacyBlurView == nil {
      let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
      blur.frame = window.bounds
      blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      window.addSubview(blur)
      privacyBlurView = blur
    }
  }

  @objc private func handleDidBecomeActive() {
    removePrivacyOverlay()
  }

  private func removePrivacyOverlay() {
    privacyBlurView?.removeFromSuperview()
    privacyBlurView = nil
  }

  private func checkJailbreakIndicators() -> Bool {
    #if targetEnvironment(simulator)
    return false
    #else
    let suspiciousPaths = [
      "/Applications/Cydia.app",
      "/Applications/Sileo.app",
      "/Library/MobileSubstrate/MobileSubstrate.dylib",
      "/bin/bash",
      "/usr/sbin/sshd",
      "/etc/apt",
      "/private/var/lib/apt/",
    ]
    for path in suspiciousPaths {
      if FileManager.default.fileExists(atPath: path) {
        return true
      }
    }
    return false
    #endif
  }
}
