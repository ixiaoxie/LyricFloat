import Darwin
import Foundation
import LyricCore

struct MusicTrack: Codable, Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var albumArtist: String? = nil
    var key: String { "\(id)|\(title)|\(artist)|\(album)|\(Int(duration))" }
    var artworkAlbum: String? {
        guard !album.isEmpty else { return nil }
        let credit = albumArtist.flatMap { $0.isEmpty ? nil : $0 } ?? artist
        return credit.isEmpty ? nil : "\(credit.count):\(credit)\(album)"
    }
}
struct MusicSnapshot: Decodable {
    var state: String
    var position: Double?
    var track: MusicTrack?
    var favorited: Bool?
}
enum MusicError: LocalizedError {
    case unavailable(String)
    case automationDenied
    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        case .automationDenied: return "请在系统设置 → 隐私与安全性 → 自动化，允许「浮光歌词」控制 Music。"
        }
    }
}

enum MusicCommand: String {
    case previous = "previousTrack", playPause = "playpause", next = "nextTrack"
}

final class MusicBridge {
    // Playback uses the public scripting dictionary; favorites can fall back to native AX menus.
    private static let favoriteScript = #"""
    function favoriteProperty(t) {
      try { const value = t.favorited(); if (typeof value === 'boolean') return {name:'favorited',value:value}; } catch (_) {}
      // Older Music dictionaries called the same public property "loved".
      try { const value = t.loved(); if (typeof value === 'boolean') return {name:'loved',value:value}; } catch (_) {}
      return null;
    }
    function favoriteValue(t) {
      const property = favoriteProperty(t);
      return property === null ? null : property.value;
    }

