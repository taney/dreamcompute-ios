import UIKit
import XCTest
@testable import DreamCompute

final class KeystoneParserTests: XCTestCase {
    func testSubjectTokenHeaderIsCaseInsensitive() {
        let url = URL(string: "https://iad2.dreamcompute.com:5000/v3/auth/tokens")!
        let response = HTTPURLResponse(
            url: url,
            statusCode: 201,
            httpVersion: "HTTP/1.1",
            headerFields: ["x-subject-token": "tok-123"]
        )!
        XCTAssertEqual(KeystoneParser.subjectToken(from: response), "tok-123")
    }

    func testDecodeProjectsAndCatalogComputeEndpoint() throws {
        let projectsJSON = """
        {
          "projects": [
            {"id": "p1", "name": "dream", "enabled": true, "domain_id": "default"},
            {"id": "p2", "name": "other", "enabled": false, "domain_id": "default"}
          ]
        }
        """.data(using: .utf8)!
        let projects = try KeystoneParser.decodeProjects(projectsJSON)
        XCTAssertEqual(projects.count, 2)
        XCTAssertEqual(projects[0].name, "dream")
        XCTAssertFalse(projects[1].enabled)

        let tokenJSON = """
        {
          "token": {
            "expires_at": "2026-12-22T00:00:00.000000Z",
            "project": {"id": "p1", "name": "dream"},
            "catalog": [
              {
                "type": "identity",
                "name": "keystone",
                "endpoints": [
                  {"interface": "public", "region": "iad2", "url": "https://iad2.dreamcompute.com:5000/v3"}
                ]
              },
              {
                "type": "compute",
                "name": "nova",
                "endpoints": [
                  {"interface": "internal", "region": "iad2", "url": "https://internal.example:8774/v2.1"},
                  {"interface": "public", "region": "iad2", "url": "https://iad2.dreamcompute.com:8774/v2.1"}
                ]
              }
            ]
          }
        }
        """.data(using: .utf8)!
        let token = try KeystoneParser.decodeTokenBody(tokenJSON)
        XCTAssertEqual(token.projectID, "p1")
        let fallback = URL(string: AuthEndpoint.fallbackNova)!
        let compute = KeystoneParser.computeEndpoint(in: token, fallback: fallback)
        XCTAssertEqual(compute.url.absoluteString, "https://iad2.dreamcompute.com:8774/v2.1")
        XCTAssertEqual(compute.region, "iad2")
        XCTAssertFalse(compute.usedFallback)
    }

    func testComputeEndpointFallsBackWhenCatalogMissing() throws {
        let tokenJSON = """
        {"token": {"expires_at": "2026-12-22T00:00:00Z", "catalog": []}}
        """.data(using: .utf8)!
        let token = try KeystoneParser.decodeTokenBody(tokenJSON)
        let fallback = URL(string: AuthEndpoint.fallbackNova)!
        let compute = KeystoneParser.computeEndpoint(in: token, fallback: fallback)
        XCTAssertTrue(compute.usedFallback)
        XCTAssertEqual(compute.url, fallback)
    }

    func testUnscopedAndScopedAuthBodies() throws {
        let unscoped = KeystoneParser.unscopedAuthBody(username: "alice", password: "secret", domain: "")
        let unscopedObject = try JSONSerialization.jsonObject(with: unscoped) as! [String: Any]
        let auth = unscopedObject["auth"] as! [String: Any]
        let identity = auth["identity"] as! [String: Any]
        XCTAssertEqual(identity["methods"] as! [String], ["password"])
        let password = identity["password"] as! [String: Any]
        let user = password["user"] as! [String: Any]
        XCTAssertEqual(user["name"] as? String, "alice")
        let domain = user["domain"] as! [String: Any]
        XCTAssertEqual(domain["name"] as? String, "Default")

        let scoped = KeystoneParser.scopedAuthBody(token: "abc", projectID: "p1", projectName: nil, domain: "Default")
        let scopedObject = try JSONSerialization.jsonObject(with: scoped) as! [String: Any]
        let scopedAuth = scopedObject["auth"] as! [String: Any]
        let scope = scopedAuth["scope"] as! [String: Any]
        let project = scope["project"] as! [String: Any]
        XCTAssertEqual(project["id"] as? String, "p1")
        XCTAssertNil(project["domain"])
        XCTAssertNil(project["name"])

        let named = KeystoneParser.scopedAuthBody(
            token: "abc",
            projectID: nil,
            projectName: "dhc123",
            domain: "Default",
            projectDomain: "Default"
        )
        let namedObject = try JSONSerialization.jsonObject(with: named) as! [String: Any]
        let namedProject = ((namedObject["auth"] as! [String: Any])["scope"] as! [String: Any])["project"] as! [String: Any]
        XCTAssertEqual(namedProject["name"] as? String, "dhc123")
        XCTAssertNil(namedProject["id"])
        XCTAssertEqual((namedProject["domain"] as! [String: Any])["name"] as? String, "Default")
    }

    func testUnscopedTokenExposesDefaultProjectAndUserID() throws {
        let json = """
        {
          "token": {
            "expires_at": "2026-12-22T00:00:00Z",
            "user": {
              "id": "user-1",
              "name": "dhc123",
              "default_project_id": "proj-default"
            }
          }
        }
        """.data(using: .utf8)!
        let token = try KeystoneParser.decodeTokenBody(json)
        XCTAssertEqual(token.userID, "user-1")
        XCTAssertEqual(token.userDefaultProjectID, "proj-default")
        XCTAssertEqual(KeystoneParser.defaultProjectID(in: token), "proj-default")
    }
}

final class OpenRCParserTests: XCTestCase {
    func testParsesQuotedAndUnquotedExports() {
        let text = """
        #!/usr/bin/env bash
        export OS_AUTH_URL=https://iad2.dreamcompute.com:5000/v3
        export OS_USERNAME="dhc123456"
        export OS_USER_DOMAIN_NAME="Default"
        export OS_PROJECT_NAME=dhc123456
        export OS_PROJECT_DOMAIN_NAME=Default
        export OS_TENANT_NAME=ignored-because-project-name-wins
        """
        let parsed = OpenRCParser.parse(text)
        XCTAssertEqual(parsed.authURL, "https://iad2.dreamcompute.com:5000/v3")
        XCTAssertEqual(parsed.username, "dhc123456")
        XCTAssertEqual(parsed.userDomainName, "Default")
        XCTAssertEqual(parsed.projectName, "dhc123456")
        XCTAssertEqual(parsed.projectDomainName, "Default")
    }

    func testTenantFallbacksAndProjectID() {
        let text = """
        export OS_AUTH_URL="https://iad2.dream.io:5000/v3"
        export OS_USERNAME=alice
        export OS_TENANT_ID=tenant-9
        export OS_TENANT_NAME='alice-project'
        """
        let parsed = OpenRCParser.parse(text)
        XCTAssertEqual(parsed.projectID, "tenant-9")
        XCTAssertEqual(parsed.projectName, "alice-project")
        XCTAssertEqual(parsed.authURL, "https://iad2.dream.io:5000/v3")
    }
}

final class ProjectDiscoveryFallbackTests: XCTestCase {
    override func tearDown() {
        KeystoneStubProtocol.handler = nil
        super.tearDown()
    }

    func testAuthProjects403FallsBackToUserProjects() async throws {
        var sawUserProjects = false
        KeystoneStubProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if request.httpMethod == "POST", path.hasSuffix("/auth/tokens") {
                let body = Self.bodyData(request)
                let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
                let auth = json?["auth"] as? [String: Any]
                let scope = auth?["scope"] as? [String: Any]
                if scope == nil {
                    return (201, Self.unscopedTokenJSON, ["X-Subject-Token": "unscoped-token"])
                }
                let project = scope?["project"] as? [String: Any]
                XCTAssertEqual(project?["id"] as? String, "proj-1")
                XCTAssertNil(project?["domain"])
                return (201, Self.scopedTokenJSON, ["X-Subject-Token": "scoped-token"])
            }
            if path.hasSuffix("/auth/projects") {
                let forbidden = #"{"error":{"message":"You are not authorized to perform the requested action: identity:get_auth_projects.","code":403,"title":"Forbidden"}}"#
                return (403, Data(forbidden.utf8), [:])
            }
            if path.hasSuffix("/users/user-1/projects") {
                sawUserProjects = true
                let projects = #"{"projects":[{"id":"proj-1","name":"dhc123","enabled":true}]}"#
                return (200, Data(projects.utf8), [:])
            }
            return (404, Data("missing".utf8), [:])
        }

