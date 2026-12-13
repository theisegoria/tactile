// A zipped library folder sent to the phone. The archives are made by
// /usr/bin/zip in a scratch folder.

import Foundation
import Testing
@testable import HapticPreviewKit

@Suite struct ZipArchiveTests {
    private func zip(_ folder: String, in parent: URL, to archive: URL, store: Bool = false) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = parent
        process.arguments = (store ? ["-0"] : []) + ["-r", "-q", archive.path, folder]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func aZippedLibraryImportsWithItsFolders() throws {
        let scratch = try scratchFolder("zip")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let fm = FileManager.default
        let library = scratch.appendingPathComponent("Mine/weapons")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        try fm.copyItem(at: librarySamples.appendingPathComponent("weapons/pistol.tactilepattern"),
                        to: library.appendingPathComponent("pistol.tactilepattern"))
        try fm.copyItem(at: librarySamples.appendingPathComponent("weapons/weapon-triggers.tactiletrigger"),
                        to: library.appendingPathComponent("weapon-triggers.tactiletrigger"))
        try Data("{".utf8).write(to: library.appendingPathComponent("broken.tactilepattern"))

        for stored in [false, true] {
            let archive = scratch.appendingPathComponent(stored ? "stored.zip" : "deflated.zip")
            try zip("Mine", in: scratch, to: archive, store: stored)
            let store = ClipStore(root: scratch.appendingPathComponent(stored ? "phone-stored" : "phone"))
            let target = try store.importItem(at: archive)
            let original = try Data(contentsOf: library.appendingPathComponent("pistol.tactilepattern"))
            #expect(try Data(contentsOf: target.appendingPathComponent("Mine/weapons/pistol.tactilepattern")) == original)
            let found = store.clips(in: store.imported)
            #expect(found.clips.map(\.name) == ["pistol", "weapon-triggers"])
            #expect(found.errors.map(\.file) == ["broken.tactilepattern"])
        }
    }

    @Test func importingTheSameFileTwiceKeepsBoth() throws {
        let scratch = try scratchFolder("twice")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = ClipStore(root: scratch)
        let source = formatSamples.appendingPathComponent("example.tactilepattern")
        #expect(try store.importItem(at: source).lastPathComponent == "example.tactilepattern")
        #expect(try store.importItem(at: source).lastPathComponent == "example 2.tactilepattern")
        #expect(throws: ClipLoadError.self) { try store.importItem(at: scratch.appendingPathComponent("missing.s8")) }
    }

    @Test func damagedAndHostileArchivesAreRefused() throws {
        #expect(throws: ZipArchive.Failure.notAZip) { try ZipArchive(data: Data("not a zip".utf8)) }
        #expect(throws: ZipArchive.Failure.notAZip) { try ZipArchive(data: Data(repeating: 0, count: 64)) }

        // One stored entry named "../escape", written by hand.
        func archive(named name: String, method: UInt8 = 0, flags: UInt8 = 0) -> Data {
            let nameBytes = Array(name.utf8), body = Array("x".utf8)
            func u16(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF)] }
            func u32(_ n: Int) -> [UInt8] { u16(n & 0xFFFF) + u16(n >> 16) }
            var local: [UInt8] = [0x50, 0x4B, 0x03, 0x04] + u16(20) + [flags, 0] + [method, 0] + u16(0) + u16(0)
            local += u32(0) + u32(body.count) + u32(body.count) + u16(nameBytes.count) + u16(0) + nameBytes + body
            var central: [UInt8] = [0x50, 0x4B, 0x01, 0x02] + u16(20) + u16(20) + [flags, 0] + [method, 0] + u16(0) + u16(0)
            central += u32(0) + u32(body.count) + u32(body.count) + u16(nameBytes.count) + u16(0) + u16(0) + u16(0) + u16(0)
            central += u32(0) + u32(0) + nameBytes
            let end: [UInt8] = [0x50, 0x4B, 0x05, 0x06] + u16(0) + u16(0) + u16(1) + u16(1) + u32(central.count) + u32(local.count) + u16(0)
            return Data(local + central + end)
        }
        #expect(try ZipArchive(data: archive(named: "ok.s8")).entries.map(\.path) == ["ok.s8"])
        #expect(throws: ZipArchive.Failure.unsafePath("../escape")) { try ZipArchive(data: archive(named: "../escape")) }
        #expect(throws: ZipArchive.Failure.unsafePath("/abs")) { try ZipArchive(data: archive(named: "/abs")) }
        #expect(throws: ZipArchive.Failure.unsupported("encryption")) { try ZipArchive(data: archive(named: "a", flags: 1)) }
        #expect(throws: ZipArchive.Failure.unsupported("compression method 12")) { try ZipArchive(data: archive(named: "a", method: 12)) }
    }
}
