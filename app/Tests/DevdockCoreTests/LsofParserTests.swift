import XCTest
@testable import DevdockCore

final class LsofParserTests: XCTestCase {
    func testParsesListeningSocketsAndMergesIPv4AndIPv6() {
        let output = """
        COMMAND     PID   USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
        node      51234 vishnu   23u  IPv4 0x1a2b3c4d5e6f7a8b      0t0  TCP 127.0.0.1:3000 (LISTEN)
        node      51234 vishnu   24u  IPv6 0x1a2b3c4d5e6f7a8c      0t0  TCP [::1]:3000 (LISTEN)
        Google\\x20Chrome\\x20Helper 777 vishnu 30u IPv4 0x1 0t0 TCP *:9222 (LISTEN)
        postgres    601 vishnu    7u  IPv6 0x1a2b3c4d5e6f7a8d      0t0  TCP *:5432 (LISTEN)
        """
        let sockets = LsofParser.parseListening(output)
        XCTAssertEqual(sockets.map(\.port), [3000, 5432, 9222])

        let node = sockets[0]
        XCTAssertEqual(node.command, "node")
        XCTAssertEqual(node.pid, 51234)
        XCTAssertEqual(node.addresses, ["127.0.0.1", "[::1]"])
        XCTAssertTrue(node.isLoopbackOnly)

        XCTAssertEqual(sockets[2].command, "Google Chrome Helper")
        XCTAssertFalse(sockets[1].isLoopbackOnly)
    }

    func testIgnoresGarbageLines() {
        XCTAssertTrue(LsofParser.parseListening("").isEmpty)
        XCTAssertTrue(LsofParser.parseListening("lsof: WARNING: can't stat() nfs file system").isEmpty)
    }

    func testParsesWorkingDirectories() {
        let output = "p51234\nfcwd\nn/Users/vishnu/code/api\np601\nfcwd\nn/usr/local/var/postgres\n"
        let cwds = LsofParser.parseWorkingDirectories(output)
        XCTAssertEqual(cwds[51234], "/Users/vishnu/code/api")
        XCTAssertEqual(cwds[601], "/usr/local/var/postgres")
    }

    func testParsesElapsedTime() {
        XCTAssertEqual(LsofParser.parseEtime("05"), 5)
        XCTAssertEqual(LsofParser.parseEtime("01:05"), 65)
        XCTAssertEqual(LsofParser.parseEtime("02:01:05"), 7_265)
        XCTAssertEqual(LsofParser.parseEtime("3-02:01:05"), 3 * 86_400 + 7_265)
        XCTAssertNil(LsofParser.parseEtime("abc"))

        let uptimes = LsofParser.parseElapsed("  51234     01:05\n  601 3-02:01:05\n")
        XCTAssertEqual(uptimes[51234], 65)
        XCTAssertEqual(uptimes[601], 3 * 86_400 + 7_265)
    }

    func testUptimeFormatting() {
        XCTAssertEqual(UptimeFormatter.string(from: 42), "42s")
        XCTAssertEqual(UptimeFormatter.string(from: 125), "2m")
        XCTAssertEqual(UptimeFormatter.string(from: 3 * 3_600 + 5 * 60), "3h 05m")
        XCTAssertEqual(UptimeFormatter.string(from: 2 * 86_400 + 4 * 3_600), "2d 4h")
    }
}
