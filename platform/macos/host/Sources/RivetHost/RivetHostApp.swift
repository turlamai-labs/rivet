import SwiftUI
import CoreText
import RivetEmbedding
import RivetRuntime
import RivetSystem

/// SIGTERM must route through the same orderly stop as the quit Apple Event.
/// The embedded Racket CS runtime maps SIGTERM to a Racket break, which a GUI
/// host otherwise swallows — process managers and acceptance suites that
/// terminate the packaged app then hang it forever. The C-level handler only
/// writes one byte to a self-pipe (async-signal-safe); the main run loop's
/// dispatch source performs the real NSApplication.terminate, which runs the
/// applicationShouldTerminate hook and the embedded backend's shutdown.
/// Only the main thread writes the descriptor and the signal handler only
/// reads it; `write` is async-signal-safe, which is what the handler needs.
private nonisolated(unsafe) var orderlySignalWriteFD: Int32 = -1

private func handleOrderlyTerminationSignal(_ signal: Int32) {
    var byte: UInt8 = 1
    _ = write(orderlySignalWriteFD, &byte, 1)
}

@MainActor
enum OrderlySignalHandling {
    private static var pipeFDs: (read: Int32, write: Int32)?
    private static var source: DispatchSourceRead?

    /// Installs (or re-asserts) the SIGTERM handling. Call once at launch and
    /// again after the embedded backend starts: the backend's runtime boot
    /// installs its own signal handlers, so the last installation wins.
    static func install() {
        if pipeFDs == nil {
            var fds: [Int32] = [0, 0]
            guard pipe(&fds) == 0 else { return }
            fcntl(fds[0], F_SETFL, fcntl(fds[0], F_GETFL) | O_NONBLOCK)
            pipeFDs = (fds[0], fds[1])
            let source = DispatchSource.makeReadSource(
                fileDescriptor: fds[0], queue: .main)
            source.setEventHandler {
                var byte: UInt8 = 0
                _ = read(pipeFDs?.read ?? -1, &byte, 1)
                NSApplication.shared.terminate(nil)
            }
            source.resume()
            self.source = source
        }
        orderlySignalWriteFD = pipeFDs?.write ?? -1
        signal(SIGTERM, handleOrderlyTerminationSignal)
    }
}

/// Registers the product's bundled brand fonts process-scoped
/// (CTFontManagerRegisterFontsForURL with .process): the family names then
/// resolve in SwiftUI and AppKit text for this process only — nothing is
/// installed for other applications. A missing directory registers zero.
private func registerAppFonts() -> Int {
    let fontsURL = Bundle.main.resourceURL?
        .appendingPathComponent("app/fonts", isDirectory: true)
    guard let fontsURL,
          let files = try? FileManager.default
              .contentsOfDirectory(at: fontsURL, includingPropertiesForKeys: nil)
    else { return 0 }
    let extensions: Set<String> = ["ttf", "otf", "ttc"]
    let fonts = files
        .filter { extensions.contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    var registered = 0
    for font in fonts {
        var error: Unmanaged<CFError>?
        if (CTFontManagerRegisterFontsForURL(font as CFURL, .process, &error)) {
            registered += 1
        }
    }
    return registered
}

@main
struct RivetHostApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self)
    private var applicationDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup(RivetGeneratedConfig.displayName) {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 520, minHeight: 360)
                // AppKit persists the window frame under this autosave
                // name in the user's defaults, so the window reopens where
                // the user left it. This platform remembers position and
                // size; on Linux the compositor owns position and the GTK
                // host restores the size and maximized flag from a state
                // file. SwiftUI has no frameAutosaveName modifier, so the
                // background representable reaches the NSWindow once.
                .background(WindowFrameAutosaver(name: "RivetHostMainWindow"))
                .task {
                    OrderlySignalHandling.install()
                    model.start()
                }
                // URL schemes and file associations are declared from
                // rivet.rktd during packaging. The native model receives
                // activations first; a product chooses and validates its own
                // typed Racket RPC rather than exposing a global RPC by default.
                // Capture synchronously on the native model, even when the
                // backend has not started. Avoid requiring a newer RivetSystem
                // router ABI from an already-installed package version.
                .onOpenURL { url in model.receiveActivatedURLs([url]) }
                // Files the user drops onto the window land in the native
                // model first — an activation-shaped input like the URLs
                // above: the scaffold keeps the record bounded, a product
                // owns which items to validate and forward to its own
                // typed Racket RPC.
                .dropDestination(for: URL.self) { urls, _ in
                    model.receiveDroppedFiles(urls)
                    return true
                }
                .sheet(isPresented: $model.showAbout) { AboutPanel() }
        }
        .commands {
            // Replace the stock About item with one that shows the identity
            // the packager pinned into the generated backend header.
            CommandGroup(replacing: .appInfo) {
                Button("About \(RivetGeneratedConfig.displayName)") {
                    model.showAbout = true
                }
            }
        }
    }
}

