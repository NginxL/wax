import Foundation

@MainActor
extension PlaybackSessionViewModel {
    func restartTransportPollingIfNeeded() {
        transportPollTask?.cancel()
        transportPollTask = nil
        transportPollLoopSerial &+= 1
        guard shouldRunTransportPolling(for: nil) else { return }
        let loopSerial = transportPollLoopSerial
        transportPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let delay = await MainActor.run { self.currentTransportPollDelay() }
                do {
                    try await self.clock.sleep(until: self.clock.now.advanced(by: delay), tolerance: nil)
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                let shouldPoll = await MainActor.run { self.shouldRunTransportPolling(for: nil) }
                guard shouldPoll else { break }
                self.transportPollReadingSerial = loopSerial
                await self.syncTransportFromSpotify()
                if self.transportPollReadingSerial == loopSerial {
                    self.transportPollReadingSerial = nil
                }
            }
        }
    }

    func shouldRunTransportPolling(for state: PlaybackConnectionState? = nil) -> Bool {
        guard canUsePlayer else { return false }
        let state = state ?? connectionState
        return TransportPollScheduling.shouldRunTransportPolling(
            isAppActive: isAppActive,
            playerPushesState: provider.capabilities.contains(.pushesPlayerState),
            readsOtherDeviceInBackground: readsOtherDeviceInBackground,
            deviceID: deviceID,
            localMutationSettleTicksRemaining: localMutationSettleTicksRemaining,
            state: state
        )
    }

    /// Reads in the background may have turned on or off (#980). A loop in the middle of a read
    /// (this may come from its own read) checks again before its next read and stops by itself;
    /// cancelling it would drop a read queued behind that one.
    func backgroundReadsMayHaveChanged() {
        guard transportPollReadingSerial != transportPollLoopSerial else { return }
        restartTransportPollingIfNeeded()
    }

    /// The app is in the background, another device is the one Spotify plays on and something
    /// follows that device from there (#980). A paused device is still read, so a resume on it
    /// is heard; once a read finds no device playing anything, the reads stop.
    private var readsOtherDeviceInBackground: Bool {
        !isAppActive && isRemotePlaybackActive && latestPlayerSnapshot != nil
            && followsOtherDeviceInBackground()
    }

    private var isPlaybackActiveForPolling: Bool {
        switch connectionState {
        case .playing:
            return true
        default:
            return latestPlayerSnapshot?.isPlaying == true
        }
    }

    /// Stable key for transport poll scheduling tests and diagnostics.
    /// Ignores scrubber position and play/pause so SDK ticks do not restart polling.
    func transportPollingKey(for state: PlaybackConnectionState) -> String {
        TransportPollScheduling.transportPollingKey(for: state, resolvedTrackURI: resolvedTransportTrackURI)
    }

    func resolvedTransportTrackURI(_ uri: String?) -> String {
        if let uri, !uri.isEmpty { return uri }
        return stableTransportTrackURI ?? ""
    }

    // Internal so tests can exercise each scheduling branch without waiting for the real interval.
    func currentTransportPollDelay() -> Duration {
        if let rateLimitedUntil = transportRateLimitedUntil, rateLimitedUntil <= clock.now {
            transportRateLimitedUntil = nil
        }
        return TransportPollScheduling.pollDelay(
            for: TransportPollScheduling.PollDelayInputs(
                now: clock.now,
                transportRateLimitedUntil: transportRateLimitedUntil,
                localMutationSettleTicksRemaining: localMutationSettleTicksRemaining,
                hasPendingVolumeMutation: pendingVolumeMutation != nil,
                isAwaitingReadOnlyPlayerStart: pendingPlayTransition != nil
                    && !provider.capabilities.contains(.pushesPlayerState),
                readsOtherDeviceInBackground: readsOtherDeviceInBackground,
                transportTransientErrorCount: transportTransientErrorCount,
                hasLatestPlayerSnapshot: latestPlayerSnapshot != nil,
                isPlaybackActiveForPolling: isPlaybackActiveForPolling,
                connectionState: connectionState
            ))
    }
}
