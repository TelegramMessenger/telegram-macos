import Foundation
import LoomPlugins

public enum LoomDeveloperEditedCopy {
    public enum Opening: Equatable {
        case created(LoomDeveloperProject)
        case existing(LoomDeveloperProject)
    }

    public static func open(_ id: String, registry: LoomPluginRegistry, projects: LoomDeveloperProjects,
                            compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated,
                            completion: @escaping (Result<Opening, Error>) -> Void) {
        guard let record = registry.record(id) else {
            completion(.failure(LoomPluginError.unavailable("Plugin is not installed")))
            return
        }
        guard !id.hasPrefix("assistant.") else {
            completion(.failure(StudioError.denied("Dictator made this add-on; ask Dictator to change it")))
            return
        }
        if let folder = record.developmentFolder {
            guard let project = projects.project(folder.standardizedFileURL.path) else {
                completion(.failure(StudioError("The plugin's Loom Developer project folder is missing", kind: "missing")))
                return
            }
            completion(.success(.existing(project)))
            return
        }
        registry.editableSource(id) { result in
            let source: LoomPluginEditableSource
            do {
                source = try result.get()
            } catch {
                completion(.failure(error))
                return
            }
            prepare(source, projects: projects, compile: compile, prepared: false) { prepared in
                switch prepared {
                case let .failure(error):
                    completion(.failure(error))
                case let .success((project, package)):
                    registry.installEditedCopy(package, folder: project.folder, of: source.record) { installed in
                        switch installed {
                        case .success:
                            completion(.success(.created(project)))
                        case let .failure(error):
                            DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: project.folder) }
                            completion(.failure(error))
                        }
                    }
                }
            }
        }
    }

    public static func title(_ record: LoomPluginRecord) -> String? {
        guard let origin = record.origin else { return nil }
        return record.manifest.name + " " + origin.version.description
    }

    static func assistantLines(_ record: LoomPluginRecord) -> [String] {
        guard let origin = record.origin else { return [] }
        var lines = [
            "This project is the user's edited copy of the installed plugin “\(record.manifest.name)” \(origin.version.description) by \(origin.author). It runs in Telegram instead of the original under the same plugin id and keeps exactly the permissions the user gave the original.",
            "The user opened it to fix a bug or change something: ask what to change if they haven't said, then change the files with addon_write and check them. A permission added to plugin.json is not granted until the user approves it in Telegram's review on the next run.",
            "Settings → Plugins → Restore Original brings the publisher's version back and removes this copy.",
        ]
        if let update = origin.update {
            lines.append("The publisher released version \(update.version.description); the user's edits were kept and the update waits. Never merge it on your own: explain the differences when asked and change the copy only as the user decides.")
        }
        return lines
    }

    private static func prepare(_ source: LoomPluginEditableSource, projects: LoomDeveloperProjects, compile: @escaping LoomPluginPackage.Compile,
                                prepared: Bool, existing: LoomDeveloperProject? = nil,
                                completion: @escaping (Result<(LoomDeveloperProject, LoomPluginPackage), Error>) -> Void) {
        let thread = Thread {
            let made: Result<LoomDeveloperProject, Error> = existing.map { .success($0) }
                ?? Result { try projects.createEditedCopy(named: source.record.manifest.name, files: source.files) }
            let result = made.flatMap { project in
                Result { () throws -> (LoomDeveloperProject, LoomPluginPackage) in
                    try projects.markEditedCopy(project.key, pluginID: source.record.manifest.id)
                    return (project, try LoomPluginPackage(files: projects.packageFiles(project.key), development: true, compile: compile))
                }
            }
            let created = try? made.get()
            DispatchQueue.main.async {
                if case let .failure(pending as LoomPluginMetadataPending) = result, !prepared, let created {
                    LoomPluginMetadata.prepare(pending.inputs) { error in
                        if let error {
                            completion(.failure(error))
                        } else {
                            prepare(source, projects: projects, compile: compile, prepared: true, existing: created, completion: completion)
                        }
                    }
                    return
                }
                if case .failure = result, existing == nil, let created {
                    DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: created.folder) }
                }
                completion(result)
            }
        }
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }
}
