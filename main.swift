import SwiftUI
import UniformTypeIdentifiers
import IOKit

/// A trimmed copy of calibre inside the app, or the installed one in a plain build.
let calibre: String = {
    let bundled = Bundle.main.bundlePath + "/Contents/Helpers/calibre.app/Contents/MacOS/"
    return FileManager.default.fileExists(atPath: bundled) ? bundled : "/Applications/calibre.app/Contents/MacOS/"
}()

// MARK: - Kindle access over USB, using calibre

// Private calibre settings, so the user's own calibre setup is never touched.
let environment = ProcessInfo.processInfo.environment.merging(
    ["CALIBRE_CONFIG_DIRECTORY": NSHomeDirectory() + "/Library/Application Support/Kindle Drop"]) { $1 }

struct Failure: Error { let message: String }

func run(_ tool: String, _ args: [String]) throws -> (status: Int32, text: String) {
    guard FileManager.default.isExecutableFile(atPath: tool) else {
        throw Failure(message: "calibre is missing from Applications")
    }
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.environment = environment
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = out
    p.standardError = out
    do { try p.run() } catch { throw Failure(message: "Couldn't run \(tool)") }
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return (p.terminationStatus, text)
}

enum Kindle {
    struct Reply: Decodable { let ok: Bool; let error: String?; let books: [String]? }
    private static let usb = NSLock()   // the USB connection allows one user at a time

    /// Cheap check that doesn't open the device.
    static var pluggedIn: Bool {
        let volumes = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? []
        if volumes.contains(where: { $0.lowercased().hasPrefix("kindle") }) { return true }
        let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        match["idVendor"] = 0x1949   // Amazon
        match["idProduct"] = "*"      // macOS matches nothing on a vendor ID alone
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(it) }
        while case let dev = IOIteratorNext(it), dev != 0 {
            IOObjectRelease(dev)
            return true
        }
        return false
    }

    private static var session: (process: Process, input: FileHandle, output: FileHandle)?
    private static var buffer = Data()

    /// Closes the session, which also makes the Kindle leave USB mode.
    static func disconnect() {
        usb.lock()
        defer { usb.unlock() }
        close()
    }

    private static func close() {
        guard let s = session else { return }
        try? s.input.close()
        // The helper ends the session itself once its input closes, and has a time limit.
        session = nil
        buffer = Data()
    }

    /// Reads up to the next marked line, skipping calibre's own chatter.
    private static func readReply() throws -> Reply {
        while let s = session {
            while let nl = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<nl])
                buffer = Data(buffer[buffer.index(after: nl)...])
                if line.starts(with: Data("@@".utf8)),
                   let r = try? JSONDecoder().decode(Reply.self, from: line.dropFirst(2)) { return r }
            }
            let more = s.output.availableData
            if more.isEmpty { break }   // helper died
            buffer.append(more)
        }
        close()
        throw Failure(message: "Lost the Kindle. Unplug it, plug it back in and unlock it")
    }

    private static func command(_ c: [String: String]) throws -> [String] {
        usb.lock()
        defer { usb.unlock() }
        guard pluggedIn else {
            close()
            throw Failure(message: "Kindle not connected. Unplug it, plug it back in and unlock it")
        }
        if session == nil {
            guard FileManager.default.isExecutableFile(atPath: calibre + "calibre-debug") else {
                throw Failure(message: "calibre is missing from Applications")
            }
            let p = Process(), i = Pipe(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: calibre + "calibre-debug")
            p.arguments = ["-e", Bundle.main.path(forResource: "helper", ofType: "py") ?? ""]
            p.environment = environment
            p.standardInput = i
            p.standardOutput = o
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { throw Failure(message: "Couldn't start calibre") }
            session = (p, i.fileHandleForWriting, o.fileHandleForReading)
            let hello = try readReply()
            guard hello.ok else {
                close()
                throw Failure(message: hello.error ?? "Can't open the Kindle")
            }
        }
        var data = try JSONEncoder().encode(c)
        data.append(10)
        do { try session!.input.write(contentsOf: data) } catch {
            close()
            throw Failure(message: "Lost the Kindle. Unplug it, plug it back in and unlock it")
        }
        let r = try readReply()
        guard r.ok else { throw Failure(message: r.error ?? "Something went wrong") }
        return r.books ?? []
    }

    static func books() throws -> [String] { try command(["cmd": "list"]) }

    static func send(_ url: URL) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw Failure(message: "File not found")
        }
        guard url.pathExtension.lowercased() == "epub" else { throw Failure(message: "Not an EPUB") }
        guard !isDir.boolValue else { throw Failure(message: "This is an Apple Books folder, not an EPUB file") }
        let zip = try run("/usr/bin/unzip", ["-Z1", url.path])
        guard zip.status == 0 else { throw Failure(message: "Can't read this file, or it isn't a valid EPUB") }
        if zip.text.contains("META-INF/rights.xml") || zip.text.contains("META-INF/sinf.xml") {
            throw Failure(message: "Copy-protected (DRM), so it can't be converted")
        }

        // Look before converting, which is the slow part.
        let name = cleanStem(url.deletingPathExtension().lastPathComponent) + ".azw3"
        if try books().contains(where: { $0.lowercased() == name.lowercased() }) {
            return "A book with this name is already on the Kindle"
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kindledrop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let book = dir.appendingPathComponent("book.azw3")
        // The Oasis profile has the same 1264x1680 screen as the 12th gen Paperwhite.
        let conv = try run(calibre + "ebook-convert", [url.path, book.path, "--output-profile", "kindle_oasis"])
        guard conv.status == 0, FileManager.default.fileExists(atPath: book.path) else {
            throw Failure(message: conv.text.contains("DRM") ? "Copy-protected (DRM), so it can't be converted"
                                                             : "calibre couldn't convert this book")
        }
        _ = try command(["cmd": "send", "path": book.path, "name": name])
        return "Sent"
    }

    static func cleanStem(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        var r = s.precomposedStringWithCanonicalMapping
            .components(separatedBy: bad).joined(separator: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        while r.utf8.count > 200 { r.removeLast() }   // filename limit is 255 bytes
        return r.isEmpty ? "Book" : r
    }
}

