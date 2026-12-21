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
    }
}

final class NovaDecoderTests: XCTestCase {
    func testDecodeServersDetail() throws {
        let json = """
        {
          "servers": [
            {
              "id": "srv-1",
              "name": "ubuntu-web-01",
              "status": "ACTIVE",
              "OS-EXT-AZ:availability_zone": "iad2",
              "OS-EXT-STS:task_state": null,
              "created": "2026-11-02T14:22:11Z",
              "image": {"id": "img-1", "name": "Ubuntu 24.04 LTS"},
              "flavor": {"id": "100", "original_name": "gp1.supersonic"},
              "addresses": {
                "public": [
                  {"addr": "10.10.4.18", "version": 4, "OS-EXT-IPS:type": "fixed"},
                  {"addr": "173.236.214.21", "version": 4, "OS-EXT-IPS:type": "floating"}
                ]
              }
            },
            {
              "id": "srv-2",
              "name": "ubuntu-db-01",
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
        XCTAssertEqual(servers[0].name, "ubuntu-web-01")
        XCTAssertEqual(servers[0].status, "ACTIVE")
        XCTAssertEqual(servers[0].publicIPs, ["173.236.214.21"])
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
        {"output": "Ubuntu 24.04.1 LTS ubuntu-web-01 ttyS0\\nlogin:"}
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
}

final class JumpScreensURLBuilderTests: XCTestCase {
    func testJumpDesktopVNCAndSSH() {
        let vnc = JumpScreensURLBuilder.jumpVNC(host: "173.236.214.21", port: 5900, title: "ubuntu-web-01")
        XCTAssertEqual(vnc.scheme, "jump")
        XCTAssertTrue(vnc.absoluteString.hasPrefix("jump://?"))
        let items = URLComponents(url: vnc, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "host" })?.value, "173.236.214.21")
        XCTAssertEqual(items.first(where: { $0.name == "protocol" })?.value, "vnc")
        XCTAssertEqual(items.first(where: { $0.name == "port" })?.value, "5900")
        XCTAssertEqual(items.first(where: { $0.name == "title" })?.value, "ubuntu-web-01")
        XCTAssertEqual(items.first(where: { $0.name == "gestureprofile" })?.value, "trackpad")

        let ssh = JumpScreensURLBuilder.jumpSSH(host: "173.236.214.21", title: "ubuntu-web-01")
        let sshItems = URLComponents(url: ssh, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(sshItems.first(where: { $0.name == "protocol" })?.value, "ssh")
        XCTAssertEqual(sshItems.first(where: { $0.name == "port" })?.value, "22")
    }

    func testScreensAndStandardSchemes() {
        XCTAssertEqual(JumpScreensURLBuilder.screens(host: "10.0.0.8", port: 5901).absoluteString, "screens://10.0.0.8:5901")
        XCTAssertEqual(JumpScreensURLBuilder.vnc(host: "10.0.0.8", port: 5901).absoluteString, "vnc://10.0.0.8:5901")
        XCTAssertEqual(JumpScreensURLBuilder.ssh(host: "10.0.0.8", port: 22).absoluteString, "ssh://10.0.0.8:22")
    }

    func testBridgeLinksUseLoopback() {
        let links = JumpScreensURLBuilder.bridgeLinks(port: 5901, title: "ubuntu-web-01")
        XCTAssertTrue(links.contains(where: { $0.url.absoluteString.contains("127.0.0.1") && $0.url.scheme == "jump" }))
        XCTAssertTrue(links.contains(where: { $0.url.absoluteString == "vnc://127.0.0.1:5901" }))
    }
}

final class BridgeFramingTests: XCTestCase {
    func testBinaryPassthroughAndChunking() {
        let payload = Data((0..<40).map { UInt8($0) })
        let frames = BridgeFraming.encodeFrames(fromTCP: payload, subprotocol: .binary, chunkSize: 16)
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[0].count, 16)
        XCTAssertEqual(frames[2].count, 8)
        let decoded = BridgeFraming.decodeFrames(frames, subprotocol: .binary)
        XCTAssertEqual(decoded, payload)
    }

    func testBase64RoundTrip() {
        let payload = Data("RFB 003.008\n".utf8)
        let encoded = BridgeFraming.tcpToWebSocketPayload(payload, subprotocol: .base64)
        XCTAssertEqual(String(data: encoded, encoding: .utf8), payload.base64EncodedString())
        let decoded = BridgeFraming.webSocketToTCPPayload(encoded, subprotocol: .base64)
        XCTAssertEqual(decoded, payload)
    }

    func testDetectSubprotocol() {
        XCTAssertEqual(BridgeFraming.detectSubprotocol("binary"), .binary)
        XCTAssertEqual(BridgeFraming.detectSubprotocol("base64"), .base64)
        XCTAssertEqual(BridgeFraming.detectSubprotocol(nil), .binary)
    }
}