    """#
    static let script = favoriteScript + #"""
    const m = Application('com.apple.Music');
    function optional(read) {
      try { return read(); } catch (_) { return null; }
    }
    function string(value) {
      return typeof value === 'string' ? value : '';
    }
    function snapshot() {
      if (!m.running()) return {state:'closed'};
      const state = m.playerState();
      if (state === 'stopped') return {state:'stopped'};
      if (typeof state !== 'string' || !state) throw Error('Music player state is unavailable');
      const position = optional(() => m.playerPosition());
      const result = {state:state, position:Number.isFinite(position) && position >= 0 ? position : null, track:null};
      const t = optional(() => m.currentTrack);
      if (!t) return result;
      const title = string(optional(() => t.name()));
      const duration = optional(() => t.duration());
      if (!title || !Number.isFinite(duration) || duration < 0) return result;
      result.track = {
        id:string(optional(() => t.persistentID())), title:title,
        artist:string(optional(() => t.artist())), album:string(optional(() => t.album())), duration:duration,
        albumArtist:string(optional(() => t.albumArtist()))
      };
      result.favorited = favoriteValue(t);
      return result;
    }
    JSON.stringify(snapshot());
    """#
    private let queue = DispatchQueue(label: "local.lyricfloat.music", qos: .userInitiated)
    private var busy = false
    private var firstPoll = true
    private let artworkQueue = DispatchQueue(label: "local.lyricfloat.artwork", qos: .utility)

    func command(_ command: MusicCommand, completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async {
            let result = Result { _ = try Self.run(arguments:["-l","JavaScript","-e","const m=Application('com.apple.Music'); if(m.running()) m.\(command.rawValue)();"],timeout:5) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func setFavorite(_ value: Bool, track: MusicTrack, completion: @escaping (Result<Bool, Error>) -> Void) {
        queue.async {
            let result = Result { () throws -> Bool in
                // Metadata is data passed through argv, never executable script text.
                let expected = String(data:try JSONEncoder().encode(track),encoding:.utf8)!
                let script = Self.favoriteScript + #"""
                function run(argv) {
                  const m = Application('com.apple.Music');
                  const expected = JSON.parse(argv[0]), value = JSON.parse(argv[1]);
                  if (typeof value !== 'boolean') throw Error('Invalid favorite value');
                  function checkedTrack() {
                    if (!m.running()) throw Error('Music is not running');
                    const t = m.currentTrack;
                    let id = ''; try { id = t.persistentID(); } catch (_) {}
                    if (t.name() !== expected.title || t.artist() !== expected.artist || t.album() !== expected.album ||
                        (expected.id && id !== expected.id) || Math.trunc(t.duration()) !== Math.trunc(expected.duration))
                      throw Error('Track changed before updating favorite');
                    return t;
                  }
                  const property = favoriteProperty(checkedTrack());
                  if (property === null) throw Error('Favorite status is unavailable for this track');
                  checkedTrack();
                  if (property.name === 'favorited') m.currentTrack.favorited = value;
                  else m.currentTrack.loved = value;
                  // Confirmation must use a new script process. Music can return the
                  // old favorite value for the entire lifetime of this JXA execution.
                  return JSON.stringify(value);
                }
                """#
                _ = try Self.run(arguments:["-l","JavaScript","-e",script,expected,value ? "true" : "false"],timeout:5)
                // Never repeat the mutation: only fresh-process reads may be retried.
                for attempt in 0..<5 {
                    if attempt > 0 { Thread.sleep(forTimeInterval:0.2) }
                    let snapshot = try Self.read(timeout:2)
                    guard snapshot.track?.key == track.key else {
                        throw MusicError.unavailable("歌曲已切换，已停止确认喜欢状态。请对当前歌曲重试。")
                    }
                    if snapshot.favorited == value { return value }
                }
                // AX may time out while Music is still applying the earlier write.
                // Confirm again before reporting failure, never repeat a toggle.
                let confirmed = try FavoriteConfirmation.perform(action: {
                    _ = try MusicFavoriteControl.set(value,track:track)
                }, confirmed: {
                    let snapshot = try Self.read(timeout:2)
                    guard snapshot.track?.key == track.key else {
                        throw MusicError.unavailable("歌曲已切换，已停止确认喜欢状态。请对当前歌曲重试。")
                    }
                    return snapshot.favorited == value
                }, wait: { Thread.sleep(forTimeInterval:0.5) })
                guard confirmed else { throw MusicError.unavailable("Music 尚未确认喜欢状态，请稍后重试。") }
                return value
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func seek(to position: Double, track: MusicTrack, completion: @escaping (Result<MusicSnapshot, Error>) -> Void) {
        queue.async {
            let result = Result { () throws -> MusicSnapshot in
                guard let target = PlaybackSeek.target(position,duration:track.duration) else { throw MusicError.unavailable("这首歌暂不支持调整进度。") }
                let expected = String(data:try JSONEncoder().encode(track),encoding:.utf8)!
                let script = Self.favoriteScript + #"""
                function run(argv) {
                  const m = Application('com.apple.Music');
                  if (!m.running()) throw Error('Music is not running');
                  const expected = JSON.parse(argv[0]), t = m.currentTrack;
                  let id = ''; try { id = t.persistentID(); } catch (_) {}
                  if (t.name() !== expected.title || t.artist() !== expected.artist || t.album() !== expected.album || (expected.id && id !== expected.id))
                    throw Error('Track changed before seeking');
                  const target = Number(argv[1]);
                  if (!Number.isFinite(target)) throw Error('Invalid playback position');
                  m.playerPosition = Math.max(0, Math.min(target, Math.max(0,t.duration()-0.05)));
                  return JSON.stringify({state:m.playerState(),position:m.playerPosition(),favorited:favoriteValue(t),track:{id:id,title:t.name(),artist:t.artist(),album:t.album(),duration:t.duration()}});
                }
                """#
                let data = try Self.run(arguments:["-l","JavaScript","-e",script,expected,String(target)],timeout:5)
                return try JSONDecoder().decode(MusicSnapshot.self,from:data)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func artwork(for track: MusicTrack, completion: @escaping (Data?) -> Void) {
        artworkQueue.async {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("lyricfloat-art-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at:url) }
            // Pass metadata as argv, never interpolate song names into executable script text.
            let script = #"""
            on run argv
              set expectedMetadata to {item 2 of argv, item 3 of argv, item 4 of argv, (item 6 of argv) as integer}
              set expectedID to item 5 of argv
              tell application id "com.apple.Music"
                if not running then return ""
                set t to get current track
                set {trackMetadata, trackID} to my artworkIdentity(t)
                considering case, diacriticals, hyphens, punctuation and white space
                  if trackMetadata is not expectedMetadata then return ""
                  if expectedID is not "" and trackID is not expectedID then return ""
                  set cover to raw data of artwork 1 of t
                  -- The playback target can change while Music fetches the bytes.
                  set playingNow to get current track
                  if my artworkIdentity(playingNow) is not {trackMetadata, trackID} then return ""
                end considering
              end tell
              set f to open for access POSIX file (item 1 of argv) with write permission
              try
                set eof f to 0
                write cover to f
                close access f
              on error e
                close access f
                error e
              end try
              return "ok"
            end run