        let client = OpenStackClient(session: Self.stubSession())
        let credentials = StoredCredentials(
            username: "dhc123",
            password: "secret",
            keystoneURL: "https://iad2.dreamcompute.com:5000/v3",
            domain: "Default",
            projectName: "",
            projectID: ""
        )
        let result = try await client.authenticate(credentials: credentials)
        XCTAssertTrue(sawUserProjects)
        XCTAssertEqual(result.session?.project.id, "proj-1")
        XCTAssertEqual(result.session?.token, "scoped-token")
    }

    private static func stubSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [KeystoneStubProtocol.self]
        return URLSession(configuration: config)
    }

    private static func bodyData(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private static let unscopedTokenJSON = Data("""
    {"token":{"expires_at":"2026-12-22T00:00:00Z","user":{"id":"user-1","name":"dhc123"}}}
    """.utf8)

    private static let scopedTokenJSON = Data("""
    {"token":{"expires_at":"2026-12-22T00:00:00Z","project":{"id":"proj-1","name":"dhc123"},"user":{"id":"user-1","name":"dhc123"},"catalog":[{"type":"compute","name":"nova","endpoints":[{"interface":"public","region":"iad2","url":"https://iad2.dreamcompute.com:8774/v2.1"}]}]}}
    """.utf8)
}

final class KeystoneStubProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data, [String: String]))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (status, data, headers) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class NovaDecoderTests: XCTestCase {
    func testDecodeServersDetail() throws {
        let json = """
        {
          "servers": [
            {
              "id": "srv-1",
              "name": "demo-web-01",
              "status": "ACTIVE",
              "OS-EXT-AZ:availability_zone": "iad2",
              "OS-EXT-STS:task_state": null,
              "created": "2026-11-02T14:22:11Z",
              "image": {"id": "img-1", "name": "Ubuntu 24.04 LTS"},
              "flavor": {"id": "100", "original_name": "gp1.supersonic"},
              "addresses": {
                "public": [
                  {"addr": "10.10.4.18", "version": 4, "OS-EXT-IPS:type": "fixed"},
                  {"addr": "203.0.113.10", "version": 4, "OS-EXT-IPS:type": "floating"}
                ]
              }
            },
            {
              "id": "srv-2",
              "name": "demo-db-02",
              "status": "SHUTOFF",
              "flavor": {"id": "100"},
              "addresses": {
                "private": [
                  {"addr": "10.10.4.30", "version": 4, "OS-EXT-IPS:type": "fixed"}
                ]
              }
            }
          ]
        }
        """.data(using: .utf8)!
        let flavors = [
            "100": NovaFlavor(id: "100", name: "gp1.supersonic", vcpus: 1, ramMB: 2048, diskGB: 80)
        ]
        let servers = try NovaDecoder.decodeServers(json, flavors: flavors)
        XCTAssertEqual(servers.count, 2)
        XCTAssertEqual(servers[0].name, "demo-web-01")
        XCTAssertEqual(servers[0].status, "ACTIVE")
        XCTAssertEqual(servers[0].publicIPs, ["203.0.113.10"])
        XCTAssertEqual(servers[0].privateIPs, ["10.10.4.18"])
        XCTAssertEqual(servers[0].flavor.vcpus, 1)
        XCTAssertEqual(servers[0].regionLabel, "iad2")
        XCTAssertEqual(servers[1].status, "SHUTOFF")
        XCTAssertTrue(servers[1].publicIPs.isEmpty)
    }

    func testRemoteConsoleAndLegacyURLDecoding() throws {
        let modern = """
        {"remote_console": {"protocol": "vnc", "type": "novnc", "url": "https://iad2.dreamcompute.com:6080/vnc_auto.html?path=%3Ftoken%3Dabc"}}
        """.data(using: .utf8)!
        let modernURL = try NovaDecoder.decodeRemoteConsoleURL(modern)
        XCTAssertTrue(modernURL.absoluteString.contains("vnc_auto.html"))

        let legacy = """
        {"console": {"type": "novnc", "url": "https://iad2.dreamcompute.com:6080/vnc_auto.html?token=legacy"}}
        """.data(using: .utf8)!
        let legacyURL = try NovaDecoder.decodeRemoteConsoleURL(legacy)
        XCTAssertTrue(legacyURL.absoluteString.contains("token=legacy"))
    }

    func testConsoleOutputDecoding() throws {
        let json = """
        {"output": "Ubuntu 24.04.1 LTS demo-web-01 ttyS0\\nlogin:"}
        """.data(using: .utf8)!
        let output = try NovaDecoder.decodeConsoleOutput(json)
        XCTAssertTrue(output.contains("Ubuntu 24.04.1 LTS"))
    }
}

final class ConsoleURLParserTests: XCTestCase {
    func testPathEncodedTokenBecomesWebsockifyURL() throws {
        let parsed = try ConsoleURLParser.parse("https://iad2.dreamcompute.com:6080/vnc_auto.html?path=%3Ftoken%3Dabc123")
        XCTAssertEqual(parsed.websocketURL.scheme, "wss")
        XCTAssertEqual(parsed.websocketURL.host, "iad2.dreamcompute.com")
        XCTAssertEqual(parsed.websocketURL.port, 6080)
        XCTAssertEqual(parsed.websocketURL.path, "/websockify")
        XCTAssertEqual(parsed.token, "abc123")
        XCTAssertTrue(parsed.websocketURL.absoluteString.contains("token=abc123"))
    }

    func testDirectTokenQuery() throws {
        let parsed = try ConsoleURLParser.parse("https://iad2.dreamcompute.com:6080/vnc_auto.html?token=direct-token")
        XCTAssertEqual(parsed.token, "direct-token")
        XCTAssertEqual(parsed.websocketURL.absoluteString, "wss://iad2.dreamcompute.com:6080/websockify?token=direct-token")
    }

    func testPathWithWebsockifyPrefix() throws {
        let parsed = try ConsoleURLParser.parse("https://iad2.dreamcompute.com:6080/vnc.html?path=websockify%3Ftoken%3Dxyz")
        XCTAssertEqual(parsed.websocketURL.path, "/websockify")
        XCTAssertEqual(parsed.token, "xyz")
    }

    func testLegacyOsGetVNCConsoleURL() throws {
        let parsed = try ConsoleURLParser.parse("https://iad2.dreamcompute.com:6080/vnc_auto.html?token=legacy-token")
        XCTAssertEqual(parsed.websocketURL.absoluteString, "wss://iad2.dreamcompute.com:6080/websockify?token=legacy-token")
    }

    func testAlreadyWebSocketURL() throws {
        let parsed = try ConsoleURLParser.parse("wss://iad2.dreamcompute.com:6080/websockify?token=ready")
        XCTAssertEqual(parsed.websocketURL.absoluteString, "wss://iad2.dreamcompute.com:6080/websockify?token=ready")
        XCTAssertEqual(parsed.token, "ready")
    }

    func testDreamComputeConsoleURLKeepsWebsockifyTokenQuery() throws {
        let parsed = try ConsoleURLParser.parse("https://iad2.dreamcompute.com:6080/vnc_auto.html?token=live-token")
        XCTAssertEqual(parsed.websocketURL.absoluteString, "wss://iad2.dreamcompute.com:6080/websockify?token=live-token")
        XCTAssertEqual(parsed.originalURL.host, "iad2.dreamcompute.com")
        XCTAssertEqual(parsed.originalURL.port, 6080)
    }
}

final class ConsoleSessionAuthTests: XCTestCase {
    func testExtractsCookieTokenFromVNCAutoURL() {
        let url = URL(string: "https://iad2.dreamcompute.com:6080/vnc_auto.html?token=cookie-token")!
        XCTAssertEqual(ConsoleSessionAuth.token(from: url), "cookie-token")
        XCTAssertEqual(ConsoleSessionAuth.wsProtocols, ["binary"])
    }

    func testExtractsCookieTokenFromPathQuery() {
        let url = URL(string: "https://iad2.dreamcompute.com:6080/vnc_auto.html?path=%3Ftoken%3Dpath-token")!
        XCTAssertEqual(ConsoleSessionAuth.token(from: url), "path-token")
    }

