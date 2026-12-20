import Darwin
import Foundation
import Testing

@testable import WinchHotkey

private func withLog(_ data: Data, name: String = "hotkey.log", test: (URL, FileHandle) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(component: UUID().uuidString)
    let directory = root.appending(component: "winch")
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let url = directory.appending(component: name)
    try data.write(to: url)
    let output = try FileHandle(forWritingTo: url)
    defer { try? output.close() }
    try output.seekToEnd()
    try test(url, output)
}

private let limit = 128 * 1024

@Test func hotkeyLogClearsOnlyAboveLimitAndKeepsInheritedWrites() throws {
    let full = Data(String(repeating: "message\n", count: limit / 8).utf8)
    try withLog(full) { (url, output) throws in
        let child = FileHandle(fileDescriptor: dup(output.fileDescriptor), closeOnDealloc: true)
        HotkeyLog.truncateIfNeeded(output.fileDescriptor)
        #expect(try Data(contentsOf: url) == full)

        try child.write(contentsOf: Data("\n".utf8))
        HotkeyLog.truncateIfNeeded(output.fileDescriptor)
        #expect(try Data(contentsOf: url).isEmpty)

        let line = Data("new diagnostic\n".utf8)
        try child.write(contentsOf: line)
        #expect(try Data(contentsOf: url) == line)
    }
}

@Test func hotkeyLogLeavesUnrelatedFilesAlone() throws {
    let data = Data(repeating: 65, count: limit + 1)
    try withLog(data, name: "other.log") { (url, output) throws in
        HotkeyLog.truncateIfNeeded(output.fileDescriptor)
        #expect(try Data(contentsOf: url) == data)
    }
}

@Test func hotkeyLogLeavesHardLinkedFilesAlone() throws {
    let data = Data(repeating: 65, count: limit + 1)
    try withLog(data) { (url, output) throws in
        try FileManager.default.linkItem(at: url, to: url.appendingPathExtension("link"))
        HotkeyLog.truncateIfNeeded(output.fileDescriptor)
        #expect(try Data(contentsOf: url) == data)
    }
}
