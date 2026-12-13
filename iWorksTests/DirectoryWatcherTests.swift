import XCTest

@testable import iWorks

/// 文件监听是「改后 1–2 秒生效」的地基，必须单独验证它真的会回调。
final class DirectoryWatcherTests: XCTestCase {

    func testFiresOnFileWrite() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("iWorksWatch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let expectation = expectation(description: "收到目录变更")
        let watcher = DirectoryWatcher(url: dir) { expectation.fulfill() }
        watcher.start()
        defer { watcher.stop() }

        try "hello".write(
            to: dir.appendingPathComponent("a.txt"),
            atomically: true,
            encoding: .utf8
        )

        wait(for: [expectation], timeout: 5)
    }
}