    func testTokenCookieUsesConsoleHost() throws {
        let url = URL(string: "https://iad2.dreamcompute.com:6080/vnc_auto.html?token=cookie-token")!
        let cookie = try XCTUnwrap(ConsoleSessionAuth.tokenCookie(for: url))
        XCTAssertEqual(cookie.name, "token")
        XCTAssertEqual(cookie.value, "cookie-token")
        XCTAssertEqual(cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")), "iad2.dreamcompute.com")
        XCTAssertEqual(cookie.path, "/")
        XCTAssertTrue(cookie.isSecure)
    }

    func testBundledNoVNCUsesNativeWebSocketChannel() throws {
        let bundle = Bundle(for: AppModel.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "console", withExtension: "js", subdirectory: "Console")
                ?? bundle.resourceURL?.appendingPathComponent("Console/console.js")
        )
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("new RFB(screen, nativeChannel, { shared: true })"))
        XCTAssertTrue(source.contains("nativeWSOpen"))
        XCTAssertTrue(source.contains("nativeWSMessage"))
        XCTAssertTrue(source.contains("nativeWSClose"))
        XCTAssertTrue(source.contains("Timed out waiting for"))
        XCTAssertFalse(source.contains("class extends NativeWebSocket"))
        XCTAssertEqual(ConsoleSessionAuth.wsProtocols, ["binary"])
        XCTAssertEqual(ConsoleWebSocketBridge.binaryProtocol, "binary")
    }
}

final class ConsoleWebSocketBridgeTests: XCTestCase {
    func testNativeRequestHeadersMatchDreamComputeHandshake() throws {
        let consoleURL = URL(string: "https://iad2.dreamcompute.com:6080/vnc_auto.html?token=cookie-token")!
        let websocketURL = URL(string: "wss://iad2.dreamcompute.com:6080/websockify?token=cookie-token")!
        let request = ConsoleWebSocketBridge.makeRequest(
            websocketURL: websocketURL,
            consoleURL: consoleURL,
            token: "cookie-token"
        )
        XCTAssertEqual(request.url, websocketURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Sec-WebSocket-Protocol"), "binary")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "token=cookie-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://iad2.dreamcompute.com:6080")
    }

    func testBase64BinaryFrameRoundTrip() throws {
        let payload = Data([0x52, 0x46, 0x42, 0x20, 0x30, 0x30, 0x33, 0x2e, 0x30, 0x30, 0x38, 0x0a])
        let encoded = ConsoleWebSocketBridge.encodeFrame(payload)
        XCTAssertEqual(encoded, payload.base64EncodedString())
        let decoded = try XCTUnwrap(ConsoleWebSocketBridge.decodeFrame(encoded))
        XCTAssertEqual(decoded, payload)
        XCTAssertEqual(String(data: decoded, encoding: .utf8), "RFB 003.008\n")
    }
}

final class ConsoleKeyboardInputTests: XCTestCase {
    func testNewlineBecomesReturnAndCharactersStayText() {
        XCTAssertEqual(
            ConsoleKeyboardInput.actions(forInsert: "ab\n"),
            [.text("ab"), .namedKey("Return")]
        )
        XCTAssertEqual(
            ConsoleKeyboardInput.actions(forInsert: "\r"),
            [.namedKey("Return")]
        )
        XCTAssertEqual(
            ConsoleKeyboardInput.actions(forInsert: "ubuntu"),
            [.text("ubuntu")]
        )
    }

    func testDeleteBackwardMapsToBackSpace() {
        XCTAssertEqual(ConsoleKeyboardInput.deleteAction(), .namedKey("BackSpace"))
    }

    func testTabAndSmartQuoteNormalization() {
        XCTAssertEqual(
            ConsoleKeyboardInput.actions(forInsert: "a\tb"),
            [.text("a"), .namedKey("Tab"), .text("b")]
        )
        XCTAssertEqual(ConsoleKeyboardInput.normalize("‘A’ “B” –C—"), "'A' \"B\" -C-")
    }
}

final class RFBKeyEventTests: XCTestCase {
    func testLowercaseUsesExactASCIIKeysymWithoutShift() {
        XCTAssertEqual(
            RFBKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "a")),
            [
                Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x61]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x61])
            ]
        )
    }

    func testLowercaseLettersNeverPressShift() {
        let shiftDown = Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1])
        let shiftUp = Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1])
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            let character = Character(UnicodeScalar(scalar)!)
            let packets = RFBKeyEvent.packets(for: RFBKeyEvent.strokes(for: character))
            XCTAssertEqual(packets.count, 2, "Lowercase \(character) must be a plain key tap")
            XCTAssertFalse(packets.contains(shiftDown) || packets.contains(shiftUp))
            XCTAssertEqual(packets[0], Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, UInt8(scalar)]))
            XCTAssertEqual(packets[1], Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, UInt8(scalar)]))
        }
        XCTAssertEqual(RFBKeyEvent.normalize("ps auz"), "ps auz")
    }

    func testKeyboardCaptureKeepsLowercaseTraits() {
        let view = KeyboardCaptureView()
        XCTAssertEqual(view.autocapitalizationType, .none)
        XCTAssertEqual(view.autocorrectionType, .no)
        XCTAssertEqual(RFBKeyEvent.normalize("p"), "p")
    }

    func testUppercaseLettersWrapShiftL() {
        XCTAssertEqual(
            RFBKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "A")),
            [
                Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]),
                Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x41]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x41]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1])
            ]
        )
        for scalar in UnicodeScalar("A").value...UnicodeScalar("Z").value {
            let character = Character(UnicodeScalar(scalar)!)
            let packets = RFBKeyEvent.packets(for: RFBKeyEvent.strokes(for: character))
            XCTAssertEqual(packets.count, 4, "Expected Shift_L framing for \(character)")
            XCTAssertEqual(packets[0], Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]))
            XCTAssertEqual(packets[1], Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, UInt8(scalar)]))
            XCTAssertEqual(packets[2], Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, UInt8(scalar)]))
            XCTAssertEqual(packets[3], Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]))
        }
    }

    func testShiftedSymbolsWrapShiftL() {
        let symbols = Array("!@#$%^&*()_+{}|:\"<>?~")
        for character in symbols {
            let keysym = UInt8(character.unicodeScalars.first!.value)
            XCTAssertEqual(
                RFBKeyEvent.packets(for: RFBKeyEvent.strokes(for: character)),
                [
                    Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]),
                    Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, keysym]),
                    Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, keysym]),
                    Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1])
                ],
                "Shifted symbol \(character) must toggle Shift_L around keysym \(keysym)"
            )
        }
    }

    func testUnshiftedSymbolsUseExactKeysyms() {
        for character in Array("-=[]\\;',./`0123456789 ") {
            let keysym = UInt8(character.unicodeScalars.first!.value)
            XCTAssertEqual(
                RFBKeyEvent.packets(for: RFBKeyEvent.strokes(for: character)),
                [
                    Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, keysym]),
                    Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, keysym])
                ]
            )
        }
    }

    func testReturnTabAndBackspaceKeysyms() {
        XCTAssertEqual(RFBKeyEvent.strokes(forText: "\n"), RFBKeyEvent.tap(0xFF0D))
        XCTAssertEqual(RFBKeyEvent.strokes(forText: "\r"), RFBKeyEvent.tap(0xFF0D))
        XCTAssertEqual(RFBKeyEvent.strokes(forText: "\t"), RFBKeyEvent.tap(0xFF09))
        XCTAssertEqual(
            RFBKeyEvent.packets(for: RFBKeyEvent.tap(RFBKeyEvent.backspace)),
            [
                Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x08]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x08])
            ]
        )
    }

    func testSmartQuotesNormalizeBeforeKeyEvents() {
        XCTAssertEqual(
            RFBKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "‘x’")),
            RFBKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "'x'"))
        )
        let quote = RFBKeyEvent.packets(for: RFBKeyEvent.strokes(for: "\""))
        let letter = RFBKeyEvent.packets(for: RFBKeyEvent.strokes(for: "A"))
        let expectedQuoteA = quote + letter + quote
        XCTAssertEqual(RFBKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "“A”")), expectedQuoteA)
        XCTAssertEqual(quote.first, Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]))
        XCTAssertEqual(quote.last, Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]))
        XCTAssertEqual(RFBKeyEvent.paceNanoseconds, 12_000_000)
    }
}

final class ConsoleViewportTests: XCTestCase {
    private func fittedViewport() -> ConsoleViewport {
        ConsoleViewport(
            framebuffer: CGSize(width: 1280, height: 800),
            viewSize: CGSize(width: 400, height: 800),
            insets: ConsoleViewportInsets(top: 50, leading: 0, bottom: 150, trailing: 0)
        )
    }

    func testZoomClampsBetweenFitAndFourTimesFit() {
        var viewport = fittedViewport()
        let fit = viewport.fitScale
        XCTAssertEqual(fit, 400.0 / 1280.0, accuracy: 0.0001)
        XCTAssertEqual(ConsoleViewport.clampedZoom(fit * 0.2, fitScale: fit), fit, accuracy: 0.0001)
        XCTAssertEqual(ConsoleViewport.clampedZoom(fit * 8, fitScale: fit), fit * 4, accuracy: 0.0001)
        viewport.setZoom(fit * 9)
        XCTAssertEqual(viewport.zoomScale, fit * 4, accuracy: 0.0001)
        viewport.setZoom(fit * 0.1)
        XCTAssertEqual(viewport.zoomScale, fit, accuracy: 0.0001)
    }

