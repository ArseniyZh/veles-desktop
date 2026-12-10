import Foundation
import Security

guard CommandLine.arguments.count == 2 else {
  fputs("Usage: local-signing-key CERTIFICATE_DER\n", stderr)
  exit(2)
}

func checkKeychainStatus(_ status: OSStatus) throws {
  guard status == errSecSuccess else {
    throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
  }
}

do {
  let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
  guard let certificate = SecCertificateCreateWithData(nil, data as CFData) else {
    throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
  }
  var identity: SecIdentity?
  try checkKeychainStatus(SecIdentityCreateWithCertificate(nil, certificate, &identity))
  guard let identity else {
    throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecItemNotFound))
  }
  var key: SecKey?
  try checkKeychainStatus(SecIdentityCopyPrivateKey(identity, &key))
  guard let key else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecItemNotFound)) }
  // Меняется только метка ключа данного сертификата, чтобы CLI не затронул другие ключи.
  try checkKeychainStatus(
    SecItemUpdate(
      [kSecValueRef: key] as CFDictionary,
      [kSecAttrLabel: "Veles Local Development"] as CFDictionary))
} catch {
  fputs("Local signing key: \(error.localizedDescription)\n", stderr)
  exit(1)
}