            on artworkIdentity(t)
              tell application id "com.apple.Music"
                set trackID to ""
                try
                  set musicID to persistent ID of t
                  if musicID is not missing value then set trackID to musicID
                end try
                return {{name of t, artist of t, album of t, (duration of t) div 1}, trackID}
              end tell
            end artworkIdentity
            """#
            let result = try? Self.run(arguments:["-e", script, url.path, track.title, track.artist,
                                                  track.album, track.id, String(Int(track.duration))],timeout:5)
            let accepted = result.map { String(decoding:$0, as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) } == "ok"
            let data = accepted ? try? Data(contentsOf:url) : nil
            DispatchQueue.main.async { completion(data) }
        }
    }

    func poll(_ completion: @escaping (Result<MusicSnapshot, Error>) -> Void) {
        guard !busy else { return }
        busy = true
        let timeout: Double = firstPoll ? 30 : 5
        firstPoll = false
        queue.async {
            let result = Result { try Self.read(timeout:timeout) }
            DispatchQueue.main.async { self.busy = false; completion(result) }
        }
    }

    static func read(timeout: Double = 5) throws -> MusicSnapshot {
        let data = try run(arguments:["-l","JavaScript","-e",script],timeout:timeout)
        do {
            return try JSONDecoder().decode(MusicSnapshot.self,from:data)
        } catch {
            NSLog("Music snapshot decoding failed (%d bytes): %@",data.count,String(describing:error))
            throw MusicError.unavailable("Music 返回了无法读取的播放状态，正在自动重试。")
        }
    }

    private static func run(arguments: [String], timeout: Double) throws -> Data {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("lyricfloat-script-\(UUID().uuidString)")
        let output = directory.appendingPathComponent("stdout")
        let errors = directory.appendingPathComponent("stderr")
        let status: Int32
        let data: Data
        let error: String
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }
            // Open each standard stream in the child. No Foundation Pipe descriptors
            // are shared across simultaneous playback and artwork script launches.
            let pid = try spawn(arguments: arguments, stdout: output.path, stderr: errors.path)
            status = try waitForScript(pid, timeout: timeout)
            data = try Data(contentsOf: output)
            error = String(decoding: try Data(contentsOf: errors), as: UTF8.self)
        } catch let error as MusicError {
            throw error
        } catch {
            let details = error as NSError
            NSLog("Music script transport failed (%@ %ld): %@", details.domain, details.code, details.localizedDescription)
            throw MusicError.unavailable("暂时无法读取 Apple Music，正在自动重试。")
        }
        guard status == 0 else {
            if error.contains("1743") || error.localizedCaseInsensitiveContains("not authorized") {
                throw MusicError.automationDenied
            }
            if error.contains("FAVORITE_UNCONFIRMED") {
                throw MusicError.unavailable("Apple Music 尚未确认喜欢状态，已重新读取。若状态没有改变，请在 Music 中确认这首歌是否支持收藏。")
            }
            if error.contains("Track changed before updating favorite") {
                throw MusicError.unavailable("歌曲已切换，已停止修改喜欢状态。请对当前歌曲重试。")
            }
            throw MusicError.unavailable("暂时读不到 Music：\(error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return data
    }

    private static func checkPOSIX(_ code: Int32) throws {
        if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
    }

    private static func spawn(arguments: [String], stdout: String, stderr: String) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        try checkPOSIX(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try checkPOSIX(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        try checkPOSIX(posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdout, O_WRONLY | O_CREAT | O_TRUNC, 0o600))
        try checkPOSIX(posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderr, O_WRONLY | O_CREAT | O_TRUNC, 0o600))

        var attributes: posix_spawnattr_t?
        try checkPOSIX(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try checkPOSIX(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)))
        let executable = "/usr/bin/osascript"
        var argv = ([executable] + arguments).map { strdup($0) }
        var envp = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") }
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        if argv.contains(nil) || envp.contains(nil) { try checkPOSIX(ENOMEM) }
        argv.append(nil)
        envp.append(nil)
        var pid: pid_t = 0
        try checkPOSIX(posix_spawn(&pid, executable, &actions, &attributes, &argv, &envp))
        return pid
    }

    private static func waitForScript(_ pid: pid_t, timeout: Double) throws -> Int32 {
        var status: Int32 = 0
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid { return status }
            if result == -1 && errno != EINTR { try checkPOSIX(errno) }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                // Reap the timed-out child before allowing another poll.
                kill(pid, SIGKILL)
                while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                throw MusicError.unavailable("Music 暂时没有响应，正在自动重试。")
            }
            Thread.sleep(forTimeInterval: 0.03)
        }
    }
}