    func testPinchKeepsFramebufferPointUnderMidpoint() {
        var viewport = fittedViewport()
        let anchor = CGPoint(x: viewport.visibleRect.midX, y: viewport.visibleRect.midY)
        let before = viewport.framebufferPoint(from: anchor)
        viewport.pinch(to: viewport.fitScale * 3, midpoint: anchor)
        let after = viewport.framebufferPoint(from: anchor)
        XCTAssertEqual(after.x, before.x, accuracy: 0.75)
        XCTAssertEqual(after.y, before.y, accuracy: 0.75)
        XCTAssertEqual(viewport.zoomScale, viewport.fitScale * 3, accuracy: 0.0001)
    }

    func testPanClampsToScaledFramebufferBounds() {
        var viewport = fittedViewport()
        viewport.setZoom(viewport.fitScale * 3)
        viewport.panBy(CGPoint(x: 4000, y: 4000))
        let visible = viewport.visibleRect
        let scaled = viewport.scaledSize
        XCTAssertEqual(viewport.pan.x, visible.minX, accuracy: 0.01)
        XCTAssertEqual(viewport.pan.y, visible.minY, accuracy: 0.01)
        viewport.panBy(CGPoint(x: -8000, y: -8000))
        XCTAssertEqual(viewport.pan.x, visible.maxX - scaled.width, accuracy: 0.01)
        XCTAssertEqual(viewport.pan.y, visible.maxY - scaled.height, accuracy: 0.01)
    }

    func testScreenToFramebufferConversionUsesZoomAndPan() {
        var viewport = fittedViewport()
        viewport.setZoom(viewport.fitScale * 2)
        viewport.panBy(CGPoint(x: -40, y: -30))
        let framebuffer = CGPoint(x: 320, y: 200)
        let screen = viewport.viewPoint(from: framebuffer)
        let mapped = viewport.framebufferPoint(from: screen)
        XCTAssertEqual(mapped.x, framebuffer.x, accuracy: 0.01)
        XCTAssertEqual(mapped.y, framebuffer.y, accuracy: 0.01)

        let fitted = fittedViewport()
        let center = CGPoint(x: fitted.visibleRect.midX, y: fitted.visibleRect.midY)
        let mappedCenter = fitted.framebufferPoint(from: center)
        XCTAssertEqual(mappedCenter.x, 640, accuracy: 1)
        XCTAssertEqual(mappedCenter.y, 400, accuracy: 1)
    }
}

final class RFBPointerEventTests: XCTestCase {
    func testScrollWheelPacketsPressAndRelease() {
        XCTAssertEqual(
            RFBPointerEvent.wheel(up: true, x: 10, y: 20),
            [
                Data([0x05, 0x08, 0x00, 0x0A, 0x00, 0x14]),
                Data([0x05, 0x00, 0x00, 0x0A, 0x00, 0x14])
            ]
        )
        XCTAssertEqual(
            RFBPointerEvent.wheel(up: false, x: 10, y: 20),
            [
                Data([0x05, 0x10, 0x00, 0x0A, 0x00, 0x14]),
                Data([0x05, 0x00, 0x00, 0x0A, 0x00, 0x14])
            ]
        )
    }
}

final class ConsoleKeyboardSessionTests: XCTestCase {
    func testSetEncodingsIncludesQEMUExtendedKeysAndLedState() {
        XCTAssertEqual(RFBSetEncodings.qemuExtendedKeyEvent, -258)
        XCTAssertEqual(RFBSetEncodings.qemuLedState, -261)
        XCTAssertEqual(RFBSetEncodings.requiredPseudoEncodings, [-258, -261])
        let packet = RFBSetEncodings.packet(encodings: RFBSetEncodings.requiredPseudoEncodings)
        XCTAssertEqual(
            packet,
            Data([0x02, 0x00, 0x00, 0x02, 0xFF, 0xFF, 0xFE, 0xFE, 0xFF, 0xFF, 0xFE, 0xFB])
        )
    }

