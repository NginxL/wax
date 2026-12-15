import Foundation

@MainActor
extension PlaybackSessionViewModel {
    @discardableResult
    func beginPlaybackHostLifecycle() -> PlaybackHostGeneration {
        // The old page's reports and answers no longer count for play / pause (#437).
        forgetInAppPlayPauseWaits()
        playbackHostConnectTask?.cancel()
        playbackHostConnectTask = nil
        playbackHostConnectTimeoutTask?.cancel()
        playbackHostConnectTimeoutTask = nil
        playbackHostConnectTimeoutSerial &+= 1
        playbackHostRecoveryTask?.cancel()
        playbackHostRecoveryTask = nil
        playbackHostRecoverySerial &+= 1
        playbackHostAutoResumeTask?.cancel()
        playbackHostAutoResumeTask = nil
        playbackHostAutoResumeSerial &+= 1
        passingErrorRecoveryTask?.cancel()
        passingErrorRecoveryTask = nil
        shuffleSyncTask?.cancel()
        shuffleSyncTask = nil
        repeatSyncTask?.cancel()
        repeatSyncTask = nil
        cancelPlaybackVolumeSend()
        pendingVolumeMutation = nil
        deferredTransportSyncTask?.cancel()
        deferredTransportSyncTask = nil
        transportSyncSchedulerTask?.cancel()
        transportSyncSchedulerTask = nil
        transportSyncSchedulerGeneration = nil
        handOverFollowUpReadTask?.cancel()
        handOverFollowUpReadTask = nil
        transportSyncInFlight = false
        transportSyncGeneration = nil
        transportSyncQueued = false
        resumeTransportSyncWaiters()
        transportSyncDeferredWhileControlCommandInFlight = false
        transportSyncDeferredGeneration = nil
        connectDevicesRefreshTask?.cancel()
        connectDevicesRefreshTask = nil
        connectDevicesRefreshGeneration = nil
        isRefreshingConnectDevices = false
        inflightTransferTask?.cancel()
        inflightTransferTask = nil
        inflightTransferGeneration = nil
        activeInflightTransferSerial = nil
        inflightTransferSerial &+= 1
        clearPendingSkipCommand()
        lastSkipDispatchInstant = nil
        clearPendingPlay()
        inFlightPlayCommandID = nil
        inFlightPlayCommandKey = nil
        lastDispatchedPlayCommandKey = nil
        lastDispatchedPlayCommandInstant = nil
        playbackHostGeneration = playbackHostGeneration.advanced()
        cancelSeekDispatch()
        clearPendingSeek()
        lastSentSeek = nil
        failedSeekOwnershipKey = nil
        seekOwnershipKey = PlaybackSeekOwnershipKey(
            hostGeneration: playbackHostGeneration,
            trackURI: nil,
            trackGeneration: seekOwnershipKey.trackGeneration &+ 1
        )
        return playbackHostGeneration
    }

    @discardableResult
    func invalidatePlaybackHostLifecycle() -> PlaybackHostGeneration {
        beginPlaybackHostLifecycle()
    }

    func ownsPlaybackHostGeneration(_ generation: PlaybackHostGeneration) -> Bool {
        playbackHostGeneration == generation
    }

    func start(recoveryCause: PlaybackHostRecoveryCause = .manualReconnect) {
        guard canUsePlayer else { return }
        switch connectionState {
        case .disconnected, .error, .unavailable:
            break
        case .connecting, .ready, .transferring, .playing, .paused:
            return
        }
        // A press, or the sign-in coming back after a pause (once per pause), always gets through.
        let enforceHardReloadBudget = recoveryCause != .manualReconnect && recoveryCause != .signInResumed
        guard registerHardReloadAttempt(cause: recoveryCause, enforceBudget: enforceHardReloadBudget) else {
            return
        }
        let generation = beginPlaybackHostLifecycle()
        playbackHostReloadAttemptCount += 1
        bumpCounter(&playbackHostReloadAttemptsByCause, key: recoveryCause.rawValue)
        hasTransferredPlaybackToCurrentDevice = false
        setTransportStateKnown(false)
        autoResumeOnNextReady = true
        transferAttemptInstants.removeAll()
        transferRetryCooldownUntil = nil
        if let deviceID {
            supersededSDKDeviceIDs.insert(deviceID)
        }
        reclaimableSDKDeviceID = nil
        setActivePlaybackDeviceID(nil)
        setConnectionState(.connecting)
        deviceID = nil
        connectPlaybackHost(generation: generation)
    }

