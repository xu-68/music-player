import AVFoundation
import UIKit
import FlamingoCore
import MediaPlayer
import Observation

actor LocalMixStore {
    private let key = "dailyMix.v1"
    private lazy var mix: DailyMix = {
        guard let data = AppPreferences.defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(DailyMix.self, from: data) else { return DailyMix() }
        return saved
    }()

    private func save() {
        if let data = try? JSONEncoder().encode(mix) {
            AppPreferences.defaults.set(data, forKey: key)
        }
    }

    func record(_ event: DailyMix.Event, id: UUID, at date: Date) {
        mix.record(event, id: id, at: date)
        save()
    }

    func picks(_ tracks: [Track], followed: [String], now: Date) -> [UUID] {
        let ids = mix.picks(from: tracks, followed: followed, at: now)
        save()
        return ids
    }
}

@MainActor @Observable final class PlayerStore {
    @ObservationIgnored let dailyMix = LocalMixStore()
    @ObservationIgnored private var heard: Double = 0
    @ObservationIgnored private var lastSample: Double?
    @ObservationIgnored private var countedListen = false

    private func feedback(_ event: DailyMix.Event) {
        guard let id = queue.current?.trackID else { return }
        let date = Date()
        Task { [dailyMix] in await dailyMix.record(event, id: id, at: date) }
    }

    private func manualSkip() {
        guard wantsPlayback, heard >= 1, heard < 20, !countedListen else { return }
        feedback(.skipped)
    }

    private(set) var queue = PlaybackQueue()
    private(set) var isPlaying = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    private(set) var lines: [LyricLine] = []
    private(set) var seekRevision = 0
    var errorMessage: String?
    private(set) var sleepPlan: SleepPlan?
    var sleepDeadline: Date? { sleepPlan?.deadline }
    @ObservationIgnored let library: LibraryStore
    @ObservationIgnored private var player = AVPlayer()
    @ObservationIgnored private(set) lazy var systemSession = MPNowPlayingSession(players: [player])

    private func activateSystemSession() {
        guard wantsPlayback, current != nil, !systemSession.isActive else { return }
        systemSession.becomeActiveIfPossible(completion: nil)
    }
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var controlObservation: NSKeyValueObservation?
    @ObservationIgnored private var rateObservation: NSKeyValueObservation?
    @ObservationIgnored private var cachedNowPlayingTrack: Track?
    @ObservationIgnored private var cachedNowPlayingInfo: [String: Any] = [:]
    @ObservationIgnored private var cachedArtworkName: String?
    @ObservationIgnored private var cachedMediaArtwork: MPMediaItemArtwork?
    @ObservationIgnored private var lastSystemSync: TimeInterval = 0
    @ObservationIgnored private var notifications: [NSObjectProtocol] = []
    @ObservationIgnored private var pendingSeek: UUID?
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var wantsPlayback = false
    @ObservationIgnored private var remoteTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var sleepFiring = false
    @ObservationIgnored private var lastPersistedPosition: Double = 0
    var current: Track? { queue.current.flatMap { library.track($0.trackID) } }
    // Read the media clock for visible karaoke frames, including rate changes and
    // buffering. Never extrapolate wall time beyond the actual audio position.
    var lyricPlaybackTime: Double {
        // Observe elapsed even while the timeline is paused so a seek within
        // the same lyric line redraws its word masks immediately.
        let position = elapsed
        guard pendingSeek == nil, player.currentItem?.status == .readyToPlay else { return position }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : position
    }
    var canGoNext: Bool {
        guard queue.current != nil else { return false }
        let index = queue.index + 1
        if index < queue.entries.count { return library.track(queue.entries[index].trackID) != nil }
        return queue.repeatMode == .all && queue.entries.first.flatMap { library.track($0.trackID) } != nil
    }
    var canGoPrevious: Bool {
        guard queue.current != nil else { return false }
        if queue.index > 0 { return library.track(queue.entries[queue.index - 1].trackID) != nil }
        return queue.repeatMode == .all && queue.entries.last.flatMap { library.track($0.trackID) } != nil
    }

    @ObservationIgnored private var initialized = false
    @ObservationIgnored private var lyricsTask: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?

