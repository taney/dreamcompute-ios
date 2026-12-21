import Foundation

enum KeystoneParserError: Error, Equatable {
    case malformed
    case missingToken
    case noProjects
}

enum KeystoneParser {
    static func subjectToken(from response: HTTPURLResponse) -> String? {
        for (key, value) in response.allHeaderFields {
            let name = String(describing: key)
            if name.caseInsensitiveCompare("X-Subject-Token") == .orderedSame {
                let token = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
                return token.isEmpty ? nil : token
            }
        }
        return nil
    }

    static func decodeTokenBody(_ data: Data) throws -> KeystoneTokenBody {
        guard !data.isEmpty else { throw KeystoneParserError.malformed }
        do {
            let envelope = try JSONDecoder().decode(TokenEnvelope.self, from: data)
            return KeystoneTokenBody(envelope.token)
        } catch {
            throw KeystoneParserError.malformed
        }
    }

    static func decodeProjects(_ data: Data) throws -> [OpenStackProject] {
        do {
            let envelope = try JSONDecoder().decode(ProjectsEnvelope.self, from: data)
            return envelope.projects.map { item in
                OpenStackProject(
                    id: item.id,
                    name: item.name ?? item.id,
                    enabled: item.enabled ?? true,
                    domainID: item.domain_id
                )
            }
        } catch {
            throw KeystoneParserError.malformed
        }
    }

    static func computeEndpoint(in token: KeystoneTokenBody, fallback: URL) -> ComputeEndpoint {
        let services = token.catalog ?? []
        let compute = services.first { service in
            let type = service.type.lowercased()
            let name = (service.name ?? "").lowercased()
            return type == "compute" || name == "nova"
        }
        let endpoints = compute?.endpoints ?? []
        let preferred = endpoints.first { $0.interface.lowercased() == "public" }
            ?? endpoints.first { $0.interface.lowercased() == "internal" }
            ?? endpoints.first
        if let preferred, let url = URL(string: preferred.url) {
            return ComputeEndpoint(
                url: url,
                region: preferred.region ?? preferred.region_id,
                usedFallback: false
            )
        }
        return ComputeEndpoint(url: fallback, region: "iad2", usedFallback: true)
    }

    static func unscopedAuthBody(username: String, password: String, domain: String) -> Data {
        let body: [String: Any] = [
            "auth": [
                "identity": [
                    "methods": ["password"],
                    "password": [
                        "user": [
                            "name": username,
                            "domain": ["name": domain.isEmpty ? AuthEndpoint.defaultDomain : domain],
                            "password": password
                        ]
                    ]
                ]
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func defaultProjectID(in token: KeystoneTokenBody) -> String? {
        if let projectID = token.projectID, !projectID.isEmpty {
            return projectID
        }
        if let defaultID = token.userDefaultProjectID, !defaultID.isEmpty {
            return defaultID
        }
        return nil
    }

    static func scopedAuthBody(
        token: String,
        projectID: String?,
        projectName: String?,
        domain: String,
        projectDomain: String? = nil
    ) -> Data {
        var project: [String: Any] = [:]
        if let projectID, !projectID.isEmpty {
            // Keystone accepts a project id without a domain.
            project["id"] = projectID
        } else if let projectName, !projectName.isEmpty {
            project["name"] = projectName
            let scopeDomain = resolvedProjectDomain(projectDomain: projectDomain, userDomain: domain)
            project["domain"] = ["name": scopeDomain]
        }
        let body: [String: Any] = [
            "auth": [
                "identity": [
                    "methods": ["token"],
                    "token": ["id": token]
                ],
                "scope": [
                    "project": project
                ]
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func resolvedProjectDomain(projectDomain: String?, userDomain: String) -> String {
        if let projectDomain {
            let trimmed = projectDomain.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let trimmedUser = userDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedUser.isEmpty ? AuthEndpoint.defaultDomain : trimmedUser
    }
}

struct KeystoneTokenBody: Equatable {
    var expiresAt: String?
    var projectID: String?
    var projectName: String?
    var userID: String?
    var userName: String?
    var userDefaultProjectID: String?
    var catalog: [CatalogService]?
}

struct CatalogService: Equatable {
    var type: String
    var name: String?
    var endpoints: [CatalogEndpointDTO]
}

struct CatalogEndpointDTO: Equatable {
    var interface: String
    var region: String?
    var region_id: String?
    var url: String
}

private struct TokenEnvelope: Decodable {
    var token: TokenDTO
}

private struct TokenDTO: Decodable {
    var expires_at: String?
    var project: ProjectDTO?
    var user: UserDTO?
    var catalog: [ServiceDTO]?
}

private struct UserDTO: Decodable {
    var id: String?
    var name: String?
    var default_project_id: String?
}

private struct ProjectDTO: Decodable {
    var id: String?
    var name: String?
}

private struct ServiceDTO: Decodable {
    var type: String
    var name: String?
    var endpoints: [EndpointDTO]
}

private struct EndpointDTO: Decodable {
    var interface: String?
    var region: String?
    var region_id: String?
    var url: String
}

extension KeystoneTokenBody {
    fileprivate init(_ dto: TokenDTO) {
        self.expiresAt = dto.expires_at
        self.projectID = dto.project?.id
        self.projectName = dto.project?.name
        self.userID = dto.user?.id
        self.userName = dto.user?.name
        self.userDefaultProjectID = dto.user?.default_project_id
        self.catalog = dto.catalog?.map { service in
            CatalogService(
                type: service.type,
                name: service.name,
                endpoints: service.endpoints.map { endpoint in
                    CatalogEndpointDTO(
                        interface: endpoint.interface ?? "public",
                        region: endpoint.region,
                        region_id: endpoint.region_id,
                        url: endpoint.url
                    )
                }
            )
        }
    }
}

private struct ProjectsEnvelope: Decodable {
    var projects: [ProjectItemDTO]
}

private struct ProjectItemDTO: Decodable {
    var id: String
    var name: String?
    var enabled: Bool?
    var domain_id: String?
}
