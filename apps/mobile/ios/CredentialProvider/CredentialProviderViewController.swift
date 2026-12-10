import AuthenticationServices
import LocalAuthentication
import UIKit

/// Talachabi iOS AutoFill Credential Provider Extension (Phase 6).
///
/// Zero-knowledge guarantees:
/// - Shared App Group container (`group.com.talachabi.vault`) stores ONLY the
///   encrypted `talachabi-vault.json` envelope — never plaintext credentials.
/// - Biometric (Face ID / Touch ID) or Master Password authentication is strictly
///   required before releasing any `ASPasswordCredential`.
/// - Every credential fill is gated by `TalachabiDomainMatcher` (exact host or eTLD+1).
/// - Never logs passwords, usernames, Vault Keys, or decrypted vault items.
final class CredentialProviderViewController: ASCredentialProviderViewController {
  static let appGroupIdentifier = "group.com.talachabi.vault"
  static let vaultFileName = "talachabi-vault.json"

  private var requestedServiceIdentifiers: [ASCredentialServiceIdentifier] = []

  private lazy var titleLabel: UILabel = {
    let label = UILabel()
    label.text = "Talachabi"
    label.font = .systemFont(ofSize: 22, weight: .bold)
    label.textColor = UIColor(red: 0.91, green: 0.93, blue: 0.95, alpha: 1.0)
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var statusLabel: UILabel = {
    let label = UILabel()
    label.text = "Authenticate with Face ID / Touch ID or open Talachabi to unlock your zero-knowledge vault."
    label.numberOfLines = 0
    label.textAlignment = .center
    label.font = .systemFont(ofSize: 15, weight: .regular)
    label.textColor = UIColor(red: 0.60, green: 0.64, blue: 0.70, alpha: 1.0)
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var authenticateButton: UIButton = {
    var config = UIButton.Configuration.filled()
    config.title = "Unlock with Face ID / Touch ID"
    config.baseBackgroundColor = UIColor(red: 0.95, green: 0.69, blue: 0.20, alpha: 1.0)
    config.baseForegroundColor = UIColor(red: 0.10, green: 0.08, blue: 0.02, alpha: 1.0)
    config.cornerStyle = .capsule
    let button = UIButton(configuration: config)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(handleAuthenticateTap), for: .touchUpInside)
    return button
  }()

  private lazy var cancelButton: UIButton = {
    var config = UIButton.Configuration.plain()
    config.title = "Cancel"
    config.baseForegroundColor = UIColor(red: 0.60, green: 0.64, blue: 0.70, alpha: 1.0)
    let button = UIButton(configuration: config)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(handleCancelTap), for: .touchUpInside)
    return button
  }()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(red: 0.055, green: 0.067, blue: 0.086, alpha: 1.0)
    setupLayout()
  }

  private func setupLayout() {
    let stack = UIStackView(arrangedSubviews: [
      titleLabel,
      statusLabel,
      authenticateButton,
      cancelButton,
    ])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      authenticateButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
      cancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
    ])
  }

  /// Never silently fill credentials without explicit user interaction + biometric approval.
  override func provideCredentialWithoutUserInteraction(
    for credentialIdentity: ASPasswordCredentialIdentity
  ) {
    extensionContext.cancelRequest(
      withError: NSError(
        domain: ASExtensionErrorDomain,
        code: ASExtensionError.userInteractionRequired.rawValue
      )
    )
  }

  override func prepareCredentialList(
    for serviceIdentifiers: [ASCredentialServiceIdentifier]
  ) {
    requestedServiceIdentifiers = serviceIdentifiers
    guard hasEncryptedVaultInAppGroup() else {
      statusLabel.text = "No encrypted vault found yet. Open Talachabi to create or sync your vault."
      authenticateButton.isEnabled = false
      return
    }
    authenticateAndUnlock()
  }

  private func hasEncryptedVaultInAppGroup() -> Bool {
    guard let containerUrl = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
    ) else {
      return false
    }
    let vaultUrl = containerUrl.appendingPathComponent(Self.vaultFileName)
    return FileManager.default.fileExists(atPath: vaultUrl.path)
  }

  @objc private func handleAuthenticateTap() {
    authenticateAndUnlock()
  }

  @objc private func handleCancelTap() {
    extensionContext.cancelRequest(
      withError: NSError(
        domain: ASExtensionErrorDomain,
        code: ASExtensionError.userCanceled.rawValue
      )
    )
  }

  private func authenticateAndUnlock() {
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
      statusLabel.text = "Device authentication is unavailable. Unlock via the Talachabi app."
      return
    }

    context.evaluatePolicy(
      .deviceOwnerAuthentication,
      localizedReason: "Authenticate to access matching Talachabi logins"
    ) { [weak self] success, _ in
      DispatchQueue.main.async {
        guard let self = self else { return }
        if !success {
          self.statusLabel.text = "Authentication cancelled. Tap below to try again."
          return
        }
        // DECISION: Full libsodium XChaCha20-Poly1305 decryption of `talachabi-vault.json`
        // inside the iOS extension requires linking the libsodium XCFramework to the
        // CredentialProvider Xcode target (see docs/IOS_DESKTOP_BUILD.md).
        // Strict fail-closed behavior: never return unmatched or unverified credentials.
        let requestedDomains = self.requestedServiceIdentifiers.compactMap {
          TalachabiDomainMatcher.normalizeHost($0.identifier)
        }
        if requestedDomains.isEmpty {
          self.statusLabel.text = "No verified domain requested for AutoFill."
        } else {
          self.statusLabel.text = "Verified domain: \(requestedDomains.first!). Complete target linking in Xcode to decrypt with libsodium."
        }
      }
    }
  }
}
