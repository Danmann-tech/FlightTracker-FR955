import FlightKit
import Foundation

enum BuildError: LocalizedError {
    case setup(String), github(String), download(String)
    var errorDescription: String? {
        switch self {
        case .setup(let s), .github(let s), .download(let s): return s
        }
    }
}

/// Runs the repository's "Build zone pack" workflow (.github/workflows/build-pack.yml)
/// and downloads the published pack from GitHub Pages.
struct PackBuilder {
    var repo: String          // owner/name
    var token: String         // fine-grained token: Actions read and write on this repository only
    var packURL: String       // https://<owner>.github.io/<repo>/<PACK_TOKEN>/pack.json
    var session: URLSession = .shared

    static let workflow = "build-pack.yml"

    struct Run { var number: Int; var seconds: Int }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)\(path)") else { throw BuildError.setup("Check the repository name") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let b = body {
            r.httpBody = try JSONSerialization.data(withJSONObject: b)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func json(_ r: URLRequest) async throws -> [String: Any] {
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["message"] as? String ?? ""
            switch code {
            case 401: throw BuildError.github("GitHub refused the token (401). Check it in Settings.")
            case 403: throw BuildError.github("The token may not run workflows (403). \(msg)")
            case 404: throw BuildError.github("Repository or workflow not found (404). Check Settings.")
            case 422: throw BuildError.github("GitHub rejected the inputs (422). \(msg)")
            default: throw BuildError.github("GitHub error \(code). \(msg)")
            }
        }
        if d.isEmpty { return [:] }
        return (try JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
    }

    /// Starts the workflow and waits until the run (build and Pages deploy) has finished.
    @MainActor func runWorkflow(trip: PlannedTrip, status: @escaping @MainActor (String) -> Void) async throws -> Run {
        guard !repo.isEmpty, repo.contains("/") else { throw BuildError.setup("Set the GitHub repository in Settings") }
        guard !token.isEmpty else { throw BuildError.setup("Add a GitHub access token in Settings") }
        status("Starting the workflow")
        let info = try await json(request(""))
        let branch = info["default_branch"] as? String ?? "main"
        let started = Date()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "UTC")
        let inputs: [String: Any] = ["origin": trip.origin, "dest": trip.dest, "via": trip.via.joined(separator: " "),
                                     "date": df.string(from: trip.departure), "width_km": String(trip.corridorKm)]
        _ = try await json(request("/actions/workflows/\(Self.workflow)/dispatches", method: "POST",
                                   body: ["ref": branch, "inputs": inputs]))
        // Find our run: the newest workflow_dispatch run created after we asked.
        var runId: Int?
        var number = 0
        let iso = ISO8601DateFormatter()
        for _ in 0..<30 where runId == nil {
            try await Task.sleep(nanoseconds: 3_000_000_000)
            let r = try await json(request("/actions/workflows/\(Self.workflow)/runs?event=workflow_dispatch&per_page=5"))
            for run in r["workflow_runs"] as? [[String: Any]] ?? [] {
                if let c = (run["created_at"] as? String).flatMap(iso.date(from:)), c > started.addingTimeInterval(-15) {
                    runId = run["id"] as? Int
                    number = run["run_number"] as? Int ?? 0
                    break
                }
            }
        }
        guard let id = runId else { throw BuildError.github("The workflow didn't start. Check Actions on GitHub.") }
        while true {
            let el = Int(Date().timeIntervalSince(started))
            status("Building on GitHub · run #\(number) · \(el / 60) min \(el % 60) s")
            try await Task.sleep(nanoseconds: 5_000_000_000)
            let r = try await json(request("/actions/runs/\(id)"))
            if r["status"] as? String == "completed" {
                guard r["conclusion"] as? String == "success" else {
                    throw BuildError.github("Run #\(number) failed (\(r["conclusion"] as? String ?? "?")). Open it on GitHub for the log.")
                }
                return Run(number: number, seconds: Int(Date().timeIntervalSince(started)))
            }
            if Date().timeIntervalSince(started) > 20 * 60 { throw BuildError.github("Run #\(number) is taking over 20 minutes") }
        }
    }

    /// Downloads the index, parts and map. Pages may serve the previous pack for a
    /// few minutes, so it checks the route and build time and tries again.
    @MainActor func download(trip: PlannedTrip, notBefore: Date?, status: @escaping @MainActor (String) -> Void) async throws -> (Data, [Data], Data?) {
        guard let base = URL(string: packURL), packURL.hasPrefix("https://") else {
            throw BuildError.setup("Set the pack URL in Settings (from the workflow's summary page)")
        }
        let folder = base.deletingLastPathComponent()
        for attempt in 0..<12 {
            status(attempt == 0 ? "Downloading" : "Waiting for GitHub Pages to update (\(attempt))")
            let index = try await fetch(base)
            let ix: [String: Any]
            do { ix = try Pack.parseIndex(index) } catch { throw BuildError.download("Not a zone pack: \(error.localizedDescription)") }
            let r = ix["route"] as? [String: Any] ?? [:]
            let built = (ix["built"] as? String).flatMap { ISO8601DateFormatter().date(from: $0.replacingOccurrences(of: "Z", with: ":00Z")) }
            let fresh = notBefore.map { nb in (built ?? .distantPast) >= nb.addingTimeInterval(-120) } ?? true
            if (r["o"] as? String)?.uppercased() == trip.origin && (r["d"] as? String)?.uppercased() == trip.dest && fresh {
                var parts: [Data] = []
                for (i, name) in (ix["parts"] as? [String] ?? []).enumerated() {
                    status("Downloading part \(i + 1)")
                    parts.append(try await fetch(folder.appendingPathComponent(name)))
                }
                var map: Data?
                if let m = ix["map"] as? String { map = try? await fetch(folder.appendingPathComponent(m)) }
                _ = try Pack(index: index, parts: parts, map: map)    // checks everything
                return (index, parts, map)
            }
            if notBefore == nil {
                throw BuildError.download("The pack online is for \(r["o"] as? String ?? "?")–\(r["d"] as? String ?? "?"). Build this trip first.")
            }
            try await Task.sleep(nanoseconds: 15_000_000_000)
        }
        throw BuildError.download("GitHub Pages still serves an older pack. Try Download again in a few minutes.")
    }

    private func fetch(_ url: URL) async throws -> Data {
        // A query string gets past the Pages cache (about 10 minutes).
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
        var r = URLRequest(url: c.url!)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw BuildError.download(code == 404 ? "Pack not found (404). Check the pack URL." : "Download failed (\(code))") }
        return d
    }
}
