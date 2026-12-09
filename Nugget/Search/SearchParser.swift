//
// SearchParser.swift
// Nugget
//
// Created on 03/07/2026.
//

import Foundation

struct SearchSection: Identifiable {
    let id = UUID()
    var title: String
    var items: [YTItem]
    var continuation: String? = nil
    var categoryParams: String? = nil
}

enum SearchParser {

    static func parseSearchResults(from json: [String: Any]) -> [SearchSection] {
        guard let contents = json["contents"] as? [String: Any] else {
            return []
        }

        let sectionList: [[String: Any]]?

        if let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
           let tabs = tabbed["tabs"] as? [[String: Any]],
           let firstTab = tabs.first,
           let tabRenderer = firstTab["tabRenderer"] as? [String: Any],
           let content = tabRenderer["content"] as? [String: Any],
           let slr = content["sectionListRenderer"] as? [String: Any] {
            sectionList = slr["contents"] as? [[String: Any]]
        } else if let slr = contents["sectionListRenderer"] as? [String: Any] {
            sectionList = slr["contents"] as? [[String: Any]]
        } else {
            sectionList = nil
        }

        guard let list = sectionList else {
            return []
        }

        var allSections: [SearchSection] = []

        for sectionDict in list {
            // MARK: Top result
            if let cardShelf =
                sectionDict["musicCardShelfRenderer"] as? [String: Any]
            {
                let header =
                    cardShelf["header"] as? [String: Any]

                let basicHeader =
                    header?["musicCardShelfHeaderBasicRenderer"]
                        as? [String: Any]

                let title =
                    runsText(basicHeader?["title"]) ?? "Top result"

                var items: [YTItem] = []

                if let top = parseTopResult(from: cardShelf) {
                    items.append(top)
                }

                if let cardContents =
                    cardShelf["contents"] as? [[String: Any]]
                {
                    for itemDict in cardContents {
                        if let renderer =
                            itemDict["musicResponsiveListItemRenderer"]
                                as? [String: Any],
                           let item =
                            YTItem.fromResponsiveListItem(renderer),
                           items.first?.id != item.id
                        {
                            items.append(item)
                        }
                    }
                }

                if !items.isEmpty {
                    allSections.append(
                        SearchSection(
                            title: title,
                            items: items
                        )
                    )
                }
            }

            // MARK: Shelf
            if let shelf =
                sectionDict["musicShelfRenderer"] as? [String: Any]
            {
                let items = (
                    shelf["contents"] as? [[String: Any]] ?? []
                ).compactMap { dict -> YTItem? in
                    guard let renderer =
                        dict["musicResponsiveListItemRenderer"]
                            as? [String: Any]
                    else {
                        return nil
                    }

                    return YTItem.fromResponsiveListItem(renderer)
                }

                guard !items.isEmpty else {
                    continue
                }

                let continuation =
                    extractContinuationToken(from: shelf)

                let categoryParams =
                    extractSearchParams(from: shelf)

                if let title = runsText(shelf["title"]) {
                    allSections.append(
                        SearchSection(
                            title: title,
                            items: items,
                            continuation: continuation,
                            categoryParams: categoryParams
                        )
                    )
                } else {
                    allSections.append(
                        contentsOf: groupItemsByType(items)
                    )
                }
            }

            // MARK: Fallback section
            if let itemSection =
                sectionDict["itemSectionRenderer"] as? [String: Any]
            {
                let items = (
                    itemSection["contents"] as? [[String: Any]] ?? []
                ).compactMap { dict -> YTItem? in
                    guard let renderer =
                        dict["musicResponsiveListItemRenderer"]
                            as? [String: Any]
                    else {
                        return nil
                    }

                    return YTItem.fromResponsiveListItem(renderer)
                }

                if !items.isEmpty {
                    allSections.append(
                        contentsOf: groupItemsByType(items)
                    )
                }
            }
        }

        let sectionOrder = [
            "Top result",
            "Songs",
            "Albums",
            "Artists",
            "Videos",
            "Playlists",
            "Podcasts",
            "Episodes",
            "Profiles"
        ]

        let grouped = Dictionary(
            grouping: allSections,
            by: \.title
        )

        let merged = grouped.map { key, value in
            SearchSection(
                title: key,
                items: value.flatMap(\.items),
                continuation:
                    value.compactMap(\.continuation).first,
                categoryParams:
                    value.compactMap(\.categoryParams).first
            )
        }

        return merged.sorted {
            let lhsRank =
                sectionOrder.firstIndex(of: $0.title) ?? 999
            let rhsRank =
                sectionOrder.firstIndex(of: $1.title) ?? 999
            return lhsRank < rhsRank
        }
    }

