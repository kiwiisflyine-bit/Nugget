//
//  SwiftyTubeShared.swift
//  Nugget
//
//  Created on 03/10/2026.
//

import Foundation

private actor StreamAuthTracker {
    static let shared = StreamAuthTracker()
    private var lastSignature: String?
    private var premiumEntitlementByKey: [String: Bool] = [:]
    private var usingPremiumAuth = false

    func shouldClearCache(for signature: String) -> Bool {
        guard lastSignature != signature else { return false }
        let hadPrevious = lastSignature != nil
        lastSignature = signature
        return hadPrevious
    }

    func entitlement(for key: String) -> Bool? {
        guard !key.isEmpty else { return nil }
        return premiumEntitlementByKey[key]
    }

    func setEntitlement(_ hasPremium: Bool, for key: String) {
        guard !key.isEmpty else { return }
        premiumEntitlementByKey[key] = hasPremium
    }

    func clearEntitlement(for key: String? = nil) {
        if let key, !key.isEmpty {
            premiumEntitlementByKey.removeValue(forKey: key)
        } else {
            premiumEntitlementByKey.removeAll()
        }
    }

    func setUsingPremiumAuth(_ value: Bool) {
        usingPremiumAuth = value
    }

    func isUsingPremiumAuth() -> Bool {
        usingPremiumAuth
    }
}

/// Shared InnerTube client for the music service (replaces `InnerTube.shared`).
extension InnerTubeClient {
    static let nuggetShared = InnerTubeClient(config: .music)
    static let tropShared = nuggetShared
    static let streamShared = InnerTubeClient(config: .music)

    private static let premiumProbeVideoIds = ["dQw4w9WgXcQ", "kJQP7kiw5Fk"]

    static func premiumEntitlementKey(for store: CookieStore) async -> String {
        if let sapisid = await store.sapisid(), !sapisid.isEmpty {
            return sapisid
        }
        let cookies = await store.cookies()
        return cookies.isEmpty ? "" : "cookies:\(cookies.count)"
    }

    /// Probes whether the account in `CookieStore.premium` has an active YouTube Music Premium subscription
    /// (by checking if `itag == 141` / 256AAC is returned by `WEB_REMIX`).
    @discardableResult
    static func probePremiumEntitlement(force: Bool = false) async -> Bool? {
        let premiumStore = CookieStore.premium
        guard await premiumStore.isLoggedIn() else {
            await StreamAuthTracker.shared.clearEntitlement()
            return nil
        }
        let key = await premiumEntitlementKey(for: premiumStore)
        if !force, let cached = await StreamAuthTracker.shared.entitlement(for: key) {
            return cached
        }

        let probeClient = InnerTubeClient(config: .music)
        await probeClient.loadState(from: premiumStore)
        await probeClient.syncNuggetLocale()

        let sts = await StreamResolveProviders.nuggetLive.signatureTimestamp?()
        for videoId in premiumProbeVideoIds {
            let poToken = await StreamResolveProviders.nuggetLive.poTokenProvider?(videoId)
            do {
                let response: PlayerResponse = try await probeClient.playerResponse(
                    videoId: videoId,
                    client: .webMusic,
                    options: PlayerRequestOptions(
                        signatureTimestamp: sts,
                        poToken: poToken?.playerRequestPoToken
                    )
                )
                guard response.playabilityStatus?.status == "OK",
                      let adaptive = response.streamingData?.adaptiveFormats,
                      !adaptive.isEmpty else {
                    continue
                }
                let hasPremium = adaptive.contains { $0.itag == 141 }
                await StreamAuthTracker.shared.setEntitlement(hasPremium, for: key)
                SwiftyTubeLog.notice("Premium entitlement probe: hasPremium=\(hasPremium) videoId=\(videoId)")
                return hasPremium
            } catch {
                SwiftyTubeLog.debug("Premium entitlement probe failed for \(videoId): \(error.localizedDescription)")
                continue
            }
        }
        return nil
    }

    static func markCurrentPremiumEntitlement(_ hasPremium: Bool) async {
        let key = await premiumEntitlementKey(for: .premium)
        await StreamAuthTracker.shared.setEntitlement(hasPremium, for: key)
    }

    static func resetPremiumEntitlement() async {
        await StreamAuthTracker.shared.clearEntitlement()
    }

    static func isStreamAuthUsingPremium() async -> Bool {
        await StreamAuthTracker.shared.isUsingPremiumAuth()
    }

    static func hasUsablePremiumAccount() async -> Bool {
        let premiumStore = CookieStore.premium
        guard await premiumStore.isLoggedIn() else { return false }
        let key = await premiumEntitlementKey(for: premiumStore)
        return await StreamAuthTracker.shared.entitlement(for: key) != false
    }

    /// Updates streamShared with active cookies from the Premium Stream Account
    /// (when logged in and not verified non-premium), falling back to the Primary Account.
    static func updateStreamAuth() async {
        let premiumStore = CookieStore.premium
        let primaryStore = CookieStore.primary
        let premiumLoggedIn = await premiumStore.isLoggedIn()
        let premiumKey = premiumLoggedIn ? await premiumEntitlementKey(for: premiumStore) : ""
        let entitlement = premiumLoggedIn ? await StreamAuthTracker.shared.entitlement(for: premiumKey) : nil
        let usePremium = premiumLoggedIn && entitlement != false

        let activeStore = usePremium ? premiumStore : primaryStore
        await StreamAuthTracker.shared.setUsingPremiumAuth(usePremium)
        await streamShared.loadState(from: activeStore)
        await streamShared.syncNuggetLocale()

        let sapisid = await activeStore.sapisid() ?? ""
        let country = SettingsStore.shared.contentCountry
        let signature = "\(usePremium ? "premium" : "primary")|\(sapisid)|\(country)"
        if await StreamAuthTracker.shared.shouldClearCache(for: signature) {
            await StreamCache.shared.clear()
        }
    }
}

extension CookieStore: AuthStateProvider {}

/// Mirrors the old behavior of reading the region from settings per request.
extension InnerTubeClient {
    func syncNuggetLocale() {
        let country = SettingsStore.shared.contentCountry
        updateLocale(YouTubeLocale(gl: country.isEmpty ? "US" : country, hl: "en"))
    }
    func syncTropLocale() {
        syncNuggetLocale()
    }
}

/// Live cipher/PoToken/format-sink wiring for stream resolution.
extension StreamResolveProviders {
    static var nuggetLive: StreamResolveProviders {
        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { videoId in
            try? await PoTokenGenerator.shared.generate(
                videoId: videoId,
                sessionId: PlaybackManager.sessionId
            )
        }
        providers.resolvedFormatHandler = { info in
            _ = try? await DatabaseService.shared.insertOrReplace(FormatEntity(
                id: info.videoId,
                itag: info.itag,
                mimeType: info.mimeType,
                codecs: info.codecs,
                bitrate: info.bitrate,
                sampleRate: 0,
                contentLength: info.contentLength,
                loudnessDb: info.loudnessDb,
                perceptualLoudnessDb: nil,
                playbackUrl: info.playbackUrl
            ))
        }
        return providers
    }
    static var tropLive: StreamResolveProviders {
        nuggetLive
    }
}
