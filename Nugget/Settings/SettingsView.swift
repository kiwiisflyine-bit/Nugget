//
//  SettingsView.swift
//  Nugget
//
//  Created on 16/07/2026.
//

import SwiftUI

struct SettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Bindable private var accountState = AccountSheetState.shared

    var body: some View {
        List {
            accountSection

            Section {
                SettingsNavigationRow("Appearance", icon: "paintpalette") {
                    AppearanceSettingsView()
                }
            } header: {
                Text("Appearance")
            }

            Section {
                SettingsNavigationRow("Player", icon: "play.circle") {
                    PlayerSettingsView()
                }
                SettingsNavigationRow("Downloads", icon: "arrow.down.circle") {
                    DownloadSettingsView()
                }
            } header: {
                Text("Playback & Offline")
            }

            Section {
                SettingsNavigationRow("Content", icon: "globe") {
                    ContentSettingsView()
                }
                SettingsNavigationRow("Lyrics", icon: "text.quote") {
                    LyricsSettingsView()
                }
            } header: {
                Text("Content & Lyrics")
            }

            Section {
                SettingsNavigationRow("Integrations", icon: "puzzlepiece.extension") {
                    IntegrationsSettingsView()
                }
            } header: {
                Text("Integrations")
            }

            Section {
                SettingsNavigationRow("About", icon: "info.circle") {
                    AboutSettingsView()
                }
            } header: {
                Text("About")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .loginSheet(state: accountState)
        .task {
            await accountState.restoreSession()
            await accountState.fetchAccountInfo()
            await accountState.fetchPremiumAccountInfo()
        }
    }

    private var accountSection: some View {
        Section {
            // Primary Account (Library & Sync)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    AccountButtonView(
                        isLoggedIn: accountState.isLoggedIn,
                        accountImageUrl: accountState.accountImageUrl,
                        onTap: {}
                    )
                    .scaleEffect(1.3)
                    .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Primary Account")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            if accountState.isLoggedIn {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                    .font(.caption)
                            }
                        }
                        Text(accountState.isLoggedIn ? accountState.accountName : "Guest")
                            .font(.headline)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if accountState.isLoggedIn {
                        Button("Logout", action: accountState.signOut)
                            .buttonStyle(.bordered)
                            .tint(settings.accentColor)
                    } else {
                        Button("Login") { accountState.isLoginSheetPresented = true }
                            .buttonStyle(.borderedProminent)
                            .tint(settings.accentColor)
                    }
                }

                Text("Library, playlists, recommendations, and search.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)

            // Premium Stream Account (256kbps Audio)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    AccountButtonView(
                        isLoggedIn: accountState.isPremiumLoggedIn,
                        accountImageUrl: accountState.premiumAccountImageUrl,
                        onTap: {}
                    )
                    .scaleEffect(1.3)
                    .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Premium Stream Account")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            if accountState.isPremiumLoggedIn {
                                if accountState.hasPremiumSubscription == false {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .foregroundColor(.orange)
                                        .font(.caption)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                        .font(.caption)
                                }
                            } else if accountState.isLoggedIn {
                                Image(systemName: "arrow.triangle.merge")
                                    .foregroundColor(.blue)
                                    .font(.caption)
                            }
                        }
                        Text(premiumAccountStatusText)
                            .font(.headline)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if accountState.isPremiumLoggedIn {
                        Button("Logout", action: accountState.signOutOfPremium)
                            .buttonStyle(.bordered)
                            .tint(settings.accentColor)
                    } else {
                        Button("Login") { accountState.isPremiumLoginSheetPresented = true }
                            .buttonStyle(.borderedProminent)
                            .tint(settings.accentColor)
                    }
                }

                Text(premiumAccountCaptionText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        } header: {
            Text("YouTube Accounts")
        }
    }

    private var premiumAccountStatusText: String {
        if accountState.isPremiumLoggedIn {
            if accountState.hasPremiumSubscription == false {
                return "\(accountState.premiumAccountName) (No Premium)"
            }
            return accountState.premiumAccountName
        }
        return accountState.isLoggedIn ? "Using Primary Account" : "Guest (Not logged in)"
    }

    private var premiumAccountCaptionText: String {
        if accountState.isPremiumLoggedIn && accountState.hasPremiumSubscription == false {
            return "No active YouTube Premium found on this account; playing in standard quality via fallback."
        }
        return "High-quality audio streaming (256kbps AAC) and offline downloads."
    }
}