    static func parseContinuationItems(
        from json: [String: Any]
    ) -> (items: [YTItem], continuation: String?) {
        var rawItems: [[String: Any]] = []
        var nextContinuation: String?

        if let continuationContents =
            json["continuationContents"] as? [String: Any]
        {
            if let shelf =
                continuationContents["musicShelfContinuation"]
                    as? [String: Any]
            {
                rawItems =
                    shelf["contents"] as? [[String: Any]] ?? []

                nextContinuation =
                    extractContinuationToken(from: shelf)
            } else if
                let sectionList =
                    continuationContents["sectionListContinuation"]
                        as? [String: Any],
                let contents =
                    sectionList["contents"] as? [[String: Any]]
            {
                for entry in contents {
                    if let shelf =
                        entry["musicShelfRenderer"] as? [String: Any]
                    {
                        rawItems.append(
                            contentsOf:
                                shelf["contents"]
                                    as? [[String: Any]] ?? []
                        )

                        nextContinuation =
                            nextContinuation
                            ?? extractContinuationToken(from: shelf)
                    }
                }
            }
        } else if let actions =
            json["onResponseReceivedActions"] as? [[String: Any]]
        {
            for action in actions {
                if let appendAction =
                    action["appendContinuationItemsAction"]
                        as? [String: Any],
                   let continuationItems =
                    appendAction["continuationItems"]
                        as? [[String: Any]]
                {
                    rawItems.append(
                        contentsOf: continuationItems
                    )

                    for item in continuationItems {
                        nextContinuation =
                            nextContinuation
                            ?? extractContinuationTokenFromItem(item)
                    }
                }

                if nextContinuation == nil {
                    nextContinuation =
                        extractContinuationTokenFromItem(action)
                }
            }
        }

        let parsedItems = rawItems.compactMap { dict -> YTItem? in
            guard let renderer =
                dict["musicResponsiveListItemRenderer"]
                    as? [String: Any]
            else {
                return nil
            }

            return YTItem.fromResponsiveListItem(renderer)
        }

        return (parsedItems, nextContinuation)
    }

    // MARK: - Private

    private static func extractContinuationToken(
        from shelf: [String: Any]
    ) -> String? {
        if let continuations =
            shelf["continuations"] as? [[String: Any]],
           let first = continuations.first
        {
            if let next =
                first["nextContinuationData"] as? [String: Any],
               let token = next["continuation"] as? String
            {
                return token
            }

            if let reload =
                first["reloadContinuationData"] as? [String: Any],
               let token = reload["continuation"] as? String
            {
                return token
            }
        }

        if let bottomEndpoint =
            shelf["bottomEndpoint"] as? [String: Any],
           let continuationEndpoint =
            bottomEndpoint["continuationEndpoint"] as? [String: Any],
           let token =
            continuationEndpoint["continuation"] as? String
        {
            return token
        }

        return nil
    }

    private static func extractContinuationTokenFromItem(
        _ item: [String: Any]
    ) -> String? {
        if let renderer =
            item["continuationItemRenderer"] as? [String: Any]
        {
            if let endpoint =
                renderer["continuationEndpoint"] as? [String: Any],
               let command =
                endpoint["continuationCommand"] as? [String: Any],
               let token = command["token"] as? String
            {
                return token
            }

            if let next =
                renderer["nextContinuationData"] as? [String: Any],
               let token = next["continuation"] as? String
            {
                return token
            }
        }

        if let endpoint =
            item["continuationEndpoint"] as? [String: Any],
           let command =
            endpoint["continuationCommand"] as? [String: Any],
           let token = command["token"] as? String
        {
            return token
        }

        return nil
    }

    private static func extractSearchParams(
        from shelf: [String: Any]
    ) -> String? {
        if let bottomEndpoint =
            shelf["bottomEndpoint"] as? [String: Any],
           let searchEndpoint =
            bottomEndpoint["searchEndpoint"] as? [String: Any],
           let params = searchEndpoint["params"] as? String
        {
            return params
        }

        if let moreContent =
            shelf["moreContentButton"] as? [String: Any],
           let moreButton =
            moreContent["buttonRenderer"] as? [String: Any]
        {
            let navigation =
                moreButton["navigationEndpoint"] as? [String: Any]
                ?? moreButton["command"] as? [String: Any]

            if let searchEndpoint =
                navigation?["searchEndpoint"] as? [String: Any],
               let params = searchEndpoint["params"] as? String
            {
                return params
            }
        }

        return nil
    }

