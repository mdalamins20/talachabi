import Foundation

/// Strict registrable domain (eTLD+1) matcher matching Dart `AutofillMatcher`
/// and Chrome extension `isDomainMatch`. Prevents credential leaks to lookalike
/// or unrelated domains (Spec Section 9).
enum TalachabiDomainMatcher {
  private static let multiPartSuffixes: Set<String> = [
    "co.uk", "org.uk", "ac.uk", "gov.uk",
    "com.au", "net.au", "org.au", "edu.au",
    "com.bd", "net.bd", "org.bd", "gov.bd", "edu.bd", "ac.bd",
    "co.in", "net.in", "org.in", "gov.in", "ac.in",
    "co.jp", "ne.jp", "or.jp",
    "com.br", "com.mx", "com.sg", "com.my", "com.pk", "com.tr",
    "co.nz", "co.za", "co.kr", "com.cn", "com.hk", "com.tw",
  ]

  static func normalizeHost(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return nil }
    let urlString = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
    guard let host = URL(string: urlString)?.host?.lowercased(), !host.isEmpty else {
      return nil
    }
    return host.hasSuffix(".") ? String(host.dropLast()) : host
  }

  static func registrableDomain(for host: String) -> String {
    let parts = host.split(separator: ".").map(String.init)
    guard parts.count >= 2 else { return host }
    let lastTwo = "\(parts[parts.count - 2]).\(parts[parts.count - 1])"
    if multiPartSuffixes.contains(lastTwo), parts.count >= 3 {
      return "\(parts[parts.count - 3]).\(lastTwo)"
    }
    return lastTwo
  }

  static func isDomainMatch(targetDomain: String, savedUrl: String) -> Bool {
    guard let targetHost = normalizeHost(targetDomain),
          let savedHost = normalizeHost(savedUrl) else {
      return false
    }
    if targetHost == savedHost { return true }
    // Never treat bare IP addresses as matching subdomains
    if targetHost.allSatisfy({ $0.isNumber || $0 == "." }) {
      return false
    }
    return registrableDomain(for: targetHost) == registrableDomain(for: savedHost)
  }
}