    /// The lines both services' players write, named after the service they are about. They
    /// said "Spotify playback SDK" for Apple Music's player too (#1191).
    enum PlayerLine {
        static func connecting(_ service: MusicService, generation: PlaybackHostGeneration, timeout: Double) -> String {
            "Starting \(service.playerLogName) connect generation=\(generation.rawValue) timeout=\(timeout)s"
        }

        static func connectSent(_ service: MusicService, generation: PlaybackHostGeneration) -> String {
            "\(service.playerLogName) connect command sent generation=\(generation.rawValue)"
        }

        static func ready(_ service: MusicService, deviceID: String, previous: String?, autoResume: Bool) -> String {
            "\(service.playerLogName) ready deviceID=\(deviceID) previousDeviceID=\(previous ?? "<nil>") autoResumeOnNextReady=\(autoResume)"
        }
    }

    /// Loads and connects a fresh player for `generation` and arms the connect timeout.
    /// Every way into `.connecting` goes through here, so none of them can spin forever:
    /// the timeout is the only thing that ends `.connecting` when the SDK never says ready (#598).
    private func connectPlaybackHost(generation: PlaybackHostGeneration) {
        SpotiglassLog.info(
            .playback,
            PlayerLine.connecting(
                service, generation: generation, timeout: Self.durationSeconds(playbackHostConnectTimeout))
        )
        provider.loadPlayer(generation: generation)
        playbackHostConnectTask = Task { [weak self] in
            guard let self, self.ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
            defer {
                if self.ownsPlaybackHostGeneration(generation) {
                    self.playbackHostConnectTask = nil
                }
            }
            do {
                try await self.provider.connectPlayer(generation: generation)
                guard self.ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
                SpotiglassLog.info(.playback, PlayerLine.connectSent(self.service, generation: generation))
            } catch {
                guard self.ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
                self.cancelPlaybackHostConnectTimeout()
                self.showPlaybackError(
                    error,
                    while: "connecting the player",
                    context: [.public("generation", generation.rawValue)],
                    Self.playbackHostConnectionFailedError(for: error, service: self.service)
                )
            }
        }
        schedulePlaybackHostConnectTimeout(generation: generation)
    }

    func cancelPlaybackHostConnectTimeout() {
        playbackHostConnectTimeoutTask?.cancel()
        playbackHostConnectTimeoutTask = nil
        playbackHostConnectTimeoutSerial &+= 1
    }

    private func schedulePlaybackHostConnectTimeout(generation: PlaybackHostGeneration) {
        cancelPlaybackHostConnectTimeout()
        let serial = playbackHostConnectTimeoutSerial
        let deadline = clock.now.advanced(by: playbackHostConnectTimeout)
        playbackHostConnectTimeoutTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.clock.sleep(until: deadline, tolerance: nil)
            } catch {
                return
            }
            guard self.ownsPlaybackHostGeneration(generation),
                self.playbackHostConnectTimeoutSerial == serial,
                !Task.isCancelled,
                self.connectionState == .connecting
            else { return }

