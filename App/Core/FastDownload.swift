import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct HttpFailure: Error { let code: Int }
struct Stopped: Error {}
struct Lost: Error { let why: String }
struct DiskFull: Error {}
private struct RemoteChanged: Error {}

extension NSLock { func hold<T>(_ f: () throws -> T) rethrows -> T { lock(); defer { unlock() }; return try f() } }

/// Shared speed limit. Zero means none.
final class Limiter: @unchecked Sendable {
    private let lock = NSLock(); private var next = 0.0; private var rate = 0.0
    func set(kb: Int) { lock.hold { rate = Double(kb) * 1024 } }
    func take(_ n: Int, _ stopped: () -> Bool) {
        var wait: Double = lock.hold {
            if rate <= 0 { return 0 }
            let now = uptime(); next = max(next, now); let w = next - now
            next += Double(n) / rate
            return w
        }
        while wait > 0, !stopped() { let s = min(wait, 0.1); Thread.sleep(forTimeInterval: s); wait -= s }
    }
}
private func uptime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

/// Downloads one address over many connections at once.
///
/// Each connection owns a slice of the file. When one runs out of work it takes half of the largest slice still
/// running, so no connection sits idle and the last part of a file is as fast as the first. Progress is kept beside
/// the file, so a stopped download continues where it was.
final class FastDownload: @unchecked Sendable {
    private struct Saved: Codable { let total: Int64; let tag: String?; let parts: [[Int64]] }
    private final class Part {
        var pos: Int64, end: Int64, busy = false, moved = uptime(); weak var owner: Worker?
        init(_ a: Int64, _ b: Int64) { pos = a; end = b }
        var left: Int64 { end - pos }
    }

    private let url: URL, headers: [String: String], file: URL, connections: Int, limiter: Limiter
    /// Some hosts slow down or refuse one long request, so it is asked for in pieces of this size.
    private let maxRequest: Int64
    private let maxFailures = 8
    private var stateFile: URL { file.appendingPathExtension("saqr") }

    private let lock = NSLock()
    private var parts: [Part] = [], workers: [Worker] = []
    private var stopped = false, ranges = false, finished = false, opened = false
    private var fatal: Error?, lastError: Error?, tag: String?
    private var received: Int64 = 0, running = 0, size: Int64 = 0
    fileprivate var fd: Int32 = -1

    /// File name and type the server gave. Known once the first answer arrives.
    private(set) var serverName: String?, contentType: String?
    /// Called once, before the bulk of the file is asked for. Throwing here ends the download.
    var onReady: (FastDownload) throws -> Void = { _ in }

    init?(_ url: String, headers: [String: String], file: URL, connections: Int, limiter: Limiter = Limiter()) {
        guard let u = Links.make(url) else { return nil }
        self.url = u; self.headers = headers; self.file = file; self.connections = connections; self.limiter = limiter
        maxRequest = Links.host(url).hasSuffix("googlevideo.com") ? 10 << 20 : .max
    }

    var total: Int64 { lock.hold { size } }
    var done: Int64 { lock.hold { size > 0 ? size - parts.reduce(0) { $0 + max(0, $1.left) } : parts.reduce(0) { $0 + $1.pos } } }
    var active: Int { lock.hold { running } }
    /// Bytes that crossed the network in this run, for measuring speed.
    var transferred: Int64 { lock.hold { received } }

    /// How full each slice of the file is, from 0 to 1.
    func pieces(_ cells: Int) -> [Float]? {
        lock.hold {
            guard size > 0 else { return nil }
            var missing = [Double](repeating: 0, count: cells); let w = Double(size) / Double(cells)
            for p in parts where p.left > 0 {
                var i = Int(Double(p.pos) / w)
                while i < cells, Double(i) * w < Double(p.end) { missing[i] += min(Double(i + 1) * w, Double(p.end)) - max(Double(i) * w, Double(p.pos)); i += 1 }
            }
            return missing.map { Float(min(1, max(0, 1 - $0 / w))) }
        }
    }

