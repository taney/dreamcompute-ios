import Foundation

enum JumpScreensURLBuilder {
    static func jumpVNC(host: String, port: Int, title: String, gestureProfile: String = "trackpad") -> URL {
        jumpURL(items: [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "protocol", value: "vnc"),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "gestureprofile", value: gestureProfile)
        ])
    }

    static func jumpSSH(host: String, port: Int = 22, title: String) -> URL {
        jumpURL(items: [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "protocol", value: "ssh"),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "title", value: title)
        ])
    }

    private static func jumpURL(items: [URLQueryItem]) -> URL {
        var components = URLComponents()
        components.queryItems = items
        let query = components.percentEncodedQuery ?? ""
        return URL(string: "jump://?\(query)") ?? URL(string: "jump://")!
    }

    static func screens(host: String, port: Int) -> URL {
        URL(string: "screens://\(host):\(port)") ?? URL(string: "screens://")!
    }

    static func vnc(host: String, port: Int) -> URL {
        URL(string: "vnc://\(host):\(port)") ?? URL(string: "vnc://")!
    }

    static func ssh(host: String, port: Int = 22) -> URL {
        URL(string: "ssh://\(host):\(port)") ?? URL(string: "ssh://")!
    }

    static func directLinks(host: String, vncPort: Int, sshPort: Int, title: String) -> [HandoffLink] {
        [
            HandoffLink(
                title: "Jump Desktop VNC",
                subtitle: "Trackpad profile",
                url: jumpVNC(host: host, port: vncPort, title: title)
            ),
            HandoffLink(
                title: "Jump Desktop SSH",
                subtitle: "Port \(sshPort)",
                url: jumpSSH(host: host, port: sshPort, title: title)
            ),
            HandoffLink(
                title: "Screens 5",
                subtitle: "screens://\(host):\(vncPort)",
                url: screens(host: host, port: vncPort)
            ),
            HandoffLink(
                title: "Standard VNC",
                subtitle: "vnc://\(host):\(vncPort)",
                url: vnc(host: host, port: vncPort)
            ),
            HandoffLink(
                title: "SSH",
                subtitle: "ssh://\(host):\(sshPort)",
                url: ssh(host: host, port: sshPort)
            )
        ]
    }

    static func bridgeLinks(port: Int, title: String) -> [HandoffLink] {
        [
            HandoffLink(
                title: "Jump Desktop via Bridge",
                subtitle: "127.0.0.1:\(port) · trackpad",
                url: jumpVNC(host: "127.0.0.1", port: port, title: title)
            ),
            HandoffLink(
                title: "Standard VNC via Bridge",
                subtitle: "vnc://127.0.0.1:\(port)",
                url: vnc(host: "127.0.0.1", port: port)
            ),
            HandoffLink(
                title: "Screens via Bridge",
                subtitle: "screens://127.0.0.1:\(port)",
                url: screens(host: "127.0.0.1", port: port)
            )
        ]
    }
}