    func testQEMUExtendedKeyEventFraming() {
        XCTAssertEqual(
            RFBQEMUExtendedKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "a")),
            [
                Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x61, 0x00, 0x00, 0x00, 0x1E]),
                Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x61, 0x00, 0x00, 0x00, 0x1E])
            ]
        )
        let letterCodes: [Character: UInt8] = [
            "a": 0x1E, "b": 0x30, "c": 0x2E, "d": 0x20, "e": 0x12, "f": 0x21,
            "g": 0x22, "h": 0x23, "i": 0x17, "j": 0x24, "k": 0x25, "l": 0x26,
            "m": 0x32, "n": 0x31, "o": 0x18, "p": 0x19, "q": 0x10, "r": 0x13,
            "s": 0x1F, "t": 0x14, "u": 0x16, "v": 0x2F, "w": 0x11, "x": 0x2D,
            "y": 0x15, "z": 0x2C
        ]
        for (character, code) in letterCodes {
            let keysym = UInt32(character.asciiValue!)
            XCTAssertEqual(
                RFBQEMUExtendedKeyEvent.packets(for: RFBKeyEvent.strokes(for: character)),
                [
                    extendedPacket(keysym: keysym, down: true, xt: UInt32(code)),
                    extendedPacket(keysym: keysym, down: false, xt: UInt32(code))
                ],
                "Lowercase \(character) must use the unshifted XT scancode"
            )
        }
        XCTAssertEqual(
            RFBQEMUExtendedKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "Az")),
            [
                Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xE1, 0x00, 0x00, 0x00, 0x2A]),
                Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00, 0x1E]),
                Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00, 0x1E]),
                Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1, 0x00, 0x00, 0x00, 0x2A]),
                Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x7A, 0x00, 0x00, 0x00, 0x2C]),
                Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x7A, 0x00, 0x00, 0x00, 0x2C])
            ]
        )
        let shifted: [(Character, UInt32, UInt32)] = [
            ("!", 0x21, 0x02), ("@", 0x40, 0x03), ("#", 0x23, 0x04),
            ("$", 0x24, 0x05), ("%", 0x25, 0x06)
        ]
        for (character, keysym, xt) in shifted {
            XCTAssertEqual(
                RFBQEMUExtendedKeyEvent.packets(for: RFBKeyEvent.strokes(for: character)),
                [
                    Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xE1, 0x00, 0x00, 0x00, 0x2A]),
                    extendedPacket(keysym: keysym, down: true, xt: xt),
                    extendedPacket(keysym: keysym, down: false, xt: xt),
                    Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1, 0x00, 0x00, 0x00, 0x2A])
                ],
                "Shifted symbol \(character)"
            )
        }
        XCTAssertEqual(
            RFBQEMUExtendedKeyEvent.packets(for: RFBKeyEvent.tap(RFBKeyEvent.returnKey)),
            [
                extendedPacket(keysym: 0xFF0D, down: true, xt: 0x1C),
                extendedPacket(keysym: 0xFF0D, down: false, xt: 0x1C)
            ]
        )
        XCTAssertEqual(
            RFBQEMUExtendedKeyEvent.packets(for: RFBKeyEvent.tap(RFBKeyEvent.backspace)),
            [
                extendedPacket(keysym: 0xFF08, down: true, xt: 0x0E),
                extendedPacket(keysym: 0xFF08, down: false, xt: 0x0E)
            ]
        )
        XCTAssertEqual(
            RFBQEMUExtendedKeyEvent.packets(for: ConsoleKeyboardSession.capsLockPulse()),
            [
                extendedPacket(keysym: 0xFFE5, down: true, xt: 0x3A),
                extendedPacket(keysym: 0xFFE5, down: false, xt: 0x3A)
            ]
        )
        XCTAssertEqual(RFBQEMUExtendedKeyEvent.rfbKeycode(0xE048), 0xC8)
        XCTAssertEqual(
            RFBQEMUExtendedKeyEvent.packet(keysym: 0xFF52, down: true, xtKeycode: 0xE048),
            Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0xFF, 0x52, 0x00, 0x00, 0x00, 0xC8])
        )
    }

    func testLedStateParsingAndStatelessCapsWithoutLED() {
        XCTAssertEqual(RFBQEMULedStateRect.parse(encoding: -261, payload: Data([0x04])), 0x04)
        XCTAssertNil(RFBQEMULedStateRect.parse(encoding: -261, payload: Data()))
        XCTAssertNil(RFBQEMULedStateRect.parse(encoding: -258, payload: Data([0x04])))

        var session = ConsoleCapsLockController()
        session.beginConnection()
        XCTAssertNil(session.remoteCapsLock)
        XCTAssertFalse(session.indicatorOn)
        XCTAssertTrue(session.usesStatelessToggle)

        let led = RFBQEMULedStateRect.parse(encoding: -261, payload: Data([0x04]))!
        XCTAssertTrue(session.handleLED(QEMULedState(raw: led)))
        XCTAssertTrue(session.indicatorOn)
        XCTAssertFalse(session.handleLED(QEMULedState(raw: 0x04)))

        session.beginConnection()
        XCTAssertFalse(session.indicatorOn)
        XCTAssertNil(session.remoteCapsLock)
    }

    private func extendedPacket(keysym: UInt32, down: Bool, xt: UInt32) -> Data {
        RFBQEMUExtendedKeyEvent.packet(keysym: keysym, down: down, xtKeycode: xt)
    }

    func testInitialCapsLockLEDResetsOnce() {
        var session = ConsoleCapsLockController()
        session.beginConnection()
        XCTAssertTrue(session.handleLED(QEMULedState(raw: 0x04)))
        XCTAssertEqual(
            [
                ConsoleCapsLockWire.frame(down: true, extended: false),
                ConsoleCapsLockWire.frame(down: false, extended: false)
            ],
            [
                Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE5]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE5])
            ]
        )
        XCTAssertEqual(session.remoteCapsLock, true)
        XCTAssertFalse(session.handleLED(QEMULedState(raw: 0x04)))
        XCTAssertFalse(session.handleLED(QEMULedState(raw: 0x00)))
        XCTAssertEqual(session.remoteCapsLock, false)
        XCTAssertFalse(session.beginFallbackRetry())

        session.beginConnection()
        XCTAssertFalse(session.handleLED(QEMULedState(raw: 0x00)))
        XCTAssertFalse(session.handleLED(QEMULedState(raw: 0x04)))
    }

    func testCapsLockPulseFramesHoldAndShiftRelease() async {
        XCTAssertEqual(ConsoleCapsLockWire.holdNanoseconds, 50_000_000)
        XCTAssertEqual(
            ConsoleCapsLockWire.frame(down: true, extended: true),
            Data([0xFF, 0x00, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xE5, 0x00, 0x00, 0x00, 0x3A])
        )
        XCTAssertEqual(
            ConsoleCapsLockWire.frame(down: false, extended: true),
            Data([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE5, 0x00, 0x00, 0x00, 0x3A])
        )
        XCTAssertEqual(
            ConsoleCapsLockWire.frame(down: true, extended: false),
            Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE5])
        )
        XCTAssertEqual(
            ConsoleCapsLockWire.frame(down: false, extended: false),
            Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE5])
        )

        var frames: [Data] = []
        var downAt: UInt64 = 0
        var upAt: UInt64 = 0
        let held = await ConsoleCapsLockPulseRunner.send(extended: true, releaseShift: true) { frame in
            frames.append(frame)
            if frame == ConsoleCapsLockWire.frame(down: true, extended: true) {
                downAt = DispatchTime.now().uptimeNanoseconds
            }
            if frame == ConsoleCapsLockWire.frame(down: false, extended: true) {
                upAt = DispatchTime.now().uptimeNanoseconds
            }
        }
        XCTAssertEqual(
            frames,
            [
                ConsoleCapsLockWire.shiftReleaseFrame(extended: true),
                ConsoleCapsLockWire.frame(down: true, extended: true),
                ConsoleCapsLockWire.frame(down: false, extended: true)
            ]
        )
        XCTAssertGreaterThanOrEqual(held, 45_000_000)
        XCTAssertGreaterThanOrEqual(upAt &- downAt, 45_000_000)
        XCTAssertNotEqual(frames[1], frames[2])
    }

    func testCapsLockAutoResetRetriesOnceThenStopsWhenLEDClears() {
        XCTAssertEqual(ConsoleCapsLockWire.autoResetDelayNanoseconds, 150_000_000)
        XCTAssertEqual(ConsoleCapsLockWire.retryDelayNanoseconds, 350_000_000)

        var session = ConsoleCapsLockController()
        session.beginConnection()
        XCTAssertTrue(session.handleLED(QEMULedState(raw: 0x04)))
        XCTAssertTrue(session.beginFallbackRetry())
        XCTAssertFalse(session.beginFallbackRetry())

        session.beginConnection()
        XCTAssertTrue(session.handleLED(QEMULedState(raw: 0x04)))
        XCTAssertFalse(session.handleLED(QEMULedState(raw: 0x00)))
        XCTAssertFalse(session.beginFallbackRetry())
    }

    func testModifierReleaseSequenceOnConnect() {
        XCTAssertEqual(
            RFBKeyEvent.packets(for: ConsoleKeyboardSession.modifierReleaseStrokes()),
            [
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE2]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE3]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE9]),
                Data([0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xEB])
            ]
        )
    }
}

final class ConsoleClipboardTests: XCTestCase {
    func testPasteAsTypedFormattingAndKeystrokes() {
        XCTAssertEqual(PasteAsTypedText.trim("\n  uname -a\nUbuntu!  \n\n"), "uname -a\nUbuntu!")
        XCTAssertEqual(PasteAsTypedText.trim("   \n\n"), "")
        XCTAssertEqual(PasteAsTypedText.singleLine("uname\n-a\n"), "uname -a")
        XCTAssertEqual(PasteAsTypedText.singleLine("echo\thello\nworld"), "echo hello world")
        XCTAssertEqual(PasteAsTypedText.lineCount(""), 0)
        XCTAssertEqual(PasteAsTypedText.lineCount("one\ntwo\n"), 3)

        XCTAssertEqual(PasteAsTypedText.textToType("ls -la", pressEnter: false), "ls -la")
        XCTAssertEqual(PasteAsTypedText.textToType("ls -la", pressEnter: true), "ls -la\n")
        XCTAssertEqual(PasteAsTypedText.textToType("ls -la\n", pressEnter: true), "ls -la\n")

        let withoutEnter = RFBKeyEvent.strokes(forText: PasteAsTypedText.textToType("A!", pressEnter: false))
        XCTAssertEqual(withoutEnter, RFBKeyEvent.strokes(forText: "A!"))
        XCTAssertFalse(withoutEnter.contains(RFBKeyStroke(keysym: RFBKeyEvent.returnKey, down: true)))

        let withEnter = RFBKeyEvent.strokes(forText: PasteAsTypedText.textToType("A!", pressEnter: true))
        XCTAssertEqual(
            Array(withEnter.suffix(2)),
            [
                RFBKeyStroke(keysym: RFBKeyEvent.returnKey, down: true),
                RFBKeyStroke(keysym: RFBKeyEvent.returnKey, down: false)
            ]
        )

        let multiline = RFBKeyEvent.strokes(forText: "a\tb\n")
        XCTAssertEqual(
            multiline,
            RFBKeyEvent.strokes(forText: "a")
                + RFBKeyEvent.tap(RFBKeyEvent.tab)
                + RFBKeyEvent.strokes(forText: "b")
                + RFBKeyEvent.tap(RFBKeyEvent.returnKey)
        )
        XCTAssertEqual(
            RFBKeyEvent.packets(for: RFBKeyEvent.strokes(forText: "A")).first,
            Data([0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xE1])
        )
    }

    func testPasteNormalizationKeepsCommandsAndFixesNewlines() {
        XCTAssertEqual(ConsolePasteText.normalize("uname -a\r\nUbuntu!\r"), "uname -a\nUbuntu!\n")
        XCTAssertEqual(ConsolePasteText.normalize("‘A’ “B” –C—"), "'A' \"B\" -C-")
        XCTAssertEqual(ConsoleOCRText.assemble([" 10.0.0.8 ", "", "sha256:abcd"]), "10.0.0.8\nsha256:abcd")
        XCTAssertEqual(
            ConsoleOCRText.assemble([
                ConsoleOCRText.Fragment(text: "line", minX: 0.42, midY: 0.40, height: 0.04),
                ConsoleOCRText.Fragment(text: "10.0.0.8", minX: 0.10, midY: 0.62, height: 0.04),
                ConsoleOCRText.Fragment(text: "scrollback", minX: 0.10, midY: 0.41, height: 0.04)
            ]),
            "10.0.0.8\nscrollback line"
        )
    }

    func testClientCutTextAndServerCutTextFraming() {
        XCTAssertEqual(
            RFBClientCutText.packet(text: "Hi"),
            Data([0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x48, 0x69])
        )
        let server = RFBServerCutText.packet(text: "Hi")
        XCTAssertEqual(server, Data([0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x48, 0x69]))
        XCTAssertEqual(RFBServerCutText.parse(server), "Hi")
        XCTAssertNil(RFBServerCutText.parse(Data([0x03, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF])))
        XCTAssertNil(RFBServerCutText.parse(Data([0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x48])))
    }
}

