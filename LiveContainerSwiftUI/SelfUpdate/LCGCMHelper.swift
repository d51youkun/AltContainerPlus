//
//  LCGCMHelper.swift
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: AES-GCM decryption for the GSA "apptokens"
//  step of Apple ID sign-in. The encrypted token blob has the form
//  "XYZ" + 16-byte nonce + ciphertext + 16-byte tag, keyed by the SRP
//  session key. Implemented with CryptoKit; called from LCAppleAuth.
//

import CryptoKit
import Foundation

@objc final class LCGCMHelper: NSObject {
    @objc static func decryptAppToken(key: Data, encrypted: Data) -> Data? {
        guard encrypted.count > 3 + 16 + 16 else { return nil }
        guard encrypted.prefix(3) == Data("XYZ".utf8) else { return nil }
        let nonceData = encrypted.subdata(in: 3 ..< 19)
        let tag = encrypted.suffix(16)
        let ciphertext = encrypted.subdata(in: 19 ..< (encrypted.count - 16))
        guard let nonce = try? AES.GCM.Nonce(data: nonceData),
              let sealedBox = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        else { return nil }
        return try? AES.GCM.open(sealedBox, using: SymmetricKey(data: key))
    }
}