    func stop() { let l = lock.hold { stopped = true; return workers }; l.forEach { $0.cancel() } }
    private var ended: Bool { lock.hold { stopped || fatal != nil } }
    private func fail(_ e: Error) { let l = lock.hold { if fatal == nil { fatal = e }; return workers }; l.forEach { $0.cancel() } }

    /// Blocks until the file is complete. Throws `Stopped` after `stop()`.
    func run() throws {
        var fresh = false, idle = 0
        while true {
            let before = transferred
            do { return try attempt(fresh) } catch is RemoteChanged {
                if fresh { throw Lost(why: "remote file changed") }
                fresh = true
            } catch let e as Lost {
                // Every connection gave up while slices were left. Go on from there as long as bytes keep coming.
                idle = transferred > before ? 0 : idle + 1
                if idle >= 2 || !lock.hold({ ranges }) { throw e }
                fresh = false
            }
        }
    }

    private func attempt(_ fresh: Bool) throws {
        lock.hold { parts = []; workers = []; fatal = nil; size = 0; finished = false; ranges = false; tag = nil; opened = false; running = 0 }
        if fresh { FastDownload.discard(file) } else { load() }
        fd = open(file.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { throw errno == ENOSPC ? DiskFull() : Lost(why: "cannot write") }
        defer { close(fd); fd = -1 }

        let gate = DispatchGroup(), started = DispatchSemaphore(value: 0)
        func launch(_ body: @escaping (Worker) -> Void) {
            let w = Worker(self); lock.hold { workers.append(w); running += 1 }
            gate.enter()
            let t = Thread { body(w); self.lock.hold { self.running -= 1; self.workers.removeAll { $0 === w } }; w.close(); gate.leave() }
            t.stackSize = 512 << 10; t.start()
        }
        launch { w in
            do { try self.first(w) { started.signal() } } catch { self.note(error) }
            started.signal()
            if self.lock.hold({ self.opened }) { self.work(w) }
        }
        started.wait()
        let more = lock.hold { opened && ranges && !stopped && fatal == nil ? min(connections, 64) - 1 : 0 }
        if more > 0 { for _ in 0..<more { launch(self.work) } }
        while gate.wait(timeout: .now() + 1) == .timedOut { save() }
        save()
        let (f, s, l, complete) = lock.hold { (fatal, stopped, lastError, finished || size > 0 && parts.allSatisfy { $0.left <= 0 }) }
        if let f, f is RemoteChanged { throw f }
        if s { throw Stopped() }
        if let f { throw f }
        if !complete { throw l is HttpFailure ? l! : Lost(why: (l as? Lost)?.why ?? "Connection lost") }
        let t = total
        if t > 0 { ftruncate(fd, off_t(t)) }
        try? FileManager.default.removeItem(at: stateFile)
    }

    private func note(_ e: Error) { if !(e is Stopped) { fail(e) } }

    /// The first request. Its answer says how large the file is and whether slices are allowed, and its body is already the first slice.
    private func first(_ w: Worker, _ go: @escaping () -> Void) throws {
        var failures = 0, plain = false
        while true {
            if ended { throw Stopped() }
            let (part, known) = lock.hold { (parts.first { $0.left > 0 }, size) }
            if part == nil && known > 0 { lock.hold { ranges = true; opened = true }; return }
            let from = part?.pos ?? 0
            do {
                let to = maxRequest == .max ? nil : min(from + maxRequest, known > 0 ? part!.end : .max)
                var mine: Part?
                try w.get(request(from, plain ? nil : to, tag, ranged: !plain)) { r in
                    let head = Head(r)
                    if head.code == 416 && known == 0 && !plain { plain = true; throw Lost(why: "no ranges") }
                    if !(200...299).contains(head.code) { throw HttpFailure(code: head.code) }
                    if known > 0 && (head.code != 206 || head.total != known) { throw RemoteChanged() }
                    self.describe(r, head)
                    let p: Part = self.lock.hold {
                        if head.code == 206 && head.total > 0 {
                            self.ranges = true
                            if known == 0 { self.size = head.total; self.tag = head.tag; self.split() }
                            return self.parts.first { $0.pos == from } ?? self.parts[0]
                        }
                        // The server ignores ranges: one connection from the beginning.
                        self.ranges = false; self.size = max(0, head.length)
                        let p = Part(0, self.size > 0 ? self.size : .max); self.parts = [p]
                        return p
                    }
                    self.lock.hold { p.busy = true; p.owner = w; p.moved = uptime() }
                    if known == 0 { ftruncate(self.fd, 0) }
                    do { try self.onReady(self) } catch { self.fail(error); throw error }
                    mine = p
                    self.lock.hold { self.opened = true }
                    go()
                } data: { d in try self.store(d, mine!) }
                try over(mine!, from)
                lock.hold { mine!.busy = false }
                return
            } catch {
                if lock.hold({ opened }) { lock.hold { parts.forEach { if $0.owner === w { $0.busy = false } }; lastError = error }; if error is RemoteChanged || error is DiskFull { throw error }; return }
                if ended { throw Stopped() }
                if plain && failures == 0, error is Lost { failures = 1; continue }
                if error is RemoteChanged || error is DiskFull { throw error }
                if let h = error as? HttpFailure, FastDownload.permanent.contains(h.code) { throw error }
                failures += 1
                if failures >= maxFailures { throw error }
                pause(failures)
            }
        }
    }

    private struct Head {
        let code: Int, total: Int64, length: Int64, tag: String?
        init(_ r: HTTPURLResponse) {
            code = r.statusCode; length = r.expectedContentLength
            total = r.value(forHTTPHeaderField: "Content-Range").flatMap { $0.after("/") }.flatMap { Int64($0) } ?? 0
            let e = r.value(forHTTPHeaderField: "ETag")
            tag = e.flatMap { $0.hasPrefix("W/") ? nil : $0 } ?? r.value(forHTTPHeaderField: "Last-Modified")
        }
    }

    private func describe(_ r: HTTPURLResponse, _ h: Head) {
        serverName = Links.nameFromDisposition(r.value(forHTTPHeaderField: "Content-Disposition"))
        if serverName == nil, let u = r.url, u != url { let n = Links.nameFromUrl(u.absoluteString); serverName = n.isEmpty ? nil : n }
        contentType = r.value(forHTTPHeaderField: "Content-Type")
    }

    /// Call with the lock held.
    private func split() {
        let n = max(1, min(Int64(connections), size / FastDownload.minSplit))
        parts = (0..<n).map { Part(size * $0 / n, size * ($0 + 1) / n) }
    }

    private func request(_ from: Int64, _ to: Int64?, _ ifRange: String?, ranged: Bool = true) -> URLRequest {
        var q = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        headers.forEach { q.setValue($1, forHTTPHeaderField: $0) }
        q.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if ranged {
            q.setValue("bytes=\(from)-" + (to == nil || to == .max ? "" : "\(to! - 1)"), forHTTPHeaderField: "Range")
            if let t = ifRange { q.setValue(t, forHTTPHeaderField: "If-Range") }
        }
        return q
    }

    /// The next slice for this connection, or nil when the file has nothing left to give.
    private func next(_ w: Worker) -> Part? {
        while !ended {
            var dead: Worker?
            let (p, over): (Part?, Bool) = lock.hold {
                let c = claim(&dead)
                if let c { c.busy = true; c.owner = w; c.moved = uptime(); return (c, false) }
                return (nil, !ranges || parts.allSatisfy { $0.left <= 0 })
            }
            dead?.cancel()
            if let p { return p }
            if over { return nil }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return nil
    }

    private func claim(_ dead: inout Worker?) -> Part? {
        if let p = parts.first(where: { !$0.busy && $0.left > 0 }) { return p }
        guard let big = parts.filter(\.busy).max(by: { $0.left < $1.left }) else { return nil }
        if big.left >= FastDownload.minSteal * 2 {
            let mid = big.pos + big.left / 2, p = Part(mid, big.end)
            big.end = mid; parts.append(p)
            return p
        }
        // Near the end one silent connection would hold up the whole file, so its slice moves to this one.
        guard let d = parts.first(where: { $0.busy && $0.left > 0 && uptime() - $0.moved > 1.5 }) else { return nil }
        let p = Part(d.pos, d.end); d.end = d.pos; parts.append(p); dead = d.owner
        return p
    }

    private func work(_ w: Worker) {
        var failures = 0, part = next(w)
        while let now = part, !ended {
            let before = lock.hold { now.pos }
            do {
                try fetch(w, now)
                failures = 0
                if lock.hold({ now.left <= 0 }) { part = next(w) }
            } catch {
                if ended { break }
                if error is RemoteChanged || error is DiskFull { fail(error); break }
                let (moved, over, others) = lock.hold { (now.pos > before, now.left <= 0, running > 1) }
                if over { part = next(w); continue }
                lock.hold { lastError = error }
                if moved { failures = 0 }
                failures += 1
                let code = (error as? HttpFailure)?.code ?? 0
                // The server may allow fewer connections than asked for. Others carry on, so this one hands its slice back.
                if [403, 429, 503, 509].contains(code) && others {
                    lock.hold { now.busy = false }
                    part = rejoin(w); failures = 0
                    if part == nil { return }
                    continue
                }
                if FastDownload.permanent.contains(code) || failures >= maxFailures {
                    if others { lock.hold { now.busy = false }; return }
                    fail(error); break
                }
                pause(failures)
            }
        }
        if let p = part { lock.hold { if p.owner === w { p.busy = false } } }
    }

    /// A refused connection waits, then helps again if slices are still unclaimed.
    private func rejoin(_ w: Worker) -> Part? {
        for i in 1...3 {
            pause(i + 1)
            if ended { return nil }
            let free: Part? = lock.hold { let q = parts.first(where: { !$0.busy && $0.left > 0 }); q?.busy = true; q?.owner = w; q?.moved = uptime(); return q }
            guard let p = free else { continue }
            do { try fetch(w, p); return p } catch {
                lock.hold { p.busy = false; lastError = error }
                if error is RemoteChanged || error is DiskFull { fail(error); return nil }
            }
        }
        return nil
    }

    private func fetch(_ w: Worker, _ p: Part) throws {
        let (from, end, r, t, known) = lock.hold { (p.pos, p.end, ranges, tag, size) }
        if from >= end { return }
        let q = r ? request(from, min(end, maxRequest == .max ? .max : from + maxRequest), t) : request(0, nil, nil, ranged: false)
        try w.get(q) { a in
            let h = Head(a)
            if !(200...299).contains(h.code) { throw HttpFailure(code: h.code) }
            if r { if h.code != 206 || h.total > 0 && h.total != known { throw RemoteChanged() } }
            else { self.lock.hold { p.pos = 0 }; ftruncate(self.fd, 0) } // Without ranges a broken connection means starting over.
        } data: { d in try self.store(d, p) }
        try over(p, from)
    }

    /// The connection ended by itself. Was that the end of what was asked for?
    private func over(_ p: Part, _ start: Int64) throws {
        try lock.hold {
            if size == 0 { p.end = p.pos; finished = true; return }
            if p.left > 0 && (maxRequest == .max || p.pos == start) { throw Lost(why: "Connection closed early") }
        }
    }

    /// Returns false when this slice needs nothing more, also when another connection took its end meanwhile.
    private func store(_ d: Data, _ p: Part) throws -> Bool {
        if ended { throw Stopped() }
        let (at, keep) = lock.hold { (p.pos, Int(min(Int64(d.count), max(0, p.left)))) }
        if keep <= 0 { return false }
        var off = 0
        try d.withUnsafeBytes { b in
            while off < keep {
                let n = pwrite(fd, b.baseAddress! + off, keep - off, off_t(at) + off_t(off))
                if n < 0 { if errno == EINTR { continue }; throw errno == ENOSPC || errno == EDQUOT ? DiskFull() : Lost(why: "cannot write") }
                off += n
            }
        }
        let more: Bool = lock.hold { p.pos += Int64(keep); p.moved = uptime(); received += Int64(keep); return p.left > 0 }
        limiter.take(keep) { self.ended }
        return more
    }

    private func pause(_ n: Int) {
        var left = min(0.5 * Double(1 << min(n - 1, 5)), 10)
        while left > 0, !ended { Thread.sleep(forTimeInterval: min(left, 0.1)); left -= 0.1 }
    }

    private func save() {
        guard let s: Saved = lock.hold({ ranges && size > 0 ? Saved(total: size, tag: tag, parts: parts.filter { $0.left > 0 }.map { [$0.pos, $0.end] }) : nil }) else { return }
        try? JSONEncoder().encode(s).write(to: stateFile, options: .atomic)
    }
    private func load() {
        guard let d = try? Data(contentsOf: stateFile), let s = try? JSONDecoder().decode(Saved.self, from: d), s.total > 0, FileManager.default.fileExists(atPath: file.path) else { return FastDownload.discard(file) }
        lock.hold { size = s.total; tag = s.tag; parts = s.parts.map { Part($0[0], $0[1]) } }
    }

    private static let minSplit: Int64 = 1 << 20, minSteal: Int64 = 512 << 10
    private static let permanent: Set<Int> = [400, 401, 403, 404, 405, 410, 451]
    static func discard(_ f: URL) { for u in [f, f.appendingPathExtension("saqr")] { try? FileManager.default.removeItem(at: u) } }
}

/// One connection. Each has its own session on purpose: sharing one would let HTTP/2 push every slice through a single connection and lose the gain.
private final class Worker: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock(), done = DispatchSemaphore(value: 0)
    private var session: URLSession!, task: URLSessionDataTask?, cancelled = false
    private var head: ((HTTPURLResponse) throws -> Void)?, body: ((Data) throws -> Bool)?
    private var result: Error?, satisfied = false

    init(_ d: FastDownload) {
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.urlCache = nil; c.timeoutIntervalForRequest = 20; c.httpMaximumConnectionsPerHost = 1
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: c, delegate: self, delegateQueue: q)
    }

