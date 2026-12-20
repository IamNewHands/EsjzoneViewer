import Foundation

struct UpdateInfo: Identifiable, Hashable {
    let id = UUID()
    var hasUpdate: Bool
    var currentVersion: String
    var latestVersion: String
    var releaseName: String
    var releaseNotes: String
    var releaseURL: String
    var ipaDownloadURL: String = ""
    var ipaFileName: String = ""
}

enum UpdateChecker {
    static let releasesAPI = "https://api.github.com/repos/IamNewHands/EsjzoneViewer/releases/latest"
    static let releasesPage = "https://github.com/IamNewHands/EsjzoneViewer/releases/latest"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    static func normalizeVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
        return value
    }

    static func isNewerVersion(_ latest: String, than current: String) -> Bool {
        let latestClean = normalizeVersion(latest).split(separator: "+").first.map(String.init) ?? ""
        let currentClean = normalizeVersion(current).split(separator: "+").first.map(String.init) ?? ""
        if latestClean.isEmpty || currentClean.isEmpty { return false }
        let latestPre = latestClean.split(separator: "-").map(String.init)
        let currentPre = currentClean.split(separator: "-").map(String.init)
        let latestParts = (latestPre.first ?? "0").split(separator: ".").map { Int($0) ?? 0 }
        let currentParts = (currentPre.first ?? "0").split(separator: ".").map { Int($0) ?? 0 }
        let maxLen = max(latestParts.count, currentParts.count)
        for index in 0..<maxLen {
            let l = index < latestParts.count ? latestParts[index] : 0
            let c = index < currentParts.count ? currentParts[index] : 0
            if l > c { return true }
            if l < c { return false }
        }
        let latestIsPre = latestPre.count > 1
        let currentIsPre = currentPre.count > 1
        if !latestIsPre && currentIsPre { return true }
        return false
    }

    static func check() async throws -> UpdateInfo {
        guard let url = URL(string: releasesAPI) else { throw EsjError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Esjzone-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw EsjError.network("服务器响应无效") }
        if http.statusCode == 404 {
            return UpdateInfo(
                hasUpdate: false,
                currentVersion: currentVersion,
                latestVersion: currentVersion,
                releaseName: "",
                releaseNotes: "",
                releaseURL: releasesPage
            )
        }
        guard http.statusCode == 200 else { throw EsjError.http(http.statusCode) }
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EsjError.parse("更新信息解析失败")
        }
        let tag = payload["tag_name"] as? String ?? ""
        let latest = normalizeVersion(tag)
        let htmlURL = (payload["html_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = (payload["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let notes = (payload["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedLatest = latest.isEmpty ? currentVersion : latest
        var ipaURL = ""
        var ipaName = ""
        if let assets = payload["assets"] as? [[String: Any]] {
            let ipaAssets = assets.filter { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".ipa") }
            let preferred = ipaAssets.first(where: { (($0["name"] as? String) ?? "") == "Esjzone-unsigned.ipa" }) ?? ipaAssets.first
            if let asset = preferred {
                ipaURL = (asset["browser_download_url"] as? String) ?? ""
                ipaName = (asset["name"] as? String) ?? ""
            }
        }
        return UpdateInfo(
            hasUpdate: isNewerVersion(resolvedLatest, than: currentVersion),
            currentVersion: currentVersion,
            latestVersion: resolvedLatest,
            releaseName: name,
            releaseNotes: notes,
            releaseURL: htmlURL.isEmpty ? releasesPage : htmlURL,
            ipaDownloadURL: ipaURL,
            ipaFileName: ipaName
        )
    }
}
