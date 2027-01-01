import AVFoundation
import Combine
import Network
import Photos
import UIKit
import UserNotifications

/// Owns every download: the queue, the state of each one, and what is kept between runs.
@MainActor final class Manager: ObservableObject {
    static let safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1"
    @Published private(set) var jobs: [Job]
    @Published private(set) var settings: Settings
    /// A download that just ended.
    let ended = PassthroughSubject<Job, Never>()
    let engine = Engine()

    private final class Running { var task: Task<Void, Never>?; var streams: [FastDownload] = []; let stop = Flag() }
    final class Flag: @unchecked Sendable { private let l = NSLock(); private var v = false; var on: Bool { l.hold { v } }; func raise() { l.hold { v = true } } }
    private var running: [String: Running] = [:]
    private var cookies: [String: String] = [:] // kept in memory only
    private var infos: [String: Obj] = [:]
    private let limiter = Limiter()
    private var online = true, dirty = false
    private let net = NWPathMonitor(); private var path: NWPath?
    private let awake = Awake()

    init() {
        settings = Disk.load("settings.json", over: Settings())
        let f = Disk.base.appendingPathComponent("jobs.json")
        if let d = try? Data(contentsOf: f) {
            if let l = try? JSONDecoder().decode([Job].self, from: d) { jobs = l } else { jobs = []; try? d.write(to: f.appendingPathExtension("broken")) }
        } else { jobs = [] }
        for i in jobs.indices { if jobs[i].state == .active { jobs[i].state = .queued }; jobs[i].rest() }
        limiter.set(kb: settings.limitKB)
        let ids = Set(jobs.map(\.id))
        for u in (try? FileManager.default.contentsOfDirectory(at: Disk.work, includingPropertiesForKeys: nil)) ?? [] where !ids.contains(u.lastPathComponent) { try? FileManager.default.removeItem(at: u) }
        net.pathUpdateHandler = { [weak self] p in Task { @MainActor in self?.path = p; self?.network() } }
        net.start(queue: .main)
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.persist() } }
    }

    func persist() { if dirty { dirty = false; Disk.save(jobs, "jobs.json") } }
    func find(_ id: String) -> Job? { jobs.first { $0.id == id } }
    private func edit(_ id: String, _ f: (inout Job) -> Void) { if let i = jobs.firstIndex(where: { $0.id == id }) { var j = jobs[i]; f(&j); jobs[i] = j; dirty = true } }

    func change(_ f: (inout Settings) -> Void) {
        f(&settings); limiter.set(kb: settings.limitKB); Disk.save(settings, "settings.json")
        network(); pump()
    }

    private func network() {
        let ok = path.map { $0.status == .satisfied && (!settings.wifiOnly || !$0.isExpensive) } ?? true, was = online
        online = ok
        if ok && !was { pump() }
        // Wi-Fi went away while mobile data is not allowed.
        if !ok && was && path?.status == .satisfied { for j in jobs where j.state == .active { edit(j.id) { $0.rest(); $0.state = .queued; $0.stage = .offline }; halt(j.id) } }
    }

    // ---- adding ----

    @discardableResult func addVideo(_ url: String, _ preset: String, title: String? = nil, thumb: String? = nil, duration: Int = 0, uploader: String = "", info: Obj? = nil, desc: String = "", later: Bool = false) -> Job? {
        guard Links.isValid(url) else { return nil }
        if info == nil, let j = jobs.first(where: { $0.video && $0.url == url && $0.preset == preset && ($0.running || $0.state == .paused) }) { if j.state == .paused { resume(j.id) }; return j }
        let p = Formats.presets.contains(preset) ? preset : "best"
        var j = Job(url: url, video: true, preset: p, title: title ?? url, category: p == "mp3" || p == "m4a" ? .audio : .video, uploader: uploader, duration: duration, desc: desc)
        if later { j.state = .paused }
        if let info { infos[j.id] = info }
        push(j)
        if let thumb { loadThumb(j.id, thumb) }
        return j
    }

    @discardableResult func addFile(_ url: String, name: String? = nil, ua: String = "", referrer: String = "", cookie: String? = nil, desc: String = "", later: Bool = false) -> Job? {
        guard Links.isValid(url) else { return nil }
        let n = Links.safe(name ?? ""), g = Links.nameFromUrl(url), shown = !n.isEmpty ? n : !g.isEmpty ? g : Links.host(url)
        var j = Job(url: url, video: false, title: shown, name: n, category: .of(shown), referrer: referrer, ua: ua, desc: desc)
        if later { j.state = .paused }
        if let cookie, !cookie.isEmpty { cookies[j.id] = cookie }
        push(j)
        return j
    }

    private func push(_ j: Job) { jobs.insert(j, at: 0); dirty = true; pump() }
    private func loadThumb(_ id: String, _ url: String) {
        Task { if let u = URL(string: url), let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 { try? d.write(to: Disk.thumbs.appendingPathComponent(id)) } }
    }

    // ---- the queue ----

    func pump() {
        #if DEBUG
        if Demo.args.contains("-demo") { return }
        #endif
        var free = settings.maxActive - jobs.filter { $0.state == .active }.count
        for j in jobs.reversed() where j.state == .queued && running[j.id] == nil {
            if !online { if j.stage != .offline { edit(j.id) { $0.stage = .offline } }; continue }
            if free <= 0 { if j.stage == .offline { edit(j.id) { $0.stage = .none } }; continue }
            free -= 1
            edit(j.id) { $0.state = .active; $0.stage = .start; $0.error = nil; $0.detail = nil }
            let r = Running(); running[j.id] = r
            if settings.notify { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
            r.task = Task { await run(j.id, r); running[j.id] = nil; persist(); pump() }
        }
        awake.set(settings.background && jobs.contains { $0.state == .active })
    }

    private func run(_ id: String, _ r: Running) async {
        var tries = 0
        while true {
            do {
                if find(id)?.video == true { try await video(id, r) } else { try await file(id, r) }
                if let j = find(id), j.state == .done { ended.send(j); notify(j) }
                return
            } catch {
                if error is Stopped || r.stop.on || find(id)?.state != .active { return }
                let full = error is DiskFull || (error as NSError).code == NSFileWriteOutOfSpaceError || Disk.free < 30 << 20
                if let e = error as? Lost, !full {
                    if !online { edit(id) { $0.rest(); $0.state = .queued; $0.stage = .offline }; return }
                    tries += 1
                    if tries <= 2 {
                        edit(id) { $0.rest(); $0.stage = .start }
                        try? await Task.sleep(nanoseconds: UInt64(tries) * 2_000_000_000)
                        if r.stop.on { return }
                        continue
                    }
                    fail(id, Explain.message(e.why), e.why)
                } else if full { fail(id, "ذاكرة الهاتف ممتلئة. وفّر مساحة ثم أعد المحاولة.", "\(error)") }
                else if let e = error as? EngineError { fail(id, e.shown, e.detail) }
                else if let e = error as? HttpFailure { fail(id, Manager.text(e.code), "HTTP \(e.code)") }
                else { fail(id, Explain.message("\(error)"), "\(error)") }
                return
            }
        }
    }
    private func fail(_ id: String, _ text: String, _ detail: String) { edit(id) { $0.rest(); $0.state = .error; $0.error = text; $0.detail = detail }; if let j = find(id) { ended.send(j); notify(j) } }

    private static func text(_ c: Int) -> String {
        switch c {
        case 401, 407: return "الخادم يطلب تسجيل الدخول. افتح الرابط من زر المتصفح داخل صقر."
        case 403, 410: return "رفض الخادم الطلب. قد يكون الرابط منتهياً، فاحصل على رابط جديد."
        case 404: return "الملف غير موجود على الخادم."
        case 429, 503, 509: return "الخادم مشغول. انتظر قليلاً ثم أعد المحاولة."
        default: return "رد الخادم بخطأ (\(c))."
        }
    }
    nonisolated private static func room(_ need: Int64) throws { if Disk.free < need + 30 << 20 { throw EngineError(shown: "لا توجد مساحة كافية في الهاتف. وفّر مساحة ثم أعد المحاولة.", detail: "need \(need) bytes") } }

    private func folder(_ id: String) -> URL { let d = Disk.work.appendingPathComponent(id); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d }

    private func file(_ id: String, _ r: Running) async throws {
        guard let job = find(id) else { return }
        let dir = folder(id), part = dir.appendingPathComponent("file")
        var h = ["User-Agent": job.ua.isEmpty ? Manager.safari : job.ua]
        if !job.referrer.isEmpty { h["Referer"] = job.referrer }
        if let c = cookies[id] { h["Cookie"] = c }
        guard let d = FastDownload(job.url, headers: h, file: part, connections: settings.connections, limiter: limiter) else { throw EngineError(shown: "هذا ليس رابطاً صحيحاً.", detail: job.url) }
        func pick(_ d: FastDownload) -> String {
            var n = !job.name.isEmpty ? job.name : d.serverName ?? Links.nameFromUrl(job.url)
            if n.isEmpty { n = Links.host(job.url) }
            if Links.ext(n).isEmpty, let e = Links.extForMime(d.contentType) { n += "." + e }
            return n
        }
        d.onReady = { [weak self] d in
            let n = pick(d), total = d.total
            if d.contentType?.hasPrefix("text/html") == true && Category.of(n) != .other { throw EngineError(shown: "أرسل الخادم صفحة ويب بدل الملف. افتح الرابط من زر المتصفح داخل صقر.", detail: "text/html") }
            try Manager.room(total - d.done)
            Task { @MainActor in self?.edit(id) { $0.title = n; $0.name = n; $0.category = .of(n); $0.total = total; if $0.state == .active { $0.stage = .file } } }
        }
        try await track(id, r, [d], .file)
        try finish(id, part, pick(d), dir)
    }

    private func video(_ id: String, _ r: Running) async throws {
        guard let job = find(id) else { return }
        let dir = folder(id), saved = dir.appendingPathComponent("video.json")
        var info = infos[id]
        if info == nil, let t = (try? FileManager.default.attributesOfItem(atPath: saved.path))?[.modificationDate] as? Date, Date().timeIntervalSince(t) < 7200, let d = try? Data(contentsOf: saved) { info = try? JSONSerialization.jsonObject(with: d) as? Obj }
        var refreshed = false, slow = false
        while true {
            if info == nil {
                let v = try await engine.read(job.url, fresh: refreshed)
                if r.stop.on { throw Stopped() }
                if v.isList { expand(job, v); return }
                info = v.json
                edit(id) { $0.title = v.title; $0.uploader = v.uploader; $0.duration = v.duration }
                if let t = v.thumbnail { loadThumb(id, t) }
            }
            infos[id] = info
            try? JSONSerialization.data(withJSONObject: info!).write(to: saved)
            guard var plan = Formats.plan(info!, job.preset) else { throw EngineError(shown: "لم يُعثر على فيديو في هذا الرابط.", detail: "no formats") }
            edit(id) { $0.height = plan.height; $0.total = plan.size }
            try Manager.room(plan.size * (plan.streams.count > 1 ? 2 : 1) - (find(id)?.done ?? 0))
            if slow { plan.viaEngine = true }
            do { return try await download(id, r, plan, info!, dir) } catch let e as HttpFailure {
                // Video addresses expire. Ask the site for new ones once.
                if slow || ![403, 404, 410].contains(e.code) { throw e }
                // If the site still refuses, yt-dlp fetches it its own way, slower but tolerated.
                if refreshed { slow = true; continue }
                refreshed = true; info = nil; infos[id] = nil
            }
        }
    }

    private func download(_ id: String, _ r: Running, _ plan: Plan, _ info: Obj, _ dir: URL) async throws {
        guard let job = find(id) else { return }
        let n = settings.connections, title = Links.fromTitle(job.title), s = plan.streams
        let label = plan.audioOnly == nil && plan.height > 0 ? "\(title) \(plan.height)p" : title
        let files: [URL]
        if plan.direct {
            files = s.map { dir.appendingPathComponent("s.\(Links.safe($0.id)).\($0.ext)") }
            let ds = s.enumerated().compactMap { i, x in FastDownload(x.url, headers: x.headers, file: files[i], connections: i == 0 ? n : max(4, n / 4), limiter: limiter) }
            guard ds.count == s.count else { throw EngineError(shown: Explain.message(""), detail: "bad stream address") }
            try await track(id, r, ds, .video)
        } else {
            for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("s.") { try? FileManager.default.removeItem(at: f) }
            let stop = r.stop, m = Meter()
            files = try await engine.fetch(job.url, info, plan, dir, connections: n, limitKB: settings.limitKB) { [weak self] done, total in
                if let v = m.take(done) {
                    Task { @MainActor in self?.edit(id) { if $0.state == .active { $0.done = done; $0.total = max(total, done); $0.speed = v; $0.stage = .video; $0.connections = n; $0.speeds = Array(($0.speeds + [v]).suffix(60)) } } }
                }
                return stop.on
            }
        }
        if r.stop.on { throw Stopped() }
        edit(id) { $0.rest(); $0.stage = .process }
        func at(_ x: String) -> URL { let u = dir.appendingPathComponent(x); try? FileManager.default.removeItem(at: u); return u }
        let made: URL, t = job.title, who = find(id)?.uploader ?? ""
        if plan.audioOnly == "mp3" { made = at("done.mp3"); try await engine.sound(files[0], made, mode: SAQR_MP3, title: t, artist: who) }
        else if plan.audioOnly == "m4a" { made = at("done.m4a"); try await engine.sound(files[0], made, mode: s[0].aac ? SAQR_COPY : SAQR_AAC, title: t, artist: who) }
        else if files.count == 1 {
            // A stream cut in pieces arrives as one long broadcast file, which Photos and the player refuse.
            let ts = !plan.direct && plan.playable
            made = ts ? at("done.mp4") : files[0]
            if ts { try await engine.join(files[0], nil, made, title: t, artist: who) }
        } else {
            var sound = files[1]
            if plan.playable && !s[1].aac && !s[1].acodec.isEmpty { sound = at("sound.m4a"); try await engine.sound(files[1], sound, mode: SAQR_AAC, title: "", artist: "") }
            made = at(plan.playable ? "done.mp4" : "done.mkv")
            try await engine.join(files[0], sound, made, title: t, artist: who)
        }
        if r.stop.on { throw Stopped() }
        try finish(id, made, "\(label).\(made.pathExtension)", dir)
    }

    private final class Meter: @unchecked Sendable {
        private let l = NSLock(); private var last: Int64 = 0, at = Date(), speed: Int64 = 0
        func take(_ n: Int64) -> Int64? { l.hold { let d = Date().timeIntervalSince(at); if d < 0.7 { return nil }; speed = (Int64(Double(max(0, n - last)) / d) + speed) / 2; last = n; at = Date(); return speed } }
    }

    /// Runs the streams side by side and reports them as one download.
    private func track(_ id: String, _ r: Running, _ ds: [FastDownload], _ stage: Stage) async throws {
        r.streams = ds
        defer { r.streams = [] }
        if r.stop.on { throw Stopped() }
        let meter = Task {
            var last: Int64 = 0, at = Date(), speed = 0.0, tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                let now = Date(), got = ds.reduce(0) { $0 + $1.transferred }, v = Double(got - last) / now.timeIntervalSince(at)
                speed = speed == 0 ? v : speed * 0.6 + v * 0.4; last = got; at = now; tick += 1
                let totals = ds.map(\.total)
                if got == 0 && totals.allSatisfy({ $0 == 0 }) { continue }
                let total = totals.reduce(0, +), done = ds.reduce(0) { $0 + $1.done }, live = ds.reduce(0) { $0 + $1.active }, map = ds.max { $0.total < $1.total }?.pieces(48)
                edit(id) { j in
                    guard j.state == .active else { return }
                    j.stage = stage; j.done = done; j.total = totals.allSatisfy { $0 > 0 } ? total : max(j.total, total); j.speed = Int64(speed); j.connections = live; j.pieces = map
                    if tick % 2 == 0 { j.speeds = Array((j.speeds + [Int64(speed)]).suffix(60)) }
                }
            }
        }
        defer { meter.cancel() }
        // When one stream fails it stops the others. The first real reason is the one worth showing.
        let errors = await withTaskGroup(of: Error?.self) { g in
            for d in ds {
                g.addTask { await withCheckedContinuation { c in Thread { do { try d.run(); c.resume(returning: nil) } catch { ds.forEach { $0.stop() }; c.resume(returning: error) } }.start() } }
            }
            var l: [Error] = []; for await e in g { if let e { l.append(e) } }; return l
        }
        if let e = errors.first(where: { !($0 is Stopped) }) ?? errors.first { throw e }
    }

    private func finish(_ id: String, _ file: URL, _ name: String, _ dir: URL) throws {
        guard let job = find(id), job.state == .active else { throw Stopped() }
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let c = job.video ? job.category : Category.of(name), p = try Disk.keep(file, name, c, sort: settings.sortFolders), n = (p as NSString).lastPathComponent
        edit(id) { $0.rest(); $0.state = .done; if !$0.video { $0.title = n }; $0.name = n; $0.category = c; $0.path = p; $0.done = size; $0.total = size; $0.speeds = [] }
        cookies[id] = nil; infos[id] = nil
        try? FileManager.default.removeItem(at: dir)
        if settings.photos, c == .video || c == .image, let j = find(id) { Task { _ = await toPhotos(j) } }
    }

    /// A link that turned out to be a playlist or a post with several clips becomes one download for each.
    private func expand(_ job: Job, _ v: VideoInfo) {
        let new = v.items.map { i -> Job in
            let n = Job(url: i.url, video: true, preset: job.preset, title: i.title, category: job.category, uploader: v.uploader, duration: i.duration)
            if let j = i.json { infos[n.id] = j }
            if let t = i.thumbnail { loadThumb(n.id, t) }
            return n
        }
        if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs.replaceSubrange(i...i, with: new); dirty = true }
    }

    // ---- what the person asks for ----

    private func halt(_ id: String) { if let r = running[id] { r.stop.raise(); r.streams.forEach { $0.stop() } } }
    func pause(_ id: String) {
        guard find(id)?.running == true else { return }
        edit(id) { $0.rest(); $0.state = .paused }
        halt(id); pump()
    }
    func resume(_ id: String) {
        guard find(id)?.waiting == true else { return }
        edit(id) { $0.rest(); $0.state = .queued; $0.error = nil; $0.detail = nil }
        pump()
    }
    func remove(_ id: String, file: Bool = false) {
        guard let j = find(id) else { return }
        jobs.removeAll { $0.id == id }; dirty = true
        halt(id); let t = running[id]?.task
        cookies[id] = nil; infos[id] = nil
        Task {
            await t?.value
            try? FileManager.default.removeItem(at: Disk.work.appendingPathComponent(id)); try? FileManager.default.removeItem(at: Disk.thumbs.appendingPathComponent(id))
            if file, let f = j.file { try? FileManager.default.removeItem(at: f) }
        }
        pump()
    }
    /// Fetches the same link again as a new download. The file that is already on the phone stays.
    func again(_ id: String) -> Job? {
        guard let j = find(id) else { return nil }
        let c = cookies[id]
        remove(id)
        return j.video ? addVideo(j.url, j.preset, title: j.title, duration: j.duration, uploader: j.uploader, desc: j.desc) : addFile(j.url, name: j.name, ua: j.ua, referrer: j.referrer, cookie: c, desc: j.desc)
    }
    func pauseAll() { for s in [JobState.queued, .active] { for j in jobs where j.state == s { pause(j.id) } } }
    func resumeAll() { for j in jobs.reversed() where j.state == .paused { resume(j.id) } }
    func clearDone() { for j in jobs where j.state == .done { remove(j.id) } }

    /// Returns nil when it worked, or what to tell the person.
    func toPhotos(_ j: Job) async -> String? {
        guard let f = j.file, FileManager.default.fileExists(atPath: f.path) else { return "الملف لم يعد موجوداً في مكانه." }
        let ok = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard ok == .authorized || ok == .limited else { return "اسمح لصقر بالإضافة إلى الصور من إعدادات الآيفون." }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: j.category == .image ? .photo : .video, fileURL: f, options: nil) }
            return nil
        } catch { return "تطبيق الصور لا يقبل هذا النوع من الملفات." }
    }

    private func notify(_ j: Job) {
        guard settings.notify, UIApplication.shared.applicationState == .background else { return }
        let c = UNMutableNotificationContent(); c.title = j.state == .done ? "اكتمل التحميل" : "تعذّر التحميل"; c.body = j.title; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: j.id, content: c, trigger: nil))
    }

    #if DEBUG
    func demo(_ l: [Job]) { jobs = l }
    #endif
}

/// iOS freezes an app soon after it leaves the screen. Silent sound, mixed under whatever is playing, keeps downloads going until they end.
@MainActor final class Awake {
    private var player: AVAudioPlayer?, on = false
    init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            if (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue { Task { @MainActor in self?.play() } }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.play() } }
    }
    func set(_ v: Bool) {
        if v == on { return }
        on = v
        if v { play() } else { player?.stop(); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
    private func play() {
        guard on else { return }
        if player == nil { player = try? AVAudioPlayer(data: Awake.silence); player?.numberOfLoops = -1 }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
    }
    /// One second of nothing, as a WAV file.
    private static let silence: Data = {
        let n = 8000 * 2; var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: "RIFF".utf8); u32(36 + n); d.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        d.append(contentsOf: "data".utf8); u32(n); d.append(Data(count: n))
        return d
    }()
}
