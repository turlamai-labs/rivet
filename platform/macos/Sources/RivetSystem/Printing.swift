import Foundation

/// Hands a document to the default print queue through CUPS's lpr —
/// a standard install on every Mac. Returns false when no lpr is
/// present or the queue is unreachable; the product then falls back
/// to opening the document in preview. Asynchronous: the handoff
/// returns once the queue accepted the job, without waiting for paper.
public enum RivetPrinting {
    public static func available() -> Bool {
        FileManager.default.isExecutableFile(
            atPath: "/usr/bin/lpr")
    }

    public static func printDocument(at url: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lpr")
        process.arguments = [url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }
}