    /// Blocks until the answer has been read to its end, or until `data` returns false.
    func get(_ q: URLRequest, _ head: @escaping (HTTPURLResponse) throws -> Void, data: @escaping (Data) throws -> Bool) throws {
        let t = session.dataTask(with: q)
        lock.hold { self.head = head; body = data; result = nil; satisfied = false; cancelled = false; task = t }
        t.resume(); done.wait()
        let (e, ok): (Error?, Bool) = lock.hold { task = nil; self.head = nil; body = nil; return (result, satisfied) }
        if ok { return }
        if let e { throw e is URLError || (e as NSError).domain == NSURLErrorDomain ? Lost(why: "Connection: " + e.localizedDescription) : e }
    }
    func cancel() { lock.hold { cancelled = true; return task }?.cancel() }
    func close() { session.invalidateAndCancel() }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let h = r as? HTTPURLResponse else { throw Lost(why: "Connection returned nothing") }
            try head?(h); completionHandler(.allow)
        } catch { lock.hold { result = error }; completionHandler(.cancel) }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if lock.hold({ result != nil || satisfied }) { return }
        do { if try body?(data) == false { lock.hold { satisfied = true }; dataTask.cancel() } } catch { lock.hold { result = error }; dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.hold { if result == nil { result = error } }
        done.signal()
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest q: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var q = q
        // Cookies belong to the site they came from.
        if q.url?.host != task.originalRequest?.url?.host { q.setValue(nil, forHTTPHeaderField: "Cookie") }
        for k in ["Range", "If-Range", "Accept-Encoding"] { q.setValue(task.originalRequest?.value(forHTTPHeaderField: k), forHTTPHeaderField: k) }
        completionHandler(q)
    }
}
