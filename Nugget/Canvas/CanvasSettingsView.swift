//
//  CanvasSettingsView.swift
//  Nugget
//
//
//

import SwiftUI

struct SpotifyIntegrationView: View {
    @Environment(SettingsStore.self) private var settings

    @State private var showWebView = false
    @State private var isBusy = false
    @State private var isSyncing = false
    @State private var lastError: String?
    @State private var profile: SpotifyProfile?
    @State private var hasSession = false

    private var isLoggedIn: Bool { profile != nil || hasSession }

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                if isLoggedIn {
                    HStack(spacing: 14) {
                        CachedAvatarView(url: profile?.avatarURL, size: 56)
                            .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile?.displayName ?? "Spotify Connected").font(.headline)
                            if let profile {
                                Text("@\(profile.userId)").font(.subheadline).foregroundStyle(.secondary)
                                if let product = profile.product, !product.isEmpty {
                                    Text("Spotify \(product.capitalized)").font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Text("Profile unavailable").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Logout", role: .destructive, action: logout)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.red)
                    }
                    .padding(.vertical, 4)

                    if let err = lastError {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                } else {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.xmark")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Not logged in").font(.headline)
                            Text("Connect Spotify for cross-liked songs, playlists & Canvas").font(.caption).foregroundStyle(.secondary)
                            if let err = lastError {
                                Text(err).font(.caption2).foregroundStyle(.red).lineLimit(2)
                            } else if isBusy {
                                Text("Waiting for login…").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isBusy {
                            ProgressView()
                        } else {
                            Button("Login") {
                                lastError = nil
                                isBusy = true
                                showWebView = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Account")
            }

            Section {
                Toggle("Spotify Canvas", isOn: $settings.canvasEnabled)
                    .disabled(!isLoggedIn)
                Toggle("Use cellular data", isOn: $settings.canvasOverCellular)
                    .disabled(!isLoggedIn)
            } header: {
                Text("Canvas")
            } footer: {
                Text("Plays the looping video behind the player artwork when Spotify has one for the track.")
            }

            Section {
                Button {
                    Task { await syncNow() }
                } label: {
                    HStack {
                        Label("Sync Spotify Library Now", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if isSyncing {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(!isLoggedIn || isSyncing)
            } header: {
                Text("Library & Sync")
            } footer: {
                Text("Liking a song also updates Spotify liked songs, and Spotify playlists appear when adding songs to playlists.")
            }
        }
        .navigationTitle("Spotify")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .sheet(isPresented: $showWebView) {
            SpotifyAuthWebView { success in
                isBusy = false
                if success {
                    refreshAccount(syncLibrary: true)
                    lastError = nil
                }
            }
        }
        .onChange(of: showWebView) { _, isPresented in
            if !isPresented {
                isBusy = false
                refreshAccount(syncLibrary: false)
            }
        }
        .onAppear {
            refreshAccount(syncLibrary: false)
        }
    }

    private func refreshAccount(syncLibrary: Bool) {
        profile = SpotifyAccountStore.shared.profile()
        hasSession = SpotifyAccountStore.shared.isLoggedIn
        guard hasSession else { return }
        if profile == nil {
            Task {
                guard let token = await CanvasSpotifyToken.shared.accessToken() else { return }
                let client = await CanvasSpotifyToken.shared.clientToken()
                guard let fresh = await SpotifyCanvas.fetchProfileViaPathfinder(token: token, clientToken: client),
                      let cookie = SpotifyAccountStore.shared.cookie()
                else { return }
                SpotifyAccountStore.shared.store(cookie: cookie, profile: fresh)
                await MainActor.run { profile = fresh }
            }
        }
        if syncLibrary {
            Task { await syncNow() }
        }
    }

    private func syncNow() async {
        guard isLoggedIn, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            try await SpotifyLibraryService.shared.forceFullSync()
            await LikeStore.shared.refresh()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func logout() {
        SpotifyAccountStore.shared.clear()
        profile = nil
        hasSession = false
        lastError = nil
        Task {
            await CanvasSpotifyToken.shared.invalidate()
            await CanvasRepository.shared.clear()
            await SpotifyLibraryStore.shared.clearAll()
            await SpotifyAccountStore.deleteWebCookies()
            await LikeStore.shared.refresh()
        }
    }
}

//typealias CanvasSettingsView = SpotifyIntegrationView