// MARK: - State

struct Item: Identifiable {
    enum State { case waiting, sending, done(String), failed(String) }
    let id = UUID()
    let url: URL
    var state = State.waiting
}

@MainActor final class Model: ObservableObject {
    static let shared = Model()
    @Published var items: [Item] = []
    @Published var books: [String] = []
    @Published var problem: String?
    @Published var checked = false
    private var busy = false

    func add(_ urls: [URL]) {
        items.insert(contentsOf: urls.map { Item(url: $0) }, at: 0)
        guard !busy else { return }
        busy = true
        Task {
            while let next = items.last(where: { if case .waiting = $0.state { true } else { false } }) {
                set(next.id, .sending)
                let url = next.url
                let result = await Task.detached { () -> Item.State in
                    do { return .done(try Kindle.send(url)) }
                    catch { return .failed((error as? Failure)?.message ?? error.localizedDescription) }
                }.value
                set(next.id, result)
                NSLog("send: %@", String(describing: result))
            }
            busy = false
            await refresh(force: true)
        }
    }

    private func set(_ id: UUID, _ state: Item.State) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = state }
    }

    /// Reads the book list only when something changed, not on every tick.
    func refresh(force: Bool = false) async {
        guard !busy else { return }
        let here = Kindle.pluggedIn
        if !force && checked && here && problem == nil { return }
        let r = await Task.detached { () -> Result<[String], Error> in
            Result { try Kindle.books() }
        }.value
        checked = true
        NSLog("refresh: %@", String(describing: r))
        switch r {
        case .success(let b): books = b; problem = nil
        case .failure(let e): books = []; problem = (e as? Failure)?.message ?? e.localizedDescription
        }
    }
}

// MARK: - UI

/// Store books are named like "Title_B0D9DSCFCC.kfx"; hide the code.
func displayName(_ file: String) -> String {
    (file as NSString).deletingPathExtension
        .replacingOccurrences(of: "_B0[A-Z0-9]{8}$", with: "", options: .regularExpression)
}

struct ContentView: View {
    @ObservedObject var model = Model.shared
    @State private var hovering = false
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(status, systemImage: model.problem == nil ? "book.closed.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(model.problem == nil ? Color.secondary : Color.orange)

            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc").font(.system(size: 34)).foregroundStyle(.secondary)
                Text("Drop EPUBs here").font(.title3)
                Button("Choose Files…") { picking = true }
            }
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(RoundedRectangle(cornerRadius: 12).fill(hovering ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(hovering ? Color.accentColor : Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6])))

            List {
                if !model.items.isEmpty {
                    Section("This session") { ForEach(model.items) { ItemRow(item: $0) } }
                }
                Section("On the Kindle") {
                    ForEach(model.books, id: \.self) { Text(displayName($0)).lineLimit(1) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(16)
        .frame(minWidth: 400, minHeight: 460)
        .dropDestination(for: URL.self) { urls, _ in model.add(urls); return !urls.isEmpty }
            isTargeted: { hovering = $0 }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.epub], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { model.add(urls) }
        }
        .task {
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    var status: String {
        if !model.checked { return "Looking for the Kindle…" }
        if let p = model.problem { return p }
        return "Kindle connected, \(model.books.count) book\(model.books.count == 1 ? "" : "s")"
    }
}

struct ItemRow: View {
    let item: Item
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.deletingPathExtension().lastPathComponent).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch item.state {
            case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
            case .sending: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
    }
    var detail: String {
        switch item.state {
        case .waiting: "Waiting"
        case .sending: "Converting and sending…"
        case .done(let s), .failed(let s): s
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ n: Notification) { signal(SIGPIPE, SIG_IGN) }
    func applicationWillTerminate(_ n: Notification) { Kindle.disconnect() }
    func application(_ application: NSApplication, open urls: [URL]) { Model.shared.add(urls) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main struct KindleDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("Kindle Drop", id: "main") { ContentView() }.defaultSize(width: 440, height: 560)
    }
}
