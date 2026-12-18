// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

nonisolated enum GuideID: String, CaseIterable, Identifiable, Sendable {
    case losslessAudio = "lossless-audio"
    case replayGain = "replaygain"
    case gapless = "gapless"
    case crossfade = "crossfade"
    case offlineDownloads = "offline-downloads"
    case streamingCache = "streaming-cache"
    case serverConnection = "server-connection"
    case lyricsSync = "lyrics-sync"
    case replay = "replay"
    case pin = "pin"
    case privacy = "privacy"
    case immersiveArtwork = "immersive-artwork"
    case playlistRecommendations = "playlist-recommendations"
    case widgets = "widgets"
    case siriShortcuts = "siri-shortcuts"
    case libraryPreparation = "library-preparation"

    var id: String { rawValue }
}

nonisolated struct GuideDefinition: Identifiable, Hashable, Sendable {
    let id: GuideID

    var title: String { GuideCatalog.text(id, .title) }
    var subtitle: String { GuideCatalog.text(id, .subtitle) }
}

nonisolated enum GuideCatalog {
    static let all = GuideID.allCases.map(GuideDefinition.init)

    static var languageCode: String {
        let code = AppUILanguage.locale.language.languageCode?.identifier ?? "en"
        return code == "ko" ? "ko" : "en"
    }

    fileprivate enum Field { case title, subtitle }

    fileprivate static func text(_ id: GuideID, _ field: Field) -> String {
        let korean = languageCode == "ko"
        switch (id, field) {
        case (.losslessAudio, .title): return korean ? "무손실 오디오에 관하여" : "About Lossless Audio"
        case (.losslessAudio, .subtitle): return korean ? "FLAC·ALAC과 원본 음질 재생" : "FLAC, ALAC, and original-quality playback"
        case (.replayGain, .title): return korean ? "음량 보정에 관하여" : "About Volume Leveling"
        case (.replayGain, .subtitle): return korean ? "ReplayGain과 클리핑 방지" : "ReplayGain and clipping protection"
        case (.gapless, .title): return korean ? "갭리스에 관하여" : "About Gapless Playback"
        case (.gapless, .subtitle): return korean ? "앨범 트랙 사이의 무음 제거" : "Remove silence between album tracks"
        case (.crossfade, .title): return korean ? "크로스페이드에 관하여" : "About Crossfade"
        case (.crossfade, .subtitle): return korean ? "다음 곡으로 자연스럽게 겹치기" : "Blend smoothly into the next track"
        case (.offlineDownloads, .title): return korean ? "오프라인 다운로드에 관하여" : "About Offline Downloads"
        case (.offlineDownloads, .subtitle): return korean ? "다운로드 품질과 저장 공간" : "Download quality and storage"
        case (.streamingCache, .title): return korean ? "스트리밍 캐시에 관하여" : "About Streaming Cache"
        case (.streamingCache, .subtitle): return korean ? "재생한 곡을 다시 빠르게 시작하기" : "Start recently played tracks faster"
        case (.serverConnection, .title): return korean ? "서버 연결 방법" : "Connecting to Your Server"
        case (.serverConnection, .subtitle): return korean ? "OpenSubsonic 서버 주소와 계정" : "OpenSubsonic address and account"
        case (.lyricsSync, .title): return korean ? "가사 동기화에 관하여" : "About Lyrics Sync"
        case (.lyricsSync, .subtitle): return korean ? "LRC·TTML과 단어별 타이밍" : "LRC, TTML, and word timing"
        case (.replay, .title): return korean ? "Replay에 관하여" : "About Replay"
        case (.replay, .subtitle): return korean ? "듣기 기록과 다시 듣기" : "Listening history and revisiting"
        case (.pin, .title): return korean ? "고정에 관하여" : "About Pin"
        case (.pin, .subtitle): return korean ? "자주 듣는 항목을 빠르게 열기" : "Keep frequently used items close"
        case (.privacy, .title): return korean ? "개인정보 보호에 관하여" : "About Privacy"
        case (.privacy, .subtitle): return korean ? "서버 인증 정보와 진단 데이터" : "Server credentials and diagnostics"
        case (.immersiveArtwork, .title): return korean ? "몰입형 아트워크에 관하여" : "About Immersive Artwork"
        case (.immersiveArtwork, .subtitle): return korean ? "지원되는 앨범 표지와 배경 확장 조건" : "When a cover can extend across the player"
        case (.playlistRecommendations, .title): return korean ? "개인화 추천에 관하여" : "About Personalized Recommendations"
        case (.playlistRecommendations, .subtitle): return korean ? "다시 듣기와 Luma 믹스 기준" : "Listen Again and Luma mix rules"
        case (.widgets, .title): return korean ? "Luma 위젯 사용 방법" : "Using Luma Widgets"
        case (.widgets, .subtitle): return korean ? "위젯 추가, 갱신, 데이터 안내" : "Adding widgets, refreshes, and data"
        case (.siriShortcuts, .title): return korean ? "Siri와 단축어 사용 방법" : "Using Siri and Shortcuts"
        case (.siriShortcuts, .subtitle): return korean ? "지원 조건과 설정 방법" : "Requirements and setup"
        case (.libraryPreparation, .title): return korean ? "보관함 준비에 관하여" : "About Library Preparation"
        case (.libraryPreparation, .subtitle): return korean ? "인덱싱과 표지 다운로드" : "Indexing and cover downloads"
        }
    }

    /// The guide shipped with this version of the app, so its text matches the
    /// app and opens without a connection.
    static func document(_ id: GuideID, language: String = languageCode, bundle: Bundle = .main) -> String? {
        guard let folder = bundle.url(forResource: "guides", withExtension: nil) else { return nil }
        return try? String(contentsOf: folder.appendingPathComponent("\(language)/\(id.rawValue).md"), encoding: .utf8)
    }
}
