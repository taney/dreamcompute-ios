import Foundation

enum DemoData {
    static let project = OpenStackProject(
        id: "demo-project",
        name: "dreamcompute-demo",
        enabled: true,
        domainID: "default"
    )

    static let servers: [CloudServer] = [
        CloudServer(
            id: "a1b2c3d4-1111-4aaa-8bbb-000000000001",
            name: "ubuntu-web-01",
            status: "ACTIVE",
            taskState: nil,
            availabilityZone: "iad2",
            addresses: [
                NovaAddress(addr: "173.236.214.21", version: 4, kind: .floating),
                NovaAddress(addr: "10.10.4.18", version: 4, kind: .fixed)
            ],
            flavor: NovaFlavor(id: "gp1.supersonic", name: "gp1.supersonic", vcpus: 1, ramMB: 2048, diskGB: 80),
            imageName: "Ubuntu 24.04 LTS",
            created: "2026-11-02T14:22:11Z"
        ),
        CloudServer(
            id: "a1b2c3d4-1111-4aaa-8bbb-000000000002",
            name: "ubuntu-api-02",
            status: "ACTIVE",
            taskState: nil,
            availabilityZone: "iad2",
            addresses: [
                NovaAddress(addr: "173.236.214.44", version: 4, kind: .floating),
                NovaAddress(addr: "10.10.4.22", version: 4, kind: .fixed)
            ],
            flavor: NovaFlavor(id: "gp1.subsonic", name: "gp1.subsonic", vcpus: 1, ramMB: 1024, diskGB: 40),
            imageName: "Ubuntu 24.04 LTS",
            created: "2026-10-18T09:04:55Z"
        ),
        CloudServer(
            id: "a1b2c3d4-1111-4aaa-8bbb-000000000003",
            name: "ubuntu-db-01",
            status: "SHUTOFF",
            taskState: nil,
            availabilityZone: "iad2",
            addresses: [
                NovaAddress(addr: "10.10.4.30", version: 4, kind: .fixed)
            ],
            flavor: NovaFlavor(id: "gp1.supersonic", name: "gp1.supersonic", vcpus: 2, ramMB: 4096, diskGB: 80),
            imageName: "Ubuntu 24.04 LTS",
            created: "2026-09-07T21:11:03Z"
        ),
        CloudServer(
            id: "a1b2c3d4-1111-4aaa-8bbb-000000000004",
            name: "ubuntu-build-ci",
            status: "REBOOT",
            taskState: "rebooting",
            availabilityZone: "iad2",
            addresses: [
                NovaAddress(addr: "173.236.215.8", version: 4, kind: .floating),
                NovaAddress(addr: "10.10.4.41", version: 4, kind: .fixed)
            ],
            flavor: NovaFlavor(id: "gp1.lightspeed", name: "gp1.lightspeed", vcpus: 4, ramMB: 8192, diskGB: 160),
            imageName: "Ubuntu 24.04 LTS",
            created: "2026-12-01T03:40:19Z"
        ),
        CloudServer(
            id: "a1b2c3d4-1111-4aaa-8bbb-000000000005",
            name: "ubuntu-legacy-tty",
            status: "ERROR",
            taskState: nil,
            availabilityZone: "iad2",
            addresses: [
                NovaAddress(addr: "10.10.4.55", version: 4, kind: .fixed)
            ],
            flavor: NovaFlavor(id: "gp1.subsonic", name: "gp1.subsonic", vcpus: 1, ramMB: 1024, diskGB: 40),
            imageName: "Ubuntu 24.04 LTS",
            created: "2026-08-12T16:28:44Z"
        )
    ]

    static func consoleLog(for server: CloudServer) -> String {
        """
        [    0.000000] Linux version 6.8.0-51-generic (buildd@lcy02-amd64-079)
        [    0.412331] Command line: BOOT_IMAGE=/boot/vmlinuz-6.8.0-51-generic root=LABEL=cloudimg-rootfs
        [    1.204118] systemd[1]: Detected virtualization openstack.
        [    2.881002] cloud-init[612]: Cloud-init v. 24.3 running 'init-local'
        [    4.550219] systemd[1]: Reached target Multi-User System.
        Ubuntu 24.04.1 LTS \(server.name) ttyS0

        \(server.name) login: ubuntu
        Password:
        Last login: Sun Dec 20 18:04:12 UTC 2026 from 10.10.0.4
        ubuntu@\(server.name):~$ uname -a
        Linux \(server.name) 6.8.0-51-generic #52-Ubuntu SMP x86_64 GNU/Linux
        ubuntu@\(server.name):~$ 
        """
    }

    static func demoConsoleURL(for server: CloudServer) -> URL {
        URL(string: "https://iad2.dreamcompute.com:6080/vnc_auto.html?path=%3Ftoken%3Ddemo-\(server.id)")!
    }
}
