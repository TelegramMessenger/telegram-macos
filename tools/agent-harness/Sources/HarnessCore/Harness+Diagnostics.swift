import Foundation

extension Harness {
    public func diagnosticsSummary() -> [String: Any] {
        let config = (try? loadConfig()) ?? .default
        let info = Bundle.main.infoDictionary ?? [:]
        let iso = ISO8601DateFormatter()
        var summary: [String: Any] = [
            "teleharness": [
                "version": info["CFBundleShortVersionString"] as? String ?? "",
                "build": info["CFBundleVersion"] as? String ?? "",
                "bundle": Bundle.main.bundlePath
            ],
            "mac": DiagnosticsBundle.machine(),
            "status": statusJSON(),
            "model": [
                "provider": config.provider,
                "providerTitle": config.llmProvider?.title ?? config.provider,
                "model": config.model,
                "fastModel": config.fastModel,
                "baseURL": config.llmBaseURL,
                "customProviders": config.customProviders.count
            ],
            "vm": [
                "cpus": config.cpus,
                "memoryMB": config.memoryMB,
                "diskGB": config.diskGB,
                "internet": config.internet,
                "provisioned": paths.isProvisioned,
                "imageVersion": paths.imageVersion,
                "hermesChannel": config.hermesChannel
            ],
            "plugins": plugins.installed.keys.sorted(),
            "incidents": incidents.all.map { incident -> [String: Any] in
                var item: [String: Any] = ["date": iso.string(from: incident.date), "title": incident.title, "detail": incident.detail, "count": incident.count]
                if let resolved = incident.resolved {
                    item["resolved"] = iso.string(from: resolved)
                }
                return item
            }
        ]
        let (code, dictation) = dictationRoutes.respond(method: "GET", path: "/v1/dictation/status", body: Data())
        summary["dictation"] = code == 200 ? dictation.filter { !$0.key.lowercased().contains("transcript") && !$0.key.lowercased().contains("text") } : ["status": code]
        return summary
    }

    public func makeDiagnostics(in directory: URL = FileManager.default.temporaryDirectory) -> Result<URL, HarnessFailure> {
        do {
            let bundle = DiagnosticsBundle(paths: paths, summary: diagnosticsSummary())
            let url = try bundle.write(to: directory)
            journal.log("diagnostics", "made \(url.lastPathComponent) (\(bundle.copiedFiles.count) logs and reports)")
            return .success(url)
        } catch let failure as HarnessFailure {
            return .failure(failure)
        } catch {
            return .failure(HarnessFailure(error))
        }
    }
}