@MainActor
final class MockBiometricAuthenticator: BiometricAuthenticating {
    var kind: BiometricKind = .faceID
    var result: BiometricAuthResult = .success
    private(set) var authenticateCount = 0

    func currentKind() -> BiometricKind { kind }

    func authenticate(reason: String) async -> BiometricAuthResult {
        authenticateCount += 1
        return result
    }
}

@MainActor
final class BiometricLockManagerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var authenticator: MockBiometricAuthenticator!
    private var now: Date!

    override func setUp() {
        super.setUp()
        suiteName = "dc.lock.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        authenticator = MockBiometricAuthenticator()
        now = Date(timeIntervalSince1970: 1_700_000_000)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaultsProtectSavedCredentialsImmediately() {
        let manager = makeManager()
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(manager.timeout, .fiveMinutes)
        XCTAssertEqual(LockTimeout.immediately.seconds, 0)
        XCTAssertEqual(LockTimeout.oneMinute.seconds, 60)
        XCTAssertEqual(LockTimeout.fiveMinutes.seconds, 300)
        XCTAssertEqual(LockTimeout.fifteenMinutes.seconds, 900)
        XCTAssertEqual(LockTimeout.never.seconds, .infinity)
        XCTAssertEqual(LockTimeout.fiveMinutes.title, "5 minutes")
        XCTAssertFalse(LockTimeout.never.shouldLock(elapsed: 10_000))
        XCTAssertTrue(LockTimeout.immediately.shouldLock(elapsed: 0))
        XCTAssertFalse(LockTimeout.fiveMinutes.shouldLock(elapsed: 8))
        XCTAssertTrue(LockTimeout.fiveMinutes.shouldLock(elapsed: 300))
        XCTAssertEqual(manager.unlockTitle, "Unlock with Face ID")
        XCTAssertEqual(manager.requireTitle, "Require Face ID")
        XCTAssertEqual(manager.symbolName, "faceid")

        authenticator.kind = .touchID
        manager.refreshKind()
        XCTAssertEqual(manager.unlockTitle, "Unlock with Touch ID")
        XCTAssertEqual(manager.symbolName, "touchid")
    }

    func testColdLaunchLocksOnlyWhenProtectionApplies() {
        let manager = makeManager()
        manager.applyColdLaunch(hasSavedCredentials: true, isSignedIn: false)
        XCTAssertTrue(manager.isLocked)

        manager.noteSignedOut()
        manager.applyColdLaunch(hasSavedCredentials: false, isSignedIn: false)
        XCTAssertFalse(manager.isLocked)

        defaults.set(false, forKey: BiometricLockManager.enabledKey)
        let unlocked = makeManager()
        unlocked.applyColdLaunch(hasSavedCredentials: true, isSignedIn: true)
        XCTAssertFalse(unlocked.isLocked)
    }

    func testUnlockSuccessAndFailure() async {
        let manager = makeManager()
        manager.applyColdLaunch(hasSavedCredentials: true, isSignedIn: false)
        XCTAssertTrue(manager.isLocked)

        authenticator.result = .canceled
        await manager.unlock()
        XCTAssertTrue(manager.isLocked)
        XCTAssertNil(manager.unlockMessage)

        authenticator.result = .failure("Face ID is locked.")
        await manager.unlock()
        XCTAssertTrue(manager.isLocked)
        XCTAssertEqual(manager.unlockMessage, "Face ID is locked.")

        authenticator.result = .success
        await manager.unlock()
        XCTAssertFalse(manager.isLocked)
        XCTAssertNil(manager.unlockMessage)
    }

    func testBackgroundTimeouts() async {
        let manager = makeManager()
        manager.applyColdLaunch(hasSavedCredentials: false, isSignedIn: true)
        authenticator.result = .success
        await manager.unlock()
        XCTAssertFalse(manager.isLocked)

        manager.timeout = .immediately
        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertTrue(manager.isLocked)

        await manager.unlock()
        manager.timeout = .oneMinute
        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(59)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertFalse(manager.isLocked)

        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(60)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertTrue(manager.isLocked)

        await manager.unlock()
        manager.timeout = .fiveMinutes
        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(299)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertFalse(manager.isLocked)

        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(300)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertTrue(manager.isLocked)
    }

    func testQuickAppSwitchDoesNotLockWithFiveMinuteDefault() async {
        let manager = makeManager()
        manager.applyColdLaunch(hasSavedCredentials: false, isSignedIn: true)
        authenticator.result = .success
        await manager.unlock()
        XCTAssertEqual(manager.timeout, .fiveMinutes)

        manager.handle(visibility: .inactive, isSignedIn: true, hasSavedCredentials: true)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertFalse(manager.isLocked)

        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(8)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertFalse(manager.isLocked)

        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(301)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertTrue(manager.isLocked)
    }

    func testNeverTimeoutStaysUnlockedAfterLongBackground() async {
        let manager = makeManager()
        manager.applyColdLaunch(hasSavedCredentials: false, isSignedIn: true)
        authenticator.result = .success
        await manager.unlock()
        manager.timeout = .never
        manager.handle(visibility: .background, isSignedIn: true, hasSavedCredentials: true)
        now = now.addingTimeInterval(3_600)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertFalse(manager.isLocked)
    }

    func testInactiveShowsPrivacyCoverWithoutLocking() async {
        let manager = makeManager()
        manager.applyColdLaunch(hasSavedCredentials: false, isSignedIn: true)
        await manager.unlock()
        manager.handle(visibility: .inactive, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertTrue(manager.showsPrivacyCover)
        XCTAssertFalse(manager.isLocked)
        manager.handle(visibility: .active, isSignedIn: true, hasSavedCredentials: true)
        XCTAssertFalse(manager.showsPrivacyCover)
        XCTAssertFalse(manager.isLocked)
    }

    func testDisablingLockRequiresAuthentication() async {
        let manager = makeManager()
        XCTAssertTrue(manager.isEnabled)

        authenticator.result = .failure("Passcode required.")
        await manager.setEnabled(false)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(manager.settingsMessage, "Passcode required.")
        XCTAssertEqual(authenticator.authenticateCount, 1)

        authenticator.result = .canceled
        await manager.setEnabled(false)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertNil(manager.settingsMessage)

        authenticator.result = .success
        await manager.setEnabled(false)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertNil(manager.settingsMessage)
        XCTAssertFalse(defaults.bool(forKey: BiometricLockManager.enabledKey))
    }

    private func makeManager() -> BiometricLockManager {
        BiometricLockManager(
            authenticator: authenticator,
            defaults: defaults,
            now: { [unowned self] in self.now }
        )
    }
}

final class ConsoleScrollbackTests: XCTestCase {
    func testScreenTextKeepsVisibleRows() {
        let all = (1...8).map { "line \($0)" }.joined(separator: "\n")
        XCTAssertEqual(
            ConsoleScrollback.screenText(fromAll: all, rows: 3),
            "line 6\nline 7\nline 8"
        )
        XCTAssertEqual(ConsoleScrollback.copyAllText(all + "\n\n"), all)
    }

    func testStitchOverlappingScreensKeepsEarlierOutput() {
        let first = "alpha\nbravo\ncharlie\ndelta"
        let scrolled = "bravo\ncharlie\ndelta\necho"
        XCTAssertEqual(
            ConsoleScrollback.stitch(existing: first, incoming: scrolled),
            "alpha\nbravo\ncharlie\ndelta\necho"
        )
        let earlier = "zero\nalpha\nbravo"
        XCTAssertEqual(
            ConsoleScrollback.stitch(existing: first, incoming: earlier),
            "zero\nalpha\nbravo\ncharlie\ndelta"
        )
    }

    func testOCRCleanupFixesLsListingGarbage() {
        let garbled = """
        -РШ-r--r--  1 root root 62 Dec 21 20:2ęą config.configurable
        -rw-r--r--  1 root root 1935 Dec 21 20:2ęą hostkey.ser
        """
        let cleaned = ConsoleOCRCleanup.cleanup(garbled)
        XCTAssertTrue(cleaned.contains("-rw-r--r--"))
        XCTAssertFalse(cleaned.contains("Р"))
        XCTAssertFalse(cleaned.contains("Ш"))
        XCTAssertFalse(cleaned.contains("ę"))
        XCTAssertFalse(cleaned.contains("ą"))
    }

    func testSerialConsoleBodiesAndURLParsing() throws {
        let modern = try JSONSerialization.jsonObject(with: NovaDecoder.serialConsoleBody()) as! [String: Any]
        let remote = modern["remote_console"] as! [String: Any]
        XCTAssertEqual(remote["protocol"] as? String, "serial")
        XCTAssertEqual(remote["type"] as? String, "serial")

        let legacy = try JSONSerialization.jsonObject(with: NovaDecoder.legacySerialConsoleBody()) as! [String: Any]
        let action = legacy["os-getSerialConsole"] as! [String: Any]
        XCTAssertEqual(action["type"] as? String, "serial")

        let parsed = try ConsoleURLParser.parse("wss://iad2.dreamcompute.com:6083/?token=serial-token")
        XCTAssertEqual(parsed.websocketURL.absoluteString, "wss://iad2.dreamcompute.com:6083/?token=serial-token")
        XCTAssertEqual(parsed.token, "serial-token")

        let ws = try ConsoleURLParser.parse("ws://iad2.dreamcompute.com:6083/?token=plain")
        XCTAssertEqual(ws.websocketURL.scheme, "ws")
        XCTAssertEqual(ws.token, "plain")
    }

    func testSSHLoginDefaultsUseUbuntuAndPublicIP() {
        let login = SSHLogin.defaults(for: DemoData.servers[0])
        XCTAssertEqual(login.username, "ubuntu")
        XCTAssertEqual(login.port, 22)
        XCTAssertEqual(login.host, "203.0.113.10")
        XCTAssertTrue(SSHKeyImport.looksLikePEM("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----"))
        XCTAssertTrue(SSHKeyImport.looksLikePEM("-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----"))
        XCTAssertEqual(SSHKeyImport.normalized("  -----BEGIN OPENSSH PRIVATE KEY-----\r\nabc\r\n-----END OPENSSH PRIVATE KEY-----\r\n").contains("\r"), false)
    }

    func testSSHHostSelectionPrefersPublicIPv4OverPrivateAndIPv6() {
        let server = CloudServer(
            id: "srv-multi",
            name: "demo-web-01",
            status: "ACTIVE",
            taskState: nil,
            availabilityZone: "iad2",
            addresses: [
                NovaAddress(addr: "10.10.4.18", version: 4, kind: .fixed),
                NovaAddress(addr: "2001:db8:5:101d::42", version: 6, kind: .floating),
                NovaAddress(addr: "203.0.113.10", version: 4, kind: .fixed)
            ],
            flavor: NovaFlavor(id: "100", name: "gp1.supersonic", vcpus: 1, ramMB: 2048, diskGB: 80),
            imageName: "Ubuntu 24.04 LTS",
            created: nil
        )
        XCTAssertEqual(SSHHostSelection.preferredHost(for: server), "203.0.113.10")
        XCTAssertEqual(
            SSHHostSelection.rankedAddresses(for: server),
            ["203.0.113.10", "2001:db8:5:101d::42", "10.10.4.18"]
        )
        XCTAssertEqual(SSHLogin.defaults(for: server).host, "203.0.113.10")
        XCTAssertEqual(server.primaryAddress, "203.0.113.10")
        XCTAssertTrue(SSHHostSelection.isPublicIPv4("203.0.113.10"))
        XCTAssertTrue(SSHHostSelection.isPrivateIPv4("10.10.4.18"))
        XCTAssertTrue(SSHHostSelection.isPublicIPv6("2001:db8:5:101d::42"))
    }

    func testNovaDecoderTreatsFixedPublicIPv4AsPublic() throws {
        let json = """
        {
          "servers": [
            {
              "id": "srv-public-fixed",
              "name": "demo-web-01",
              "status": "ACTIVE",
              "flavor": {"id": "100"},
              "addresses": {
                "public": [
                  {"addr": "203.0.113.99", "version": 4, "OS-EXT-IPS:type": "fixed"},
                  {"addr": "2001:db8:5:101d::99", "version": 6, "OS-EXT-IPS:type": "fixed"}
                ],
                "private": [
                  {"addr": "10.10.4.18", "version": 4, "OS-EXT-IPS:type": "fixed"}
                ]
              }
            }
          ]
        }
        """.data(using: .utf8)!
        let servers = try NovaDecoder.decodeServers(json, flavors: [:])
        XCTAssertEqual(servers[0].publicIPs.contains("203.0.113.99"), true)
        XCTAssertEqual(SSHHostSelection.preferredHost(for: servers[0]), "203.0.113.99")
        XCTAssertEqual(servers[0].privateIPs, ["10.10.4.18"])
    }

    func testSSHDiagnosticsNeverHideTheUnderlyingError() {
        struct OpaqueSSHFailure: Error {}
        let formatted = SSHDiagnostics.format(OpaqueSSHFailure(), login: SSHLogin.defaults(for: DemoData.servers[0]))
        XCTAssertTrue(formatted.contains("SSH connection failed"))
        XCTAssertTrue(formatted.contains("OpaqueSSHFailure"))
        XCTAssertTrue(formatted.contains("Hint:"))
        XCTAssertFalse(SSHDiagnostics.detailedMessage(OpaqueSSHFailure()).isEmpty)

        let passwordHint = SSHDiagnostics.hint(for: SSHSessionError.missingCredentials, login: nil) ?? ""
        XCTAssertTrue(passwordHint.contains("SSH private key") || passwordHint.contains("ubuntu"))

        let keyError = SSHSessionError.key("bad key")
        XCTAssertEqual(SSHDiagnostics.detailedMessage(keyError), "bad key")
        XCTAssertEqual(SSHDiagnostics.headerStatus(for: keyError), "bad key")
    }

    func testSSHKeyImportClassifiesOpenSSHAndPEM() {
        XCTAssertTrue(SSHKeyImport.looksLikePEM("-----BEGIN OPENSSH PRIVATE KEY-----\nMII\n-----END OPENSSH PRIVATE KEY-----"))
        XCTAssertTrue(SSHKeyImport.looksLikePEM("-----BEGIN PRIVATE KEY-----\nMII\n-----END PRIVATE KEY-----"))
        XCTAssertFalse(SSHKeyImport.looksLikePEM("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI"))
        XCTAssertEqual(SSHKeyImport.ImportError.unsupported.errorDescription?.contains("ECDSA"), true)
        XCTAssertThrowsError(try SSHKeyLoader.authentication(username: "ubuntu", keyText: "not-a-key", passphrase: ""))
    }

    func testSerialWebSocketRequestAdvertisesBinaryAndBase64() {
        let consoleURL = URL(string: "wss://iad2.dreamcompute.com:6083/?token=serial-token")!
        let request = ConsoleWebSocketBridge.makeRequest(
            websocketURL: consoleURL,
            consoleURL: consoleURL,
            token: "serial-token",
            protocols: ["binary", "base64"]
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Sec-WebSocket-Protocol"), "binary, base64")
    }
}

final class TerminalHeaderActionsTests: XCTestCase {
    func testTerminalChromeInsetsKeepTextAndKeysOffTheBezel() {
        XCTAssertEqual(TerminalChromeLayout.headerLeadingPadding, 16)
        XCTAssertEqual(TerminalChromeLayout.headerTrailingPadding, 12)
        XCTAssertEqual(TerminalChromeLayout.terminalHorizontalPadding, 12)
        XCTAssertEqual(TerminalChromeLayout.accessoryHorizontalPadding, 12)

        let duoPortraitWidth: CGFloat = 430
        let content = TerminalChromeLayout.contentWidth(
            containerWidth: duoPortraitWidth,
            safeLeading: 0,
            safeTrailing: 0,
            innerPadding: TerminalChromeLayout.terminalHorizontalPadding
        )
        XCTAssertEqual(content, 406)
        XCTAssertEqual(TerminalChromeLayout.columns(contentWidth: content, cellWidth: 7.8), 52)
        XCTAssertLessThan(
            TerminalChromeLayout.columns(contentWidth: content, cellWidth: 7.8),
            TerminalChromeLayout.columns(contentWidth: duoPortraitWidth, cellWidth: 7.8)
        )
    }

    func testHeaderMenusExposeCopyAndPasteActions() {
        XCTAssertEqual(TerminalHeaderActions.copyButtonTitle, "Copy")
        XCTAssertEqual(TerminalHeaderActions.pasteButtonTitle, "Paste")
        XCTAssertEqual(TerminalHeaderActions.copyMenuItems, ["Copy Screen", "Copy All", "Copy Error"])
        XCTAssertEqual(TerminalHeaderActions.pasteMenuItems, ["Paste", "Paste & Run"])
        XCTAssertEqual(TerminalHeaderActions.CopyKind.allCases.map(\.rawValue), TerminalHeaderActions.copyMenuItems)
        XCTAssertEqual(TerminalHeaderActions.PasteKind.allCases.map(\.rawValue), TerminalHeaderActions.pasteMenuItems)
        XCTAssertFalse(TerminalHeaderActions.PasteKind.paste.pressesEnter)
        XCTAssertTrue(TerminalHeaderActions.PasteKind.pasteAndRun.pressesEnter)
    }

    func testPasteSendsClipboardWithoutEnterAndPasteAndRunAppendsReturn() {
        XCTAssertEqual(TerminalHeaderActions.payload(for: "uname -a", pressEnter: false), "uname -a")
        XCTAssertEqual(TerminalHeaderActions.payload(for: "uname -a", pressEnter: true), "uname -a\r")
        XCTAssertEqual(TerminalHeaderActions.payload(for: "uname -a\n", pressEnter: true), "uname -a\n")
        XCTAssertEqual(TerminalHeaderActions.payload(for: "uname -a\r", pressEnter: true), "uname -a\r")
    }

    func testPasteOutcomeRequiresConnectedSessionAndClipboardText() {
        XCTAssertEqual(
            TerminalHeaderActions.pasteOutcome(
                clipboard: "uptime",
                pressEnter: false,
                status: "SSH connected",
                isDemo: false,
                kind: .ssh
            ),
            .send("uptime")
        )
        XCTAssertEqual(
            TerminalHeaderActions.pasteOutcome(
                clipboard: "uptime",
                pressEnter: true,
                status: "SSH connected",
                isDemo: false,
                kind: .ssh
            ),
            .send("uptime\r")
        )
        XCTAssertEqual(
            TerminalHeaderActions.pasteOutcome(
                clipboard: "",
                pressEnter: false,
                status: "SSH connected",
                isDemo: false,
                kind: .ssh
            ),
            .emptyClipboard
        )
        XCTAssertEqual(
            TerminalHeaderActions.pasteOutcome(
                clipboard: nil,
                pressEnter: true,
                status: "SSH connected",
                isDemo: false,
                kind: .ssh
            ),
            .emptyClipboard
        )
        XCTAssertEqual(
            TerminalHeaderActions.pasteOutcome(
                clipboard: "uptime",
                pressEnter: false,
                status: "Connecting ubuntu@203.0.113.10:22…",
                isDemo: false,
                kind: .ssh
            ),
            .notConnected
        )
        XCTAssertEqual(
            TerminalHeaderActions.pasteOutcome(
                clipboard: "uptime",
                pressEnter: false,
                status: "Demo SSH · select text directly",
                isDemo: true,
                kind: .ssh
            ),
            .send("uptime")
        )
        XCTAssertTrue(
            TerminalHeaderActions.isSessionReady(
                status: "Serial console connected",
                isDemo: false,
                kind: .serial
            )
        )
        XCTAssertFalse(
            TerminalHeaderActions.isSessionReady(
                status: "Connecting serial console…",
                isDemo: false,
                kind: .serial
            )
        )
    }

    func testPasteAndCopyToastsDescribeEmptyClipboardAndDisconnects() {
        XCTAssertEqual(
            TerminalHeaderActions.toast(for: .emptyClipboard, pressEnter: false),
            "Clipboard is empty"
        )
        XCTAssertEqual(
            TerminalHeaderActions.toast(for: .notConnected, pressEnter: true),
            "Session is not connected"
        )
        XCTAssertEqual(
            TerminalHeaderActions.toast(for: .send("uname -a"), pressEnter: false),
            "Pasted 8 chars"
        )
        XCTAssertEqual(
            TerminalHeaderActions.toast(for: .send("uname -a\r"), pressEnter: true),
            "Pasted 8 chars and ran"
        )
        XCTAssertEqual(TerminalHeaderActions.copyToast(for: ""), "Nothing to copy")
        XCTAssertEqual(TerminalHeaderActions.copyToast(for: "abc"), "Copied 3 chars")
    }

    func testDemoFleetUsesSanitizedNamesAndDocumentationAddresses() {
        XCTAssertEqual(DemoData.servers.map(\.name), [
            "demo-web-01", "demo-api-02", "demo-db-02", "demo-build-ci", "demo-legacy-tty"
        ])
        XCTAssertEqual(SSHLogin.defaults(for: DemoData.servers[0]).host, "203.0.113.10")
        XCTAssertFalse(DemoData.servers.contains(where: { $0.name == "HPitSHS1" }))
        XCTAssertTrue(DemoTerminal.banner(server: DemoData.servers[0], kind: "SSH").contains("203.0.113.8"))
        XCTAssertTrue(DemoTerminal.history(server: DemoData.servers[0]).contains("demo-web-01"))
    }
}

final class SSHSessionLifecycleTests: XCTestCase {
    func testBackgroundGraceStartsKeepaliveWindowAndEndsOnForeground() {
        let connected = SSHSessionLifecycle.reduce(phase: .idle, event: .connected, autoReconnectEnabled: true)
        XCTAssertEqual(connected.phase, .connected)
        XCTAssertTrue(connected.startKeepalives)

        let background = SSHSessionLifecycle.reduce(
            phase: .connected,
            event: .enteredBackground(sshConnected: true),
            autoReconnectEnabled: true
        )
        XCTAssertEqual(background.phase, .backgroundGrace)
        XCTAssertTrue(background.beginBackgroundTask)
        XCTAssertTrue(background.startKeepalives)
        XCTAssertEqual(SSHSessionLifecycle.keepaliveInterval, 15)
        XCTAssertEqual(SSHSessionLifecycle.backgroundGraceSeconds, 30)

        let foreground = SSHSessionLifecycle.reduce(
            phase: .backgroundGrace,
            event: .enteredForeground,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(foreground.phase, .connected)
        XCTAssertTrue(foreground.endBackgroundTask)
        XCTAssertFalse(foreground.autoReconnect)
        XCTAssertNil(foreground.statusLine)
    }

    func testBackgroundExpirationSuspendsWithoutClearingScrollback() {
        let expired = SSHSessionLifecycle.reduce(
            phase: .backgroundGrace,
            event: .backgroundExpired,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(expired.phase, .suspended)
        XCTAssertTrue(expired.endBackgroundTask)
        XCTAssertTrue(expired.stopKeepalives)
        XCTAssertTrue(expired.preserveScrollback)
        XCTAssertFalse(expired.autoReconnect)
    }

    func testForegroundReconnectPreservesScrollbackWhenSocketDied() {
        let closed = SSHSessionLifecycle.reduce(
            phase: .backgroundGrace,
            event: .socketClosed,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(closed.phase, .suspended)
        XCTAssertTrue(closed.preserveScrollback)

        let reconnect = SSHSessionLifecycle.reduce(
            phase: .suspended,
            event: .enteredForeground,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(reconnect.phase, .reconnecting)
        XCTAssertTrue(reconnect.autoReconnect)
        XCTAssertTrue(reconnect.preserveScrollback)
        XCTAssertEqual(reconnect.statusLine, "[Reconnecting...]")

        let restored = SSHSessionLifecycle.reduce(
            phase: .reconnecting,
            event: .reconnectSucceeded,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(restored.phase, .connected)
        XCTAssertEqual(restored.statusLine, "[Reconnected]")
        XCTAssertTrue(restored.startKeepalives)
        XCTAssertTrue(restored.preserveScrollback)
    }

    func testAutoReconnectToggleAndUserStopSkipReconnect() {
        let disabled = SSHSessionLifecycle.reduce(
            phase: .suspended,
            event: .enteredForeground,
            autoReconnectEnabled: false
        )
        XCTAssertEqual(disabled.phase, .disconnected)
        XCTAssertFalse(disabled.autoReconnect)

        let stopped = SSHSessionLifecycle.reduce(
            phase: .connected,
            event: .userStopped,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(stopped.phase, .idle)
        XCTAssertTrue(stopped.endBackgroundTask)
        XCTAssertTrue(stopped.stopKeepalives)

        let failed = SSHSessionLifecycle.reduce(
            phase: .reconnecting,
            event: .reconnectFailed,
            autoReconnectEnabled: true
        )
        XCTAssertEqual(failed.phase, .disconnected)
        XCTAssertTrue(failed.preserveScrollback)
    }

    func testSSHAutoReconnectDefaultsOnAndPersists() {
        let suite = "dc.tests.ssh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(AppSettings.load(from: defaults).sshAutoReconnect)
        var settings = AppSettings.default
        settings.sshAutoReconnect = false
        settings.save(to: defaults)
        XCTAssertFalse(AppSettings.load(from: defaults).sshAutoReconnect)
    }
}
