#!/usr/bin/env swift
// Run once with --init on the release Mac. Keep a secure, offline backup of
// the key. Losing it requires a manual update to establish a new trust root.
import CryptoKit
import Foundation

let files = FileManager.default
let folder = files.homeDirectoryForCurrentUser.appendingPathComponent(".config/token-lens-release")
let keyURL = folder.appendingPathComponent("ed25519.key")
let args = CommandLine.arguments
guard args.count == 2 else { fatalError("Usage: swift scripts/sign-update.swift --init | <release.zip>") }
umask(0o077)
if args[1] == "--init" {
    try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if !files.fileExists(atPath: keyURL.path) {
        try Curve25519.Signing.PrivateKey().rawRepresentation.write(to: keyURL, options: .withoutOverwriting)
    }
}
let attributes = try files.attributesOfItem(atPath: keyURL.path)
guard attributes[.type] as? FileAttributeType == .typeRegular,
      let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0 else {
    fatalError("Signing key must be a private regular file")
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyURL))
let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
if args[1] == "--init" {
    print(publicKey)
} else {
    let source = try String(contentsOfFile: "Sources/TokenLens/UpdateRelease.swift", encoding: .utf8)
    guard source.contains("static let signingKey = \"\(publicKey)\"") else {
        fatalError("Release key does not match the app")
    }
    let file = URL(fileURLWithPath: args[1])
    let signature = try key.signature(for: Data(contentsOf: file))
    try signature.write(to: file.appendingPathExtension("sig"), options: .atomic)
}
