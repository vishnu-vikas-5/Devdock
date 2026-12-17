import XCTest
@testable import DevdockCore
@testable import DevdockProxy

final class PortNamesTests: XCTestCase {
    private func entry(port: Int, cwd: String?) -> PortEntry {
        PortEntry(socket: ListeningSocket(command: "node", pid: Int32(port), user: "me", port: port, addresses: ["*"]),
                  workingDirectory: cwd)
    }

    func testSanitize() {
        XCTAssertEqual(PortName.sanitize("My API"), "my-api")
        XCTAssertEqual(PortName.sanitize("@acme/web_app!"), "acme-web-app")
        XCTAssertNil(PortName.sanitize("!!!"))
    }

    func testNameFollowsProjectToNewPort() {
        let names = [PortName(name: "api", projectPath: "/code/api", lastKnownPort: 3000)]
        let routes = RouteResolver.resolve(names: names, entries: [entry(port: 3001, cwd: "/code/api")])
        XCTAssertEqual(routes["api"], 3001)
    }

    func testNameFallsBackToLastKnownPort() {
        let names = [PortName(name: "api", projectPath: "/code/api", lastKnownPort: 3000)]
        XCTAssertEqual(RouteResolver.resolve(names: names, entries: [])["api"], 3000)
    }

    func testPrefersPreviousPortWhenProjectHasSeveral() {
        let names = [PortName(name: "web", projectPath: "/code/web", lastKnownPort: 5173)]
        let entries = [entry(port: 24678, cwd: "/code/web"), entry(port: 5173, cwd: "/code/web/packages/app")]
        XCTAssertEqual(RouteResolver.resolve(names: names, entries: entries)["web"], 5173)
    }

    func testHostRouting() {
        let head = Array("GET / HTTP/1.1\r\nUser-Agent: x\r\nHOST: API.localhost:80\r\n\r\n".utf8)
        XCTAssertEqual(HostRouting.endOfHead(in: head), head.count)
        XCTAssertEqual(HostRouting.host(inHead: head), "api.localhost")
        XCTAssertEqual(HostRouting.routeName(forHost: "api.localhost"), "api")
        XCTAssertEqual(HostRouting.routeName(forHost: "admin.api.localhost"), "api")
        XCTAssertNil(HostRouting.routeName(forHost: "localhost"))
        XCTAssertNil(HostRouting.routeName(forHost: "example.com"))
        XCTAssertNil(HostRouting.endOfHead(in: Array("GET / HTTP/1.1\r\nHost: a".utf8)))
    }

    func testSettingsURL() {
        var settings = AppSettings.default
        XCTAssertEqual(settings.url(forName: "api")?.absoluteString, "http://api.localhost")
        settings.proxyPort = 8080
        XCTAssertEqual(settings.url(forName: "api")?.absoluteString, "http://api.localhost:8080")
    }
}