    private static func groupItemsByType(
        _ items: [YTItem]
    ) -> [SearchSection] {
        var groups: [String: [YTItem]] = [:]

        for item in items {
            let key: String

            switch item {
            case .song(let song):
                key = song.isMusicVideo ? "Videos" : "Songs"
            case .album:
                key = "Albums"
            case .artist:
                key = "Artists"
            case .playlist:
                key = "Playlists"
            case .podcast:
                key = "Podcasts"
            case .episode:
                key = "Episodes"
            }

            groups[key, default: []].append(item)
        }

        let names = [
            "Songs",
            "Albums",
            "Artists",
            "Videos",
            "Playlists",
            "Podcasts",
            "Episodes"
        ]

        return names.compactMap { name in
            guard let items = groups[name], !items.isEmpty else {
                return nil
            }

            return SearchSection(
                title: name,
                items: items
            )
        }
    }

    private static func parseTopResult(
        from cardShelf: [String: Any]
    ) -> YTItem? {
        let navigation =
            cardShelf["onTap"] as? [String: Any]
            ?? cardShelf["navigationEndpoint"] as? [String: Any]

        let title =
            runsText(cardShelf["title"]) ?? "Unknown"

        let thumbnailUrl =
            InnerTubeJSON.musicThumbnailURL(cardShelf)

        if let watch =
            navigation?["watchEndpoint"] as? [String: Any],
           let videoId = watch["videoId"] as? String
        {
            return .song(
                SongItem(
                    videoId: videoId,
                    title: title,
                    artists: [],
                    album: nil,
                    duration: 0,
                    thumbnailUrl: thumbnailUrl,
                    isExplicit: false,
                    playlistId: watch["playlistId"] as? String
                )
            )
        }

        guard let browse =
            navigation?["browseEndpoint"] as? [String: Any],
              let browseId = browse["browseId"] as? String
        else {
            return nil
        }

        let supportedConfigs =
            browse["browseEndpointContextSupportedConfigs"]
                as? [String: Any]

        let musicConfig =
            supportedConfigs?["browseEndpointContextMusicConfig"]
                as? [String: Any]

        let pageType =
            musicConfig?["pageType"] as? String

        switch pageType {
        case "MUSIC_PAGE_TYPE_ALBUM",
             "MUSIC_PAGE_TYPE_AUDIOBOOK":
            return .album(
                AlbumItem(
                    browseId: browseId,
                    title: title,
                    artists: [],
                    year: nil,
                    thumbnailUrl: thumbnailUrl,
                    playlistId: nil,
                    isExplicit: false
                )
            )

        case "MUSIC_PAGE_TYPE_ARTIST",
             "MUSIC_PAGE_TYPE_USER_CHANNEL":
            return .artist(
                ArtistItem(
                    browseId: browseId,
                    name: title,
                    thumbnailUrl: thumbnailUrl,
                    isSubscribed: false
                )
            )

        case "MUSIC_PAGE_TYPE_PLAYLIST":
            return .playlist(
                PlaylistItem(
                    id: browseId.replacingOccurrences(
                        of: "VL",
                        with: ""
                    ),
                    title: title,
                    author: nil,
                    thumbnailUrl: thumbnailUrl,
                    songCount: nil
                )
            )

        case "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE":
            return .podcast(
                PodcastItem(
                    browseId: browseId,
                    title: title,
                    author: nil,
                    thumbnailUrl: thumbnailUrl
                )
            )

        default:
            if browseId.hasPrefix("VL") {
                return .playlist(
                    PlaylistItem(
                        id: browseId.replacingOccurrences(
                            of: "VL",
                            with: ""
                        ),
                        title: title,
                        author: nil,
                        thumbnailUrl: thumbnailUrl,
                        songCount: nil
                    )
                )
            }

            if browseId.hasPrefix("UC")
                || browseId.hasPrefix("MPCH")
            {
                return .artist(
                    ArtistItem(
                        browseId: browseId,
                        name: title,
                        thumbnailUrl: thumbnailUrl,
                        isSubscribed: false
                    )
                )
            }

            if browseId.hasPrefix("MPREb_") {
                return .album(
                    AlbumItem(
                        browseId: browseId,
                        title: title,
                        artists: [],
                        year: nil,
                        thumbnailUrl: thumbnailUrl,
                        playlistId: nil,
                        isExplicit: false
                    )
                )
            }

            return nil
        }
    }

    private static func runsText(_ value: Any?) -> String? {
        guard let dict = value as? [String: Any],
              let runs = dict["runs"] as? [[String: Any]],
              let first = runs.first
        else {
            return nil
        }

        return first["text"] as? String
    }
}