/// Every termination path — Cmd-Q, window close, logout, and OS shutdown —
/// passes through applicationShouldTerminate before the process exits, so
/// the embedded backend gets one orderly stop hook. The AppModel registers
/// its backend shutdown once startup succeeds.
@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    static var orderlyShutdown: (() -> Void)?

    nonisolated func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        true
    }

    nonisolated func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // AppKit delivers this callback on the main thread, where the
        // registered shutdown closure lives.
        MainActor.assumeIsolated { Self.orderlyShutdown?() }
        return .terminateNow
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var status = "Starting embedded Racket CS…"
    @Published var showAbout = false
    @Published var count: Int64 = 0
    @Published var ready = false

    // The generated native host exposes activation data to product logic.
    // This is not automatic backend RPC delivery: products own which URL/file
    // activations to accept and the typed RPC they forward after readiness.
    @Published private(set) var activatedURLs: [URL] = []

    private static let nativeActivationLimit = 64
    private var backend: EmbeddedRacketBackend?

    func receiveActivatedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        activatedURLs.append(contentsOf: urls)
        // Keep the scaffold bounded if a product has not wired a consumer.
        let overflow = activatedURLs.count - Self.nativeActivationLimit
        if overflow > 0 {
            activatedURLs.removeFirst(overflow)
        }
    }

    // Files the user drops onto the window land here first — an
    // activation-shaped input like the URLs above: the scaffold keeps the
    // record bounded, a product owns validation and typed forwarding.
    @Published private(set) var droppedFiles: [URL] = []

    private static let nativeDropLimit = 64

    func receiveDroppedFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        droppedFiles.append(contentsOf: urls)
        let overflow = droppedFiles.count - Self.nativeDropLimit
        if overflow > 0 {
            droppedFiles.removeFirst(overflow)
        }
        status = dropSummary(urls)
    }

    private func dropSummary(_ urls: [URL]) -> String {
        let names = urls.prefix(3).map(\.lastPathComponent)
            .joined(separator: ", ")
        let suffix = urls.count > 3 ? "…" : ""
        return "Received \(urls.count) file(s): \(names)\(suffix)"
    }

    func start() {
        guard backend == nil else { return }
        // A product's brand fonts ship under app/fonts and register
        // process-scoped at startup (a missing directory registers zero):
        // SwiftUI then uses the family names like system fonts.
        _ = registerAppFonts()

        do {
            let config = try EmbeddedRacketConfiguration.resolvedDefault(
                moduleName: RivetGeneratedConfig.moduleName,
                entryName: RivetGeneratedConfig.entryName
            )
            let backend = EmbeddedRacketBackend(configuration: config)
            self.backend = backend
            ApplicationDelegate.orderlyShutdown = { [weak backend] in
                backend?.stop()
            }

            Task.detached { [backend] in
                do {
                    try backend.start()
                    // The backend's runtime boot re-installed its own
                    // SIGTERM handling; ours must win afterwards so a
                    // process manager can stop the packaged app orderly.
                    await MainActor.run { OrderlySignalHandling.install() }
                    let api = RivetAPI(client: backend.client)
                    let initialCount = try await api.get_counter()
                    await MainActor.run {
                        self.count = initialCount
                        self.ready = true
                        self.status = "Embedded Racket CS is ready"
                    }
                } catch {
                    await MainActor.run {
                        self.ready = false
                        self.status = "Backend error: \(error)"
                    }
                }
            }
        } catch {
            status = "Configuration error: \(error)"
        }
    }

    func increment() {
        guard let backend, ready else { return }
        let next = count + 1

        Task {
            do {
                let api = RivetAPI(client: backend.client)
                count = try await api.set_counter(next)
            } catch {
                status = "State error: \(error)"
            }
        }
    }

}

/// The About surface: identity pinned at build time, never read from the
/// running machine.
private struct AboutPanel: View {
    var body: some View {
        VStack(spacing: 10) {
            Text(RivetGeneratedConfig.displayName)
                .font(.title2)
                .bold()
            Text("Version \(RivetGeneratedConfig.version) (build \(RivetGeneratedConfig.build))")
            Text("Channel: \(RivetGeneratedConfig.releaseChannel)")
                .font(.footnote)
            Text(RivetGeneratedConfig.identifier)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Rivet application host \u{2014} Racket + SwiftUI")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(minWidth: 280, minHeight: 160)
    }
}

/// Applies AppKit's frame autosave to the enclosing NSWindow exactly once.
/// SwiftUI offers no direct modifier; a background representable is the
/// supported bridge. A name collision (another window already using it)
/// makes setFrameAutosaveName fail and the window keeps SwiftUI's frame.
private struct WindowFrameAutosaver: NSViewRepresentable {
  let name: String

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async {
      guard let window = view.window else { return }
      _ = window.setFrameAutosaveName(name)
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {}
}