            self.playbackHostConnectTimeoutTask = nil
            self.playbackHostConnectTask?.cancel()
            self.playbackHostConnectTask = nil
            self.showPlaybackError(
                nil,
                while:
                    "connecting the player (timed out after \(Self.durationSeconds(self.playbackHostConnectTimeout))s)",
                context: [.public("generation", generation.rawValue)],
                Self.playbackHostConnectionTimedOutError()
            )
        }
    }

    func disconnect() async {
        let hostGeneration = playbackHostGeneration
        let generation = invalidatePlaybackHostLifecycle()
        autoResumeOnNextReady = false
        setConnectionState(.disconnected)
        deviceID = nil
        supersededSDKDeviceIDs.removeAll()
        reclaimableSDKDeviceID = nil
        setActivePlaybackDeviceID(nil)
        hasTransferredPlaybackToCurrentDevice = false
        activePlaylistID = nil
        sdkNextTracks = []
        sdkPreviousTracks = []
        endSkipPreview()
        shuffleEnabled = false
        lastConfirmedShuffleEnabled = nil
        inFlightShuffleTarget = nil
        queuedShuffleTarget = nil
        shuffleMutationVersion = 0
        repeatMode = .off
        confirmedRepeatMode = .off
        setTransportStateKnown(false)
        latestPlayerSnapshot = nil
        connectDevices = []
        connectDevicesRefreshFailed = false
        lastConnectDevicesRefreshAt = nil
        connectDevicesRefreshTask?.cancel()
        connectDevicesRefreshTask = nil
        trayOutputSymbolName = "headphones"
        clearPendingShuffle()
        clearPendingRepeat()
        repeatWriteInFlight = false
        desiredRepeatMode = nil
        lastRepeatWriteAt = nil
        lastRepeatCommandedMode = nil
        clearPendingPlay()
        inFlightPlayCommandID = nil
        inFlightPlayCommandKey = nil
        transportSyncDeferredWhileControlCommandInFlight = false
        transportSyncDeferredGeneration = nil
        deferredTransportSyncTask?.cancel()
        deferredTransportSyncTask = nil
        transportSyncSchedulerTask?.cancel()
        transportSyncSchedulerTask = nil
        handOverFollowUpReadTask?.cancel()
        handOverFollowUpReadTask = nil
        clearPendingSkipCommand()
        clearPendingSeek()
        cancelSeekDispatch()
        lastSeekSentInstant = nil
        lastSentSeek = nil
        failedSeekOwnershipKey = nil
        transportTransientErrorCount = 0
        transportRateLimitedUntil = nil
        localMutationSettleTicksRemaining = 0
        localCommandExpectsPlaying = nil
        skipLeftItemURI = nil
        transferAttemptInstants.removeAll()
        transferRetryCooldownUntil = nil
        playbackHostHardReloadInstants.removeAll()
        inflightTransferTask = nil
        activeInflightTransferSerial = nil
        forgetInAppPlayPauseWaits()
        clearRefusedPlayPause()
        pageReportedPlayState = nil
        playPauseConfirmedState = nil
        lastSentReadPress = nil
        lastSentInAppPress = nil
        playPauseReadHoldUntil = nil
        guard ownsPlaybackHostGeneration(generation) else { return }
        do {
            try await provider.disconnectPlayer(generation: hostGeneration)
        } catch {
            // Disconnect best-effort; errors are non-fatal.
        }
    }

    /// Retry in the bar. A command that failed (play, next, seek, ...) is sent again, from the
    /// state the bar showed before it failed: moving playback here again, as Retry used to do,
    /// cleared the error but left what you asked for undone (#451). Without one, the failure
    /// was moving playback to this device, and that is retried.
    /// A click while the command is still being sent again does nothing: moving playback here
    /// next to it would race it.
    func retryAfterError(file: String = #fileID, line: Int = #line) async {
        trace.request("retry (\(service))", file: file, line: line)
        // A newer failure that came while it's out has its own Retry, and that one goes.
        guard failedCommandResendsInFlight == 0 || failedCommand != nil else { return }
        guard let failedCommand else {
            await retryPlaybackTransfer()
            return
        }
        self.failedCommand = nil
        if let restoreState = failedCommand.restoreState {
            setConnectionState(restoreState)
        }
        failedCommandResendsInFlight += 1
        defer { failedCommandResendsInFlight -= 1 }
        await failedCommand.resend(self)
    }

    /// Retries Spotify “transfer playback” to this device after API or transport failures that set `action` to `.retryTransfer`.
    /// If no device ID is known, falls back to `start()` (full Web Playback SDK reconnect).
    func retryPlaybackTransfer() async {
        guard canUsePlayer else { return }
        let generation = playbackHostGeneration
        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        guard let deviceID else {
            guard registerHardReloadAttempt(cause: .missingDeviceRetryTransfer, enforceBudget: true) else {
                return
            }
            playbackHostReloadAttemptCount += 1
            bumpCounter(
                &playbackHostReloadAttemptsByCause, key: PlaybackHostRecoveryCause.missingDeviceRetryTransfer.rawValue)
            hasTransferredPlaybackToCurrentDevice = false
            setTransportStateKnown(false)
            autoResumeOnNextReady = true
            transferAttemptInstants.removeAll()
            transferRetryCooldownUntil = nil
            reclaimableSDKDeviceID = nil
            setActivePlaybackDeviceID(nil)
            setConnectionState(.connecting)
            self.deviceID = nil
            connectPlaybackHost(generation: beginPlaybackHostLifecycle())
            return
        }
        hasTransferredPlaybackToCurrentDevice = false
        setTransportStateKnown(false)
        do {
            setConnectionState(.transferring(deviceID: deviceID))
            try await performTransfer(deviceID: deviceID, play: false, origin: .userRetry)
            guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
            setActivePlaybackDeviceID(deviceID)
            hasTransferredPlaybackToCurrentDevice = true
            setConnectionState(.ready(deviceID: deviceID))
            noteLocalPlaybackMutation()
        } catch {
            guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
            showPlaybackError(
                error, while: "retrying the move of playback to this Mac",
                Self.displayError(for: error, service: service))
        }
    }

    func registerHardReloadAttempt(cause: PlaybackHostRecoveryCause, enforceBudget: Bool = true) -> Bool {
        if !enforceBudget {
            return true
        }
        let now = clock.now
        prunePlaybackHostHardReloadWindow(now: now)
        if let last = playbackHostHardReloadInstants.last,
            now < last.advanced(by: playbackHostHardReloadCooldown)
        {
            playbackHostReloadSuppressedCooldownCount += 1
            bumpCounter(&playbackHostReloadSuppressedCooldownByCause, key: cause.rawValue)
            return false
        }
        if playbackHostHardReloadInstants.count >= playbackHostHardReloadWindowMax {
            playbackHostReloadSuppressedBudgetCount += 1
            bumpCounter(&playbackHostReloadSuppressedBudgetByCause, key: cause.rawValue)
            return false
        }
        playbackHostHardReloadInstants.append(now)
        return true
    }

    func bumpCounter(_ counter: inout [String: Int], key: String) {
        counter[key, default: 0] += 1
    }

    private func prunePlaybackHostHardReloadWindow(now: ContinuousClock.Instant) {
        let cutoff = now.advanced(by: .zero - playbackHostHardReloadWindow)
        playbackHostHardReloadInstants.removeAll { $0 < cutoff }
    }

    private func isPlaybackReadyStateForRecovery() -> Bool {
        switch connectionState {
        case .ready, .playing, .paused, .transferring:
            return true
        case .disconnected, .connecting, .unavailable, .error:
            return false
        }
    }

    private func waitForPlaybackReadyAfterRecovery(
        timeout: Duration = .seconds(1),
        generation: PlaybackHostGeneration
    ) async -> Bool {
        let deadline = clock.now.advanced(by: timeout)
        let pollInterval = min(timeout, .milliseconds(25))
        while clock.now < deadline {
            guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return false }
            if isPlaybackReadyStateForRecovery() {
                return true
            }
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return false
            }
        }
        return ownsPlaybackHostGeneration(generation) && isPlaybackReadyStateForRecovery()
    }

    func attemptPlaybackHostRecovery(
        cause: PlaybackHostRecoveryCause,
        generation: PlaybackHostGeneration? = nil
    ) async {
        let generation = generation ?? playbackHostGeneration
        guard ownsPlaybackHostGeneration(generation), !isPlaybackReadyStateForRecovery() else { return }

        playbackHostReuseConnectAttemptCount += 1
        bumpCounter(&playbackHostReuseAttemptsByCause, key: cause.rawValue)
        try? await provider.connectPlayer(generation: generation)
        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        if await waitForPlaybackReadyAfterRecovery(
            timeout: playbackHostRecoveryConnectTimeout,
            generation: generation
        ) {
            guard ownsPlaybackHostGeneration(generation) else { return }
            playbackHostReuseSuccessCount += 1
            return
        }

        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        // Soft reset and reload only exist for an embedded player page; any
        // other player gets the one connect retry above.
        guard provider.capabilities.contains(.reloadablePlayer) else {
            playbackHostRecoveryFailureCount += 1
            bumpCounter(&playbackHostRecoveryFailuresByCause, key: cause.rawValue)
            return
        }
        playbackHostReuseSoftResetAttemptCount += 1
        bumpCounter(&playbackHostReuseAttemptsByCause, key: cause.rawValue)
        try? await provider.disconnectPlayer(generation: generation)
        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        do {
            try await Task.sleep(for: min(playbackHostRecoverySoftResetTimeout, .milliseconds(200)))
        } catch {
            return
        }
        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        try? await provider.connectPlayer(generation: generation)
        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        if await waitForPlaybackReadyAfterRecovery(
            timeout: playbackHostRecoverySoftResetTimeout,
            generation: generation
        ) {
            guard ownsPlaybackHostGeneration(generation) else { return }
            playbackHostReuseSuccessCount += 1
            return
        }

        guard ownsPlaybackHostGeneration(generation), !Task.isCancelled else { return }
        let previousState = connectionState
        let reloadGeneration = generation.advanced()
        start(recoveryCause: cause)
        guard ownsPlaybackHostGeneration(reloadGeneration) else { return }
        if previousState == connectionState {
            playbackHostRecoveryFailureCount += 1
            bumpCounter(&playbackHostRecoveryFailuresByCause, key: cause.rawValue)
        }
    }
}