    init(library: LibraryStore, deferred: Bool = false) {
        self.library = library
        guard !deferred else { return }
        bootstrap(restored: AppPreferences.defaults.data(forKey: "playbackQueue").flatMap {
            try? JSONDecoder().decode(PlaybackQueue.self, from: $0)
        })
    }

    func bootstrap(restored: PlaybackQueue?) {
        guard !initialized else { return }
        initialized = true
        configureAudioSession()
        observeEngine()
        observeNotifications()
        configureRemoteCommands()
        if let restored {
            let position = AppPreferences.defaults.double(forKey: "playbackPosition")
            queue = restored
            // Deferred launches have already validated the queue in Restore.
            if library.loaded {
                for id in Set(queue.entries.map(\.trackID)) where library.track(id) == nil { queue.removeTrack(id) }
            }
            loadCurrent(autoplay: false, restoring: true)
            seek(to: position)
        } else if let idString = AppPreferences.defaults.string(forKey: "lastTrack"), let id = UUID(uuidString: idString), library.track(id) != nil {
            queue.replace(with: [id]); loadCurrent(autoplay: false)
        }
    }
    private func configureAudioSession() {
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio) }
        catch { errorMessage = "无法配置音频会话：\(error.localizedDescription)" }
    }
    private func observeEngine() {
        player.automaticallyWaitsToMinimizeStalling = false
        let engine = player
        timeObserver = engine.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self, weak engine] _ in
            Task { @MainActor [weak self, weak engine] in
                guard let self, self.player === engine else { return }
                self.tick()
            }
        }
        controlObservation = engine.observe(\.timeControlStatus, options: [.new]) { [weak self, weak engine] _, _ in
            Task { @MainActor [weak self, weak engine] in
                guard let self, self.player === engine else { return }
                self.isPlaying = self.wantsPlayback && self.player.timeControlStatus == .playing
                if self.isPlaying { self.activateSystemSession() }
                self.updateNowPlaying()
            }
        }
        rateObservation = engine.observe(\.rate, options: [.new]) { [weak self, weak engine] _, _ in
            Task { @MainActor [weak self, weak engine] in
                guard let self, self.player === engine else { return }
                self.updateNowPlaying()
            }
        }
    }
    private func recoverMediaServices() {
        let position = elapsed
        pause(immediate: true)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        controlObservation?.invalidate(); rateObservation?.invalidate(); statusObservation?.invalidate()
        for (command, target) in remoteTargets { command.removeTarget(target) }
        remoteTargets.removeAll()
        systemSession.nowPlayingInfoCenter.nowPlayingInfo = nil
        player = AVPlayer()
        systemSession = MPNowPlayingSession(players: [player])
        configureAudioSession()
        configureRemoteCommands()
        observeEngine()
        if current != nil { loadCurrent(autoplay: false); seek(to: position) }
        // A media-services reset must never restart audio without user input.
    }
    func synchronizeSystemPlayback() {
        guard initialized else { return }
        tick()
        if isPlaying { activateSystemSession() }
        updateNowPlaying()
    }
    func play(_ track: Track, in tracks: [Track]? = nil, shuffled: Bool = false, startingAt: Int? = nil) {
        if track.id != queue.current?.trackID { manualSkip() }
        var source = tracks ?? library.tracks
        if !source.contains(where: { $0.id == track.id }) { source.append(track) }
        let index = startingAt.flatMap { source.indices.contains($0) && source[$0].id == track.id ? $0 : nil } ?? source.firstIndex(where: { $0.id == track.id }) ?? 0
        queue.replace(with: source.isEmpty ? [track.id] : source.map(\.id), startingAt: index, shuffled: shuffled)
        loadCurrent(autoplay: true)
    }
    func toggle() { wantsPlayback ? pause() : resume() }
    func resume() {
        guard current != nil else { return }
        resumeAfterInterruption = false
        if let deadline = sleepDeadline, deadline <= Date() { cancelSleepTimer() }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if elapsed >= duration, duration > 0 { seek(to: 0) }
            wantsPlayback = true
            fadeTask?.cancel()
            player.volume = AppPreferences.defaults.bool(forKey: "fadePlayback") ? 0 : 1
            player.play()
            activateSystemSession()
            fade(to: 1, seconds: AppPreferences.defaults.bool(forKey: "fadePlayback") ? 0.2 : 0) {}
        } catch { errorMessage = "无法开始播放：\(error.localizedDescription)" }
    }
    func pause(immediate: Bool = false) {
        resumeAfterInterruption = false
        wantsPlayback = false; isPlaying = false
        let duration = !immediate && AppPreferences.defaults.bool(forKey: "fadePlayback") ? 0.2 : 0
        fade(to: 0, seconds: duration) { [weak self] in
            guard let self else { return }
            self.player.pause(); self.player.volume = 1; self.updateNowPlaying()
        }
        persistQueue(); updateNowPlaying()
    }
    @discardableResult func next(automatic: Bool = false) -> Bool {
        if automatic, sleepPlan?.mode == .endOfTrack || automatic && sleepPlan?.mode == .endOfQueue && queue.index + 1 >= queue.entries.count {
            fireSleepTimer(); return false
        }
        // An unavailable manual skip must not pause the current song.
        guard automatic || canGoNext else { return false }
        if !automatic { manualSkip() }
        if queue.advance(automatic: automatic) { loadCurrent(autoplay: true); return true }
        pause(); return false
    }
    @discardableResult func previous() -> Bool {
        guard canGoPrevious else { return false }
        manualSkip()
        if queue.previous() { loadCurrent(autoplay: true); return true }
        return false
    }
    func seek(to value: Double) {
        guard value.isFinite, player.currentItem != nil else { return }
        elapsed = min(max(0, value), max(duration, 0))
        let token = UUID()
        lastSample = nil
        pendingSeek = token
        seekRevision &+= 1
        player.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.pendingSeek == token else { return }
                self.pendingSeek = nil
                // Reconcile with the audio clock even when the engine interrupts a seek.
                let actual = self.player.currentTime().seconds
                if actual.isFinite { self.elapsed = max(0, actual) }
                self.seekRevision &+= 1
                AppPreferences.defaults.set(self.elapsed, forKey: "playbackPosition")
                self.updateNowPlaying()
            }
        }
        AppPreferences.defaults.set(elapsed, forKey: "playbackPosition")
        updateNowPlaying()
    }
    func toggleShuffle() { queue.toggleShuffle(); persistQueue() }
    func cycleRepeat() { queue.repeatMode = queue.repeatMode.next; persistQueue() }
    func enqueue(_ id: UUID, next: Bool) {
        enqueue([id], next: next)
    }
    func enqueue(_ ids: [UUID], next: Bool) {
        let wasEmpty = queue.current == nil
        queue.insert(ids, next: next)
        if wasEmpty { loadCurrent(autoplay: false) }
        persistQueue()
    }
    func removeQueueEntry(_ id: UUID) { queue.remove(id); persistQueue() }
    func moveQueueEntries(from: IndexSet, to: Int) { queue.move(from: from, to: to); persistQueue() }
    func moveQueueEntryNext(_ id: UUID) { queue.moveNext(id); persistQueue() }
    func clearUpcoming() { queue.clearUpcoming(); persistQueue() }
    func clearNextInQueue() { queue.clearNextInQueue(); persistQueue() }
    func selectQueueEntry(_ id: UUID) {
        guard queue.entries.contains(where: { $0.id == id }) else { return }
        if id != queue.current?.id { manualSkip() }
        queue.select(id)
        loadCurrent(autoplay: true)
    }
    func refreshLyrics() {
        lyricsTask?.cancel()
        if !lines.isEmpty { lines = [] }
        guard let track = current else { return }
        lyricsTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let parsed = await Task.detached(priority: .userInitiated) {
                LibraryStore.readLyrics(track)
            }.value
            guard !Task.isCancelled, self?.current?.id == track.id else { return }
            self?.lines = parsed
        }
    }
    func removeFromLibrary(_ id: UUID) {
        let wasCurrent = queue.current?.trackID == id
        guard library.deleteTrack(id) else { return }
        if wasCurrent {
            let shouldResume = wantsPlayback
            pause()
            queue.removeTrack(id)
            if queue.current != nil { loadCurrent(autoplay: shouldResume) }
            else {
                player.replaceCurrentItem(with: nil); lines = []; elapsed = 0; duration = 0; pendingSeek = nil
                AppPreferences.defaults.removeObject(forKey: "lastTrack")
                systemSession.nowPlayingInfoCenter.nowPlayingInfo = nil
            }
        } else { queue.removeTrack(id) }
        persistQueue()
    }
    func reconcileLibrary() {
        let missing = Set(queue.entries.map(\.trackID)).filter { library.track($0) == nil }
        let lostCurrent = queue.current.map { library.track($0.trackID) == nil } ?? false
        if lostCurrent { pause(); player.replaceCurrentItem(with: nil) }
        for id in missing { queue.removeTrack(id) }
        if lostCurrent {
            if queue.current != nil { loadCurrent(autoplay: false) }
            else { lines = []; elapsed = 0; duration = 0; pendingSeek = nil; systemSession.nowPlayingInfoCenter.nowPlayingInfo = nil }
        }
        if !missing.isEmpty { persistQueue() }
    }
    func setSleepTimer(minutes: Int?) {
        if let minutes { setSleepTimer(mode: .duration, minutes: Double(minutes)) } else { cancelSleepTimer() }
    }
    func setSleepTimer(mode: SleepMode, minutes: Double = 30) {
        cancelSleepTimer()
        sleepPlan = SleepPlan(mode: mode, minutes: minutes, fadeSeconds: AppPreferences.defaults.double(forKey: "sleepFade"))
        scheduleSleepDeadline()
    }
    func extendSleepTimer(minutes: Double) {
        guard var plan = sleepPlan, let deadline = plan.deadline else { return }
        plan.deadline = deadline.addingTimeInterval(minutes * 60); sleepPlan = plan
        scheduleSleepDeadline()
    }
    func cancelSleepTimer() {
        sleepTask?.cancel(); sleepTask = nil; sleepPlan = nil
        if sleepFiring { fadeTask?.cancel(); player.volume = 1; sleepFiring = false }
    }
    private func scheduleSleepDeadline() {
        sleepTask?.cancel()
        guard let deadline = sleepPlan?.deadline else { return }
        sleepTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            self?.fireSleepTimer()
        }
    }
    private func fireSleepTimer() {
        guard let plan = sleepPlan, !sleepFiring else { return }
        sleepFiring = true; sleepTask?.cancel()
        fade(to: 0, seconds: isPlaying ? plan.fadeSeconds : 0) { [weak self] in
            guard let self else { return }
            self.sleepPlan = nil; self.sleepFiring = false; self.pause(immediate: true)
        }
    }
    private func fade(to volume: Float, seconds: Double, completion: @escaping @MainActor () -> Void) {
        fadeTask?.cancel()
        guard seconds > 0 else { player.volume = volume; completion(); return }
        let start = player.volume
        fadeTask = Task { [weak self] in
            let began = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                let fraction = min(1, (ProcessInfo.processInfo.systemUptime - began) / seconds)
                self?.player.volume = start + (volume - start) * Float(fraction)
                if fraction >= 1 { completion(); return }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }
    @ObservationIgnored private var queueWrite: Task<Void, Never>?

    private func persistAfterSwitch() {
        queueWrite?.cancel()
        let snapshot = queue
        queueWrite = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let data = await Task.detached(priority: .utility) {
                try? JSONEncoder().encode(snapshot)
            }.value
            guard !Task.isCancelled, let self, let data else { return }
            AppPreferences.defaults.set(data, forKey: "playbackQueue")
            AppPreferences.defaults.set(self.elapsed, forKey: "playbackPosition")
        }
        updateRemoteCommandAvailability()
    }

    func persistQueue() {
        guard initialized else { return }
        queueWrite?.cancel()
        if let data = try? JSONEncoder().encode(queue) { AppPreferences.defaults.set(data, forKey: "playbackQueue") }
        AppPreferences.defaults.set(elapsed, forKey: "playbackPosition")
        updateRemoteCommandAvailability()
    }

    @ObservationIgnored private var prefetch: Task<Void, Never>?
    func stopArtworkPrefetch() { prefetch?.cancel(); prefetch = nil }

    private func warmArtwork() {
        stopArtworkPrefetch()
        prefetch = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            guard let self, UIApplication.shared.applicationState == .active,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled,
                  ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
            let next = self.queue.index + 1
            guard !Task.isCancelled, self.queue.entries.indices.contains(next),
                  let name = self.library.track(self.queue.entries[next].trackID)?.artworkFilename else { return }
            for size in [160, 1024] {
                guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
                _ = await ArtworkCache.shared.load(name, pixels: size)
            }
        }
    }

    private func loadCurrent(autoplay: Bool, restoring: Bool = false) {
        guard let track = current else { return }
        fadeTask?.cancel(); player.volume = 1
        let url = track.decodedFilename.map { LibraryPaths.decoded.appending(path: $0) } ?? LibraryPaths.audio.appending(path: track.filename)
        heard = 0
        countedListen = false
        lastSample = nil
        let item = AVPlayerItem(url: url)
        statusObservation?.invalidate()
        player.replaceCurrentItem(with: item)
        elapsed = 0; duration = track.duration; pendingSeek = nil
        if !autoplay { isPlaying = false }
        lastPersistedPosition = 0
        if autoplay { persistAfterSwitch() }
        else if !restoring { persistQueue() }
        refreshLyrics()
        AppPreferences.defaults.set(track.id.uuidString, forKey: "lastTrack")
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item else { return }
                if item.status == .failed {
                    self.pause(); self.errorMessage = "无法播放此文件：\(item.error?.localizedDescription ?? "格式不受支持")"
                }
            }
        }
        updateNowPlaying()
        if autoplay { resume() }
        warmArtwork()
    }
    private func tick() {
        let seconds = player.currentTime().seconds
        if seconds.isFinite, pendingSeek == nil, wantsPlayback, player.timeControlStatus == .playing {
            if let previous = lastSample {
                let delta = seconds - previous
                if delta > 0 && delta <= 2 { heard += delta }
            }
            lastSample = seconds
            if !countedListen, heard >= (duration > 0 ? min(30, duration * 0.5) : 30) {
                countedListen = true
                feedback(.listened)
            }
        } else { lastSample = nil }
        if seconds.isFinite {
            if pendingSeek == nil, seconds != elapsed { elapsed = seconds }
        }
        if let value = player.currentItem?.duration.seconds, value.isFinite, value > 0, duration != value { duration = value }
        if abs(elapsed - lastPersistedPosition) >= 5 { lastPersistedPosition = elapsed
            AppPreferences.defaults.set(elapsed, forKey: "playbackPosition") }
        if ProcessInfo.processInfo.systemUptime - lastSystemSync >= 5 { updateNowPlaying() }
    }
    private func updateNowPlaying() {
        let center = systemSession.nowPlayingInfoCenter
        guard let track = current else {
            cachedNowPlayingTrack = nil; cachedNowPlayingInfo = [:]
            cachedMediaArtwork = nil; cachedArtworkName = nil
            center.nowPlayingInfo = nil
            updateRemoteCommandAvailability()
            return
        }
        if cachedNowPlayingTrack != track {
            cachedNowPlayingTrack = track
            cachedNowPlayingInfo = [MPNowPlayingInfoPropertyExternalContentIdentifier: track.id.uuidString,
                                    MPMediaItemPropertyTitle: track.title,
                                    MPMediaItemPropertyArtist: track.artist,
                                    MPMediaItemPropertyAlbumTitle: track.album,
                                    MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                                    MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0]
            if cachedArtworkName != track.artworkFilename {
                cachedArtworkName = track.artworkFilename
                artworkTask?.cancel()
                cachedMediaArtwork = nil
                if let name = track.artworkFilename {
                    artworkTask = Task { [weak self] in
                        guard let image = await ArtworkCache.shared.load(name, pixels: 640),
                              !Task.isCancelled, let self, self.cachedArtworkName == name,
                              self.current?.artworkFilename == name else { return }
                        self.cachedMediaArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                        self.cachedNowPlayingInfo[MPMediaItemPropertyArtwork] = self.cachedMediaArtwork
                        self.updateNowPlaying()
                    }
                }
            }
            cachedNowPlayingInfo[MPMediaItemPropertyArtwork] = cachedMediaArtwork
        }
        // iOS advances elapsed time using this rate; periodic correction is
        // throttled and never recreates static metadata or the artwork object.
        cachedNowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = duration
        cachedNowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        cachedNowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = wantsPlayback && isPlaying ? player.rate : 0
        cachedNowPlayingInfo[MPNowPlayingInfoPropertyPlaybackQueueIndex] = queue.index
        cachedNowPlayingInfo[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.entries.count
        center.nowPlayingInfo = cachedNowPlayingInfo
        lastSystemSync = ProcessInfo.processInfo.systemUptime
        updateRemoteCommandAvailability()
    }
    private func observeNotifications() {
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self, let item = notification.object as? AVPlayerItem, item === self.player.currentItem else { return }
                if self.duration > 0, self.heard >= self.duration * 0.8 {
                    self.feedback(.finished)
                }
                if self.sleepFiring { self.sleepPlan = nil; self.sleepFiring = false; self.pause(immediate: true) }
                else { self.next(automatic: true) }
            }
        })
        notifications.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    let requestedResume = self.wantsPlayback
                    self.pause(immediate: true)
                    self.resumeAfterInterruption = requestedResume
                } else if type == AVAudioSession.InterruptionType.ended.rawValue {
                    let shouldResume = self.resumeAfterInterruption && AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                    self.resumeAfterInterruption = false
                    if shouldResume { self.resume() }
                }
            }
        })
        notifications.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                Task { @MainActor [weak self] in self?.pause(immediate: true) }
            } else {
                Task { @MainActor [weak self] in self?.synchronizeSystemPlayback() }
            }
        })
        notifications.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recoverMediaServices() }
        })
    }
    private func configureRemoteCommands() {
        guard remoteTargets.isEmpty else { return }
        systemSession.automaticallyPublishesNowPlayingInfo = false
        let commands = systemSession.remoteCommandCenter
        func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> MPRemoteCommandHandlerStatus) {
            let target = command.addTarget { _ in
                // Return the result after dispatching the action, rather than
                // acknowledging a Task that has not selected its track yet.
                if Thread.isMainThread { return MainActor.assumeIsolated { action() } }
                return DispatchQueue.main.sync { MainActor.assumeIsolated { action() } }
            }
            remoteTargets.append((command, target))
        }
        bind(commands.playCommand) { [weak self] in
            guard let self, self.current != nil else { return .noSuchContent }
            self.resume(); return self.wantsPlayback ? .success : .commandFailed
        }
        bind(commands.pauseCommand) { [weak self] in
            guard let self, self.current != nil else { return .noSuchContent }
            self.pause(); return .success
        }
        bind(commands.togglePlayPauseCommand) { [weak self] in
            guard let self, self.current != nil else { return .noSuchContent }
            self.toggle(); return .success
        }
        bind(commands.nextTrackCommand) { [weak self] in
            self?.next() == true ? .success : .noSuchContent
        }
        bind(commands.previousTrackCommand) { [weak self] in
            self?.previous() == true ? .success : .noSuchContent
        }
        let target = commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let action: @MainActor () -> MPRemoteCommandHandlerStatus = {
                guard let self, self.current != nil, position.positionTime.isFinite else { return .noSuchContent }
                self.seek(to: position.positionTime); return .success
            }
            if Thread.isMainThread { return MainActor.assumeIsolated { action() } }
            return DispatchQueue.main.sync { MainActor.assumeIsolated { action() } }
        }
        remoteTargets.append((commands.changePlaybackPositionCommand, target))
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false
        updateRemoteCommandAvailability()
    }
    private func updateRemoteCommandAvailability() {
        let commands = systemSession.remoteCommandCenter
        let loaded = current != nil
        commands.playCommand.isEnabled = loaded
        commands.pauseCommand.isEnabled = loaded
        commands.togglePlayPauseCommand.isEnabled = loaded
        commands.changePlaybackPositionCommand.isEnabled = loaded
        commands.nextTrackCommand.isEnabled = canGoNext
        commands.previousTrackCommand.isEnabled = canGoPrevious
    }
    deinit {
        fadeTask?.cancel(); sleepTask?.cancel(); lyricsTask?.cancel(); artworkTask?.cancel(); queueWrite?.cancel()
        statusObservation?.invalidate(); controlObservation?.invalidate(); rateObservation?.invalidate()
        for (command, target) in remoteTargets { command.removeTarget(target) }
        for observer in notifications { NotificationCenter.default.removeObserver(observer) }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }
}
