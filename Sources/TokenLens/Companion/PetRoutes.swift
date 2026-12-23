import Foundation

struct PetRoutes {
    static func thread(_ id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/" + id)
    }
    static func compose(_ prompt: String, folder: String? = nil) -> URL {
        var c = URLComponents(string: "codex://threads/new")!
        var q = [URLQueryItem]()
        if !prompt.isEmpty { q.append(URLQueryItem(name: "prompt", value: prompt)) }
        if let folder = folder, folder.hasPrefix("/") { q.append(URLQueryItem(name: "path", value: folder)) }
        if !q.isEmpty {
            c.queryItems = q
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return c.url!
    }
}
