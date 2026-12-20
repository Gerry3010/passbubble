// Copyright (C) 2026 Gerald Hofbauer <info@geraldhofbauer.net>
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import AuthenticationServices
import Flutter
import UIKit

/// Native side of `net.geraldhofbauer.passbubble/sesame_passkey` (docs/sesame.md).
///
/// `getAssertion` signs a sésame challenge with the user's passkey for the
/// sésame relying party through the system passkey sheet, wherever that
/// passkey is stored (iCloud Keychain, Passbubble's own extension, …).
/// iOS only allows relying parties listed under Associated Domains
/// (`webcredentials:sesame.geraldhofbauer.net`).
final class SesamePasskey: NSObject {
  static let channelName = "net.geraldhofbauer.passbubble/sesame_passkey"

  private weak var window: UIWindow?
  private var pending: FlutterResult?
  private var controller: ASAuthorizationController?

  init(messenger: FlutterBinaryMessenger, window: UIWindow?) {
    self.window = window
    super.init()
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "getAssertion":
        self.getAssertion(call.arguments as? [String: Any], result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func getAssertion(_ args: [String: Any]?, result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "failed", message: "Another passkey request is in progress.", details: nil))
      return
    }
    guard let rpId = (args?["rpId"] as? String)?.trimmingCharacters(in: .whitespaces), !rpId.isEmpty,
          let challenge = Self.b64urlDecode(args?["challenge"] as? String ?? ""), !challenge.isEmpty else {
      result(FlutterError(code: "failed", message: "rpId and challenge are required.", details: nil))
      return
    }
    var allowed: [Data] = []
    for id in (args?["allowCredentials"] as? [String]) ?? [] {
      guard let data = Self.b64urlDecode(id) else {
        result(FlutterError(code: "failed", message: "A credential ID is not base64url.", details: nil))
        return
      }
      allowed.append(data)
    }

    let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rpId)
    let request = provider.createCredentialAssertionRequest(challenge: challenge)
    request.userVerificationPreference = .required
    if !allowed.isEmpty {
      request.allowedCredentials = allowed.map {
        ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
      }
    }
    let controller = ASAuthorizationController(authorizationRequests: [request])
    controller.delegate = self
    controller.presentationContextProvider = self
    self.controller = controller
    pending = result
    controller.performRequests()
  }

  private func finish(_ value: Any?) {
    let result = pending
    pending = nil
    controller = nil
    result?(value)
  }

  static func b64url(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  static func b64urlDecode(_ s: String) -> Data? {
    var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b.count % 4 != 0 { b.append("=") }
    return Data(base64Encoded: b)
  }
}

extension SesamePasskey: ASAuthorizationControllerDelegate {
  func authorizationController(controller: ASAuthorizationController,
                               didCompleteWithAuthorization authorization: ASAuthorization) {
    guard let assertion = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion else {
      finish(FlutterError(code: "failed", message: "Unexpected credential type.", details: nil))
      return
    }
    var out: [String: String] = [
      "credentialId": Self.b64url(assertion.credentialID),
      "clientDataJSON": Self.b64url(assertion.rawClientDataJSON),
      "authenticatorData": Self.b64url(assertion.rawAuthenticatorData),
      "signature": Self.b64url(assertion.signature),
    ]
    if let handle = assertion.userID, !handle.isEmpty {
      out["userHandle"] = Self.b64url(handle)
    }
    finish(out)
  }

  func authorizationController(controller: ASAuthorizationController,
                               didCompleteWithError error: Error) {
    let nsError = error as NSError
    if nsError.domain == ASAuthorizationError.errorDomain,
       nsError.code == ASAuthorizationError.canceled.rawValue {
      finish(FlutterError(code: "cancelled", message: nil, details: nil))
    } else {
      NSLog("Passbubble: sésame passkey assertion failed: \(nsError.domain) \(nsError.code)")
      finish(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
    }
  }
}

extension SesamePasskey: ASAuthorizationControllerPresentationContextProviding {
  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    window ?? UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
  }
}
