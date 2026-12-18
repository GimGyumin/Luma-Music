// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Structured reading of a playlist request ("rainy-day 90s Korean ballads, no Drake, 1 hour").
///
/// Mirrors how Apple Music's on-device playlist generation is publicly described: the prompt
/// becomes facets (mood, genre, era, energy, artists, language, length, familiarity) that are
/// then matched against the user's own library. Produced by `PlaylistIntentParser` (always) and
/// refined by Apple Intelligence when it is available. Never leaves the device.
nonisolated struct PlaylistIntent: Sendable, Equatable {
    enum Mood: String, CaseIterable, Sendable {
        case chill, focus, workout, party, sad, happy, romantic, sleep, drive, morning, night, nostalgic, intense
    }

    enum EnergyArc: String, CaseIterable, Sendable {
        /// Picked from the target energy (wave for most requests).
        case automatic
        /// Keep ranking order; only spread artists apart.
        case steady
        case rising
        case falling
        /// Warm-up, peak around two thirds, calm close.
        case wave
    }

    enum Familiarity: String, CaseIterable, Sendable {
        case balanced, familiar, discovery
    }

    enum LanguagePreference: String, CaseIterable, Sendable {
        case any, korean, japanese, english, instrumental
    }

    static let defaultTrackCount = 25
    static let maximumTrackCount = 100
    static let minimumTrackCount = 5
    /// Average track length used to turn a duration request into a count.
    static let averageTrackSeconds: TimeInterval = 225

    var moods: [Mood] = []
    /// Canonical genre keys from `PlaylistGenreLexicon` (or a raw library genre).
    var genres: [String] = []
    var excludedGenres: [String] = []
    var yearRange: ClosedRange<Int>?
    /// 0 (calm) … 1 (intense). `nil` when the request implies no energy.
    var targetEnergy: Double?
    var tempoRange: ClosedRange<Double>?
    var arc: EnergyArc = .automatic
    /// Catalog artist names as stored in the library.
    var includeArtists: [String] = []
    var excludeArtists: [String] = []
    /// Artists named as a reference ("like Radiohead"): boosted, plus their genres.
    var similarArtists: [String] = []
    var onlyIncludedArtists = false
    var language: LanguagePreference = .any
    var familiarity: Familiarity = .balanced
    var excludeExplicit = false
    var targetCount: Int = PlaylistIntent.defaultTrackCount
    var targetDuration: TimeInterval?
    /// Leftover meaningful words matched against title, album, artist and genre.
    var keywords: [String] = []

    /// Mood energies averaged, or the explicit energy.
    var effectiveEnergy: Double? {
        if let targetEnergy { return targetEnergy }
        guard !moods.isEmpty else { return nil }
        return moods.map { PlaylistMoodProfile.profile(for: $0).energy }.reduce(0, +) / Double(moods.count)
    }

    /// Arc after `automatic` is resolved.
    var resolvedArc: EnergyArc {
        if arc != .automatic { return arc }
        if moods.contains(.sleep) { return .falling }
        if moods.contains(.morning) { return .rising }
        if moods.contains(.focus) { return .steady }
        guard let energy = effectiveEnergy else { return .wave }
        if energy >= 0.78 { return .steady }
        if energy <= 0.22 { return .falling }
        return .wave
    }

    /// Follow-up refinement ("more upbeat", "no Drake", "add 10 more") on top of this intent.
    func refined(with followUp: PlaylistIntent, followUpText: String) -> PlaylistIntent {
        var result = self
        let text = PlaylistText.padded(PlaylistText.normalize(followUpText))
        if !followUp.moods.isEmpty { result.moods = followUp.moods }
        if !followUp.genres.isEmpty { result.genres = followUp.genres }
        result.excludedGenres = PlaylistText.unique(result.excludedGenres + followUp.excludedGenres)
        result.genres.removeAll { result.excludedGenres.contains($0) }
        if let years = followUp.yearRange { result.yearRange = years }
        if let tempo = followUp.tempoRange { result.tempoRange = tempo }
        if followUp.arc != .automatic { result.arc = followUp.arc }
        result.includeArtists = PlaylistText.unique(result.includeArtists + followUp.includeArtists)
        result.similarArtists = PlaylistText.unique(result.similarArtists + followUp.similarArtists)
        result.excludeArtists = PlaylistText.unique(result.excludeArtists + followUp.excludeArtists)
        let excluded = Set(result.excludeArtists.map(PlaylistText.artistKey))
        result.includeArtists.removeAll { excluded.contains(PlaylistText.artistKey($0)) }
        result.similarArtists.removeAll { excluded.contains(PlaylistText.artistKey($0)) }
        if followUp.onlyIncludedArtists { result.onlyIncludedArtists = true }
        if followUp.language != .any { result.language = followUp.language }
        if followUp.familiarity != .balanced { result.familiarity = followUp.familiarity }
        if followUp.excludeExplicit { result.excludeExplicit = true }
        result.keywords = PlaylistText.unique(result.keywords + followUp.keywords)

        // Relative energy ("more upbeat", "calmer") moves from the current level.
        let base = result.effectiveEnergy ?? 0.5
        if PlaylistText.matchesAny(text, PlaylistIntentParser.moreEnergyTerms) {
            result.targetEnergy = min(1, base + 0.2)
        } else if PlaylistText.matchesAny(text, PlaylistIntentParser.lessEnergyTerms) {
            result.targetEnergy = max(0, base - 0.2)
        } else if let energy = followUp.targetEnergy {
            result.targetEnergy = energy
        }

        // Explicit counts win; relative words grow or shrink the current length.
        if followUp.targetDuration != nil || followUp.targetCount != PlaylistIntent.defaultTrackCount {
            result.targetCount = followUp.targetCount
            result.targetDuration = followUp.targetDuration
        }
        if let added = PlaylistIntentParser.addedCount(in: text) {
            result.targetCount = min(PlaylistIntent.maximumTrackCount, result.targetCount + added)
            result.targetDuration = nil
        } else if PlaylistText.matchesAny(text, PlaylistIntentParser.longerTerms) {
            result.targetCount = min(PlaylistIntent.maximumTrackCount, result.targetCount + 10)
            result.targetDuration = nil
        } else if PlaylistText.matchesAny(text, PlaylistIntentParser.shorterTerms) {
            result.targetCount = max(PlaylistIntent.minimumTrackCount, result.targetCount - 10)
            result.targetDuration = nil
        }
        return result
    }
}

// MARK: - Text helpers

nonisolated enum PlaylistText {
    /// Lowercased, Latin diacritics folded, punctuation → single spaces. Keeps `&` (R&B) and all
    /// Hangul/Kana/CJK unchanged (diacritic folding would strip Japanese dakuten).
    static func normalize(_ value: String) -> String {
        var output = ""
        output.reserveCapacity(value.count)
        for character in value.lowercased() {
            guard let first = character.unicodeScalars.first else { continue }
            if first.value >= 0xC0, first.value < 0x250,
               let base = String(character).decomposedStringWithCanonicalMapping.unicodeScalars.first {
                output.unicodeScalars.append(base)
                continue
            }
            if character == "&" || character.isLetter || character.isNumber {
                output.append(character)
            } else if character == "'" || character == "’" {
                continue
            } else {
                output.append(" ")
            }
        }
        return output.split(separator: " ").joined(separator: " ")
    }

    static func padded(_ normalized: String) -> String { " " + normalized + " " }

    static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7A3).contains(scalar.value) || (0x1100...0x11FF).contains(scalar.value)
            || (0x3130...0x318F).contains(scalar.value)
    }

    static func isKana(_ scalar: Unicode.Scalar) -> Bool {
        (0x3040...0x30FF).contains(scalar.value) || (0x31F0...0x31FF).contains(scalar.value)
    }

    static func containsHangul(_ value: String) -> Bool { value.unicodeScalars.contains(where: isHangul) }
    static func containsKana(_ value: String) -> Bool { value.unicodeScalars.contains(where: isKana) }

    /// Word match for Latin terms, substring match for Hangul terms (Korean attaches particles).
    static func contains(_ padded: String, term: String) -> Bool {
        guard !term.isEmpty else { return false }
        return containsHangul(term) ? padded.contains(term) : padded.contains(" " + term + " ")
    }

    static func matchesAny(_ padded: String, _ terms: [String]) -> Bool {
        terms.contains { contains(padded, term: $0) }
    }

    /// Removes the first occurrence of `term` so later passes don't match it again.
    static func consume(_ padded: inout String, term: String) -> Bool {
        if containsHangul(term) {
            guard let range = padded.range(of: term) else { return false }
            padded.replaceSubrange(range, with: " ")
            return true
        }
        guard let range = padded.range(of: " " + term + " ") else { return false }
        padded.replaceSubrange(range, with: "  ")
        return true
    }

    /// Identity of an artist across credit variants ("IU", "iu", "IU feat. X").
    static func artistKey(_ name: String) -> String {
        normalize(AtmosAlbumPolicy.primaryArtist(name))
    }

    static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Stable 64-bit FNV-1a; `Hasher` is randomised per launch and would break reproducibility.
    static func stableHash(_ value: String, seed: UInt64 = 0) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325 ^ seed
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    static func firstMatch(_ pattern: String, in text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            let nsRange = match.range(at: index)
            guard nsRange.location != NSNotFound, let swiftRange = Range(nsRange, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }
}

// MARK: - Lexicons

/// Genre families. Aliases match both prompts and the library's genre tags.
nonisolated enum PlaylistGenreLexicon {
    struct Family: Sendable {
        let key: String
        let aliases: [String]
        /// Typical energy, 0…1.
        let energy: Double
    }

    /// Longer, more specific aliases come first so "k-pop" is consumed before "pop".
    static let families: [Family] = [
        Family(key: "k-pop", aliases: ["k pop", "kpop", "korean pop", "케이팝", "k팝", "아이돌"], energy: 0.72),
        Family(key: "j-pop", aliases: ["j pop", "jpop", "j rock", "jrock", "anison", "제이팝", "j팝"], energy: 0.68),
        Family(key: "city pop", aliases: ["city pop", "citypop", "시티팝"], energy: 0.6),
        Family(key: "lo-fi", aliases: ["lo fi", "lofi", "chillhop", "로파이"], energy: 0.25),
        Family(key: "hip hop", aliases: ["hip hop", "hiphop", "rap", "trap", "drill", "힙합", "랩"], energy: 0.68),
        Family(key: "r&b", aliases: ["r&b", "rnb", "r and b", "r n b", "알앤비", "알엔비"], energy: 0.48),
        Family(key: "soul", aliases: ["soul", "neo soul", "motown", "소울"], energy: 0.5),
        Family(key: "jazz", aliases: ["jazz", "bebop", "swing", "재즈"], energy: 0.4),
        Family(key: "blues", aliases: ["blues", "블루스"], energy: 0.45),
        Family(key: "classical", aliases: ["classical", "orchestral", "symphony", "baroque", "opera", "chamber music", "concerto", "클래식", "오케스트라", "교향곡"], energy: 0.25),
        Family(key: "ambient", aliases: ["ambient", "new age", "drone", "meditation", "앰비언트", "뉴에이지", "명상"], energy: 0.12),
        Family(key: "soundtrack", aliases: ["soundtrack", "ost", "score", "film score", "game music", "musical", "사운드트랙", "영화음악", "뮤지컬"], energy: 0.42),
        Family(key: "electronic", aliases: ["electronic", "electronica", "edm", "techno", "house", "trance", "dubstep", "drum and bass", "dnb", "synthwave", "synth pop", "일렉트로닉", "일렉", "전자음악", "하우스", "테크노"], energy: 0.78),
        Family(key: "dance", aliases: ["dance", "disco", "eurodance", "dance pop", "댄스", "디스코"], energy: 0.8),
        Family(key: "metal", aliases: ["metal", "heavy metal", "metalcore", "메탈"], energy: 0.93),
        Family(key: "punk", aliases: ["punk", "pop punk", "emo", "hardcore", "펑크록", "펑크"], energy: 0.88),
        Family(key: "alternative", aliases: ["alternative", "alt rock", "grunge", "shoegaze", "얼터너티브"], energy: 0.62),
        Family(key: "indie", aliases: ["indie", "인디"], energy: 0.5),
        Family(key: "rock", aliases: ["rock", "rock n roll", "rock and roll", "록", "락"], energy: 0.72),
        Family(key: "ballad", aliases: ["ballad", "ballads", "발라드"], energy: 0.25),
        Family(key: "folk", aliases: ["folk", "acoustic", "singer songwriter", "country", "americana", "포크", "어쿠스틱", "컨트리"], energy: 0.32),
        Family(key: "funk", aliases: ["funk", "funky", "groove", "펑키", "그루브"], energy: 0.7),
        Family(key: "reggae", aliases: ["reggae", "dancehall", "ska", "레게"], energy: 0.55),
        Family(key: "latin", aliases: ["latin", "reggaeton", "salsa", "bossa nova", "bossa", "samba", "라틴", "보사노바"], energy: 0.62),
        Family(key: "trot", aliases: ["trot", "트로트"], energy: 0.6),
        Family(key: "gospel", aliases: ["gospel", "worship", "christian", "ccm", "찬양", "가스펠"], energy: 0.45),
        Family(key: "pop", aliases: ["pop", "팝"], energy: 0.62),
    ]

    static let byKey: [String: Family] = Dictionary(uniqueKeysWithValues: families.map { ($0.key, $0) })

    /// Families present in a song's genre tag ("Alternative Rock" → alternative, rock).
    static func families(forGenre genre: String?) -> Set<String> {
        guard let genre, !genre.isEmpty else { return [] }
        let padded = PlaylistText.padded(PlaylistText.normalize(genre))
        var result = Set<String>()
        for family in families where family.aliases.contains(where: { PlaylistText.contains(padded, term: $0) }) {
            result.insert(family.key)
        }
        return result
    }

    /// Canonical key for free text ("Hip-Hop" → "hip hop"), or nil when unknown.
    static func canonical(_ text: String) -> String? {
        let normalized = PlaylistText.normalize(text)
        if byKey[normalized] != nil { return normalized }
        let padded = PlaylistText.padded(normalized)
        return families.first { family in family.aliases.contains { PlaylistText.contains(padded, term: $0) } }?.key
    }

    static func energy(for families: Set<String>) -> Double? {
        let values = families.compactMap { byKey[$0]?.energy }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

nonisolated struct PlaylistMoodProfile: Sendable {
    let mood: PlaylistIntent.Mood
    let terms: [String]
    let energy: Double
    let genres: [String]
    let prefersInstrumental: Bool

    static let all: [PlaylistMoodProfile] = [
        .init(mood: .sleep, terms: ["sleep", "sleeping", "bedtime", "lullaby", "insomnia", "fall asleep", "잠들", "잘 때", "자기 전", "수면", "숙면", "자장가"],
              energy: 0.1, genres: ["ambient", "classical", "lo-fi"], prefersInstrumental: true),
        .init(mood: .focus, terms: ["focus", "study", "studying", "concentration", "coding", "reading", "deep work", "productive", "공부", "집중", "작업", "독서", "코딩"],
              energy: 0.35, genres: ["classical", "ambient", "lo-fi", "soundtrack", "jazz", "electronic"], prefersInstrumental: true),
        .init(mood: .workout, terms: ["workout", "gym", "running", "run", "exercise", "training", "cardio", "lifting", "pump up", "hype", "운동", "헬스", "러닝", "달리기", "조깅", "트레이닝"],
              energy: 0.88, genres: ["electronic", "dance", "hip hop", "rock", "pop", "metal", "k-pop"], prefersInstrumental: false),
        .init(mood: .party, terms: ["party", "dancing", "club", "celebration", "pregame", "파티", "클럽", "춤"],
              energy: 0.82, genres: ["dance", "pop", "electronic", "hip hop", "k-pop", "funk", "latin"], prefersInstrumental: false),
        .init(mood: .intense, terms: ["angry", "rage", "aggressive", "intense", "adrenaline", "강렬", "분노", "격렬"],
              energy: 0.92, genres: ["metal", "punk", "rock", "hip hop", "electronic"], prefersInstrumental: false),
        .init(mood: .sad, terms: ["sad", "melancholy", "melancholic", "heartbreak", "heartbroken", "breakup", "rainy", "rain", "lonely", "gloomy", "tears", "crying", "슬픈", "슬플", "우울", "이별", "비 오는", "비오는", "눈물", "외로", "쓸쓸", "그리움"],
              energy: 0.28, genres: ["ballad", "indie", "folk", "r&b", "soul", "alternative"], prefersInstrumental: false),
        .init(mood: .romantic, terms: ["romantic", "romance", "love songs", "love", "date night", "date", "crush", "wedding", "사랑", "로맨틱", "설렘", "설레", "데이트", "연애"],
              energy: 0.42, genres: ["r&b", "soul", "ballad", "pop", "jazz", "latin"], prefersInstrumental: false),
        .init(mood: .chill, terms: ["chill", "chilled", "relax", "relaxing", "calm", "mellow", "laid back", "easy listening", "cozy", "unwind", "lazy", "잔잔", "편안", "휴식", "힐링", "여유", "차분", "느긋", "포근"],
              energy: 0.3, genres: ["lo-fi", "folk", "jazz", "indie", "soul", "ambient", "r&b"], prefersInstrumental: false),
        .init(mood: .happy, terms: ["happy", "upbeat", "feel good", "cheerful", "sunny", "summer", "bright", "joyful", "fun", "good vibes", "신나", "행복", "기분 좋", "기분좋", "밝은", "상큼", "여름", "경쾌", "즐거"],
              energy: 0.72, genres: ["pop", "funk", "dance", "k-pop", "city pop", "reggae", "indie"], prefersInstrumental: false),
        .init(mood: .drive, terms: ["drive", "driving", "road trip", "roadtrip", "cruising", "commute", "드라이브", "운전", "출퇴근", "여행"],
              energy: 0.65, genres: ["rock", "pop", "electronic", "city pop", "indie", "alternative"], prefersInstrumental: false),
        .init(mood: .morning, terms: ["morning", "sunrise", "wake up", "breakfast", "coffee", "아침", "모닝", "출근길", "커피"],
              energy: 0.5, genres: ["folk", "pop", "indie", "jazz", "soul"], prefersInstrumental: false),
        .init(mood: .night, terms: ["late night", "night", "midnight", "evening", "after hours", "밤", "새벽", "야경", "저녁"],
              energy: 0.38, genres: ["r&b", "jazz", "lo-fi", "electronic", "soul", "city pop"], prefersInstrumental: false),
        .init(mood: .nostalgic, terms: ["nostalgic", "nostalgia", "throwback", "memories", "retro", "old school", "추억", "향수", "그때 그", "레트로", "복고"],
              energy: 0.5, genres: [], prefersInstrumental: false),
    ]

    static func profile(for mood: PlaylistIntent.Mood) -> PlaylistMoodProfile {
        all.first { $0.mood == mood } ?? all[0]
    }
}

// MARK: - Deterministic parser

/// Keyword/heuristic parser used on every request; the only parser when Apple Intelligence is
/// unavailable. English and Korean phrasing.
nonisolated enum PlaylistIntentParser {
    static let negators: Set<String> = ["no", "not", "without", "except", "excluding", "exclude", "minus", "skip", "avoid", "never", "nothing"]
    static let koreanNegators = ["빼고", "제외", "말고", "없이", "빼줘", "빼 줘", "싫"]
    static let similarCues = ["like", "similar to", "sounds like", "in the style of", "inspired by", "vibes of"]
    static let koreanSimilarCues = ["같은", "느낌", "스타일", "비슷한", "풍의"]
    static let onlyCues = ["only", "just", "exclusively", "all"]
    static let byCues = ["by", "from", "of"]

    static let moreEnergyTerms = ["more upbeat", "more energetic", "more energy", "faster", "harder", "louder", "pump it up", "더 신나", "더 빠르", "더 강렬", "에너지 있게"]
    static let lessEnergyTerms = ["calmer", "more chill", "slower", "softer", "less intense", "quieter", "mellower", "더 잔잔", "더 차분", "더 느리", "더 조용", "덜 시끄"]
    static let longerTerms = ["longer", "more songs", "add more", "extend", "더 길게", "곡 더", "더 많이", "늘려"]
    static let shorterTerms = ["shorter", "fewer songs", "less songs", "trim", "더 짧게", "줄여"]

    static let lowEnergyTerms = ["slow", "quiet", "gentle", "soft", "soothing", "peaceful", "느린", "조용", "부드러운", "나른"]
    static let highEnergyTerms = ["fast", "energetic", "high energy", "loud", "banger", "bangers", "pumped", "빠른", "에너지", "강한", "텐션"]
    static let risingTerms = ["build up", "building", "ramp up", "warm up", "crescendo", "gets faster", "점점 신나", "점점 빨라", "갈수록 신나", "점점 고조"]
    static let fallingTerms = ["wind down", "winding down", "cool down", "cooldown", "come down", "점점 잔잔", "점점 차분", "갈수록 잔잔", "마무리"]
    static let familiarTerms = ["favorite", "favorites", "favourite", "favourites", "most played", "top songs", "my best", "loved", "greatest hits", "best of", "go to", "all time", "즐겨", "자주 듣", "좋아하는", "최애", "애창", "베스트", "인생곡"]
    static let discoveryTerms = ["discover", "discovery", "new to me", "havent heard", "never heard", "rarely played", "rarely", "forgotten", "hidden gems", "hidden gem", "deep cuts", "deep cut", "unplayed", "rediscover", "fresh finds", "explore", "안 들은", "안들은", "안 들어본", "안들어본", "숨은", "숨겨진", "발견", "잘 안 듣", "오랜만", "재발견"]
    static let recentTerms = ["new releases", "new release", "latest", "recent", "this year", "newest", "fresh", "최신", "요즘", "최근", "신곡", "올해"]
    static let oldTerms = ["oldies", "golden oldies", "classic hits", "옛날 노래", "옛노래", "옛날"]
    static let cleanTerms = ["clean", "no explicit", "family friendly", "kid friendly", "for kids", "radio friendly", "클린", "어린이", "아이들과", "가족과", "청소년", "욕 없는"]
    static let languageTerms: [(PlaylistIntent.LanguagePreference, [String])] = [
        (.instrumental, ["instrumental", "instrumentals", "no vocals", "no lyrics", "without lyrics", "without vocals", "연주곡", "가사 없는", "가사없는", "보컬 없는", "인스트"]),
        (.korean, ["korean", "k indie", "한국", "국내", "가요", "한국어", "우리말"]),
        (.japanese, ["japanese", "일본", "일본어"]),
        (.english, ["english", "western", "팝송", "영어", "해외", "외국"]),
    ]
    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "for", "of", "to", "in", "on", "with", "my", "me", "i", "im", "some", "any", "please",
        "make", "create", "build", "generate", "give", "playlist", "playlists", "mix", "songs", "song", "tracks", "track",
        "music", "tunes", "that", "this", "is", "are", "be", "by", "from", "like", "about", "while", "when", "into", "up",
        "get", "want", "need", "play", "list", "set", "vibe", "vibes", "mood", "feel", "feeling", "day", "time", "good",
        "best", "great", "kind", "type", "style", "stuff", "something", "more", "less", "very", "really", "just", "only",
        "all", "but", "no", "not", "without", "hour", "hours", "minutes", "minute", "long", "short",
        "노래", "음악", "플레이리스트", "플리", "만들어줘", "만들어", "추천", "추천해줘", "틀어줘", "들려줘", "듣기", "좋은",
        "듣고", "싶어", "싶은", "곡", "곡들", "위한", "때", "할", "하는", "하기", "들을", "듣는", "줘", "좀", "그리고",
    ]

    /// Parses `prompt`. `knownArtists` are the library's artist names; `now` anchors relative eras.
    static func parse(
        _ prompt: String,
        knownArtists: [String] = [],
        now: Date = Date(),
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> PlaylistIntent {
        var intent = PlaylistIntent()
        let lowered = prompt.lowercased()
        let normalized = PlaylistText.normalize(prompt)
        var working = PlaylistText.padded(normalized)
        let currentYear = calendar.component(.year, from: now)

        parseArtists(normalized: normalized, knownArtists: knownArtists, working: &working, intent: &intent)
        parseLength(lowered: lowered, intent: &intent)
        parseEra(lowered: lowered, currentYear: currentYear, working: &working, intent: &intent)
        parseTempo(lowered: lowered, intent: &intent)

        // Phrase-level flags before single-word moods/genres consume their words.
        if consumeAny(&working, discoveryTerms) { intent.familiarity = .discovery }
        else if consumeAny(&working, familiarTerms) { intent.familiarity = .familiar }
        if consumeAny(&working, cleanTerms) { intent.excludeExplicit = true }
        if consumeAny(&working, risingTerms) { intent.arc = .rising }
        else if consumeAny(&working, fallingTerms) { intent.arc = .falling }
        if intent.yearRange == nil {
            if consumeAny(&working, recentTerms) {
                intent.yearRange = (currentYear - 2)...currentYear
            } else if consumeAny(&working, oldTerms) {
                intent.yearRange = 1950...1999
            }
        }

        parseGenres(working: &working, intent: &intent)

        for (preference, terms) in languageTerms where consumeAny(&working, terms) {
            intent.language = preference
            break
        }

        for profile in PlaylistMoodProfile.all where consumeAny(&working, profile.terms) {
            if !intent.moods.contains(profile.mood) { intent.moods.append(profile.mood) }
        }
        if intent.moods.contains(.nostalgic), intent.familiarity == .balanced { intent.familiarity = .familiar }
        if intent.moods.contains(where: { PlaylistMoodProfile.profile(for: $0).prefersInstrumental }),
           intent.language == .any, intent.moods.count == 1, intent.moods[0] == .sleep {
            intent.language = .instrumental
        }

        if consumeAny(&working, highEnergyTerms) { intent.targetEnergy = 0.82 }
        else if consumeAny(&working, lowEnergyTerms) { intent.targetEnergy = 0.25 }

        intent.keywords = keywords(from: working)
        return intent
    }

    static func addedCount(in padded: String) -> Int? {
        if let groups = PlaylistText.firstMatch(#"(?:add|another|plus)\s+(\d{1,2})"#, in: padded),
           let value = groups[1].flatMap(Int.init) { return value }
        if let groups = PlaylistText.firstMatch(#"(\d{1,2})\s*(?:곡|개)\s*(?:더|추가)"#, in: padded),
           let value = groups[1].flatMap(Int.init) { return value }
        return nil
    }

    // MARK: Pieces

    private static func consumeAny(_ working: inout String, _ terms: [String]) -> Bool {
        var matched = false
        for term in terms.sorted(by: { $0.count > $1.count }) where PlaylistText.contains(working, term: term) {
            while PlaylistText.consume(&working, term: term) {}
            matched = true
        }
        return matched
    }

    private static func parseArtists(normalized: String, knownArtists: [String], working: inout String, intent: inout PlaylistIntent) {
        guard !knownArtists.isEmpty, !normalized.isEmpty else { return }
        let padded = PlaylistText.padded(normalized)
        let ambiguous = ambiguousWords
        var seen = Set<String>()
        // Longest names first so "Red Velvet" wins over "Red".
        let names = knownArtists
            .map { ($0, PlaylistText.normalize($0)) }
            .filter { $0.1.count >= 2 && !$0.1.allSatisfy(\.isNumber) }
            .sorted { $0.1.count > $1.1.count }
        for (name, key) in names where seen.insert(key).inserted {
            guard PlaylistText.contains(working, term: key),
                  let location = padded.range(of: PlaylistText.containsHangul(key) ? key : " \(key) ") else { continue }
            let before = padded[..<location.lowerBound].split(separator: " ").suffix(3).map(String.init)
            let after = String(padded[location.upperBound...].prefix(10))
            let beforeText = before.joined(separator: " ")
            let cuedBy = before.last.map { byCues.contains($0) || similarCues.contains($0) } == true
                || similarCues.contains { beforeText.hasSuffix($0) }
            // Single common words ("Love", "Rain") need an explicit "by …"/"like …" cue.
            if !key.contains(" "), ambiguous.contains(key), !cuedBy { continue }

            _ = PlaylistText.consume(&working, term: key)
            if before.contains(where: negators.contains) || koreanNegators.contains(where: after.contains) {
                intent.excludeArtists.append(name)
            } else if similarCues.contains(where: { beforeText.hasSuffix($0) || beforeText == $0 })
                        || koreanSimilarCues.contains(where: after.contains) {
                intent.similarArtists.append(name)
            } else {
                intent.includeArtists.append(name)
                if before.contains(where: onlyCues.contains) || after.hasPrefix("만") || after.hasPrefix(" 노래만")
                    || after.hasPrefix("노래만") || after.hasPrefix(" only") {
                    intent.onlyIncludedArtists = true
                }
            }
        }
    }

    /// Words that are artist names in some libraries but usually mean something else in a prompt.
    private static let ambiguousWords: Set<String> = {
        var words = stopWords
        for profile in PlaylistMoodProfile.all { profile.terms.forEach { words.insert($0) } }
        for family in PlaylistGenreLexicon.families { family.aliases.forEach { words.insert($0) } }
        for term in lowEnergyTerms + highEnergyTerms + recentTerms + cleanTerms { words.insert(term) }
        ["home", "summer", "winter", "spring", "autumn", "fall", "christmas", "today", "tonight", "you", "we", "us", "it",
         "rain", "sun", "moon", "heart", "night", "korea", "japan", "english"].forEach { words.insert($0) }
        return words
    }()

    private static func parseGenres(working: inout String, intent: inout PlaylistIntent) {
        // Exclusions first: "no rock", "락 빼고".
        for family in PlaylistGenreLexicon.families {
            for alias in family.aliases.sorted(by: { $0.count > $1.count }) {
                while PlaylistText.contains(working, term: alias) {
                    let isHangul = PlaylistText.containsHangul(alias)
                    guard let range = working.range(of: isHangul ? alias : " \(alias) ") else { break }
                    let before = working[..<range.lowerBound].split(separator: " ").suffix(2).map(String.init)
                    let after = String(working[range.upperBound...].prefix(8))
                    _ = PlaylistText.consume(&working, term: alias)
                    let negated = before.contains(where: negators.contains) || koreanNegators.contains(where: after.contains)
                    if negated {
                        if !intent.excludedGenres.contains(family.key) { intent.excludedGenres.append(family.key) }
                    } else if !intent.genres.contains(family.key) {
                        intent.genres.append(family.key)
                    }
                }
            }
        }
        intent.genres.removeAll { intent.excludedGenres.contains($0) }
    }

    private static func parseLength(lowered: String, intent: inout PlaylistIntent) {
        if let groups = PlaylistText.firstMatch(#"(\d{1,3})\s*(?:songs?|tracks?|tunes)(?![a-z])|(\d{1,3})\s*(?:곡|개)"#, in: lowered),
           let value = (groups[1] ?? groups[2]).flatMap(Int.init) {
            intent.targetCount = clampCount(value)
            return
        }
        var seconds: TimeInterval?
        if let groups = PlaylistText.firstMatch(#"(\d{1,2}(?:\.\d)?)\s*(?:hours?|hrs?|h(?![a-z])|시간)"#, in: lowered),
           let value = groups[1].flatMap(Double.init) {
            seconds = value * 3600
            if let minutes = PlaylistText.firstMatch(#"(?:hours?|hrs?|시간)\s*(?:and\s*)?(\d{1,2})\s*(?:minutes?|mins?|분)"#, in: lowered),
               let extra = minutes[1].flatMap(Double.init) { seconds! += extra * 60 }
        } else if let groups = PlaylistText.firstMatch(#"(\d{1,3})\s*(?:minutes?|mins?|분)"#, in: lowered),
                  let value = groups[1].flatMap(Double.init) {
            seconds = value * 60
        } else if PlaylistText.firstMatch(#"half an hour|반 ?시간"#, in: lowered) != nil {
            seconds = 1800
        } else if PlaylistText.firstMatch(#"(?:two|2) hours|두 ?시간"#, in: lowered) != nil {
            seconds = 7200
        } else if PlaylistText.firstMatch(#"(?:an|one|1) hour|한 ?시간"#, in: lowered) != nil {
            seconds = 3600
        }
        if let seconds, seconds >= 300 {
            let capped = min(seconds, PlaylistIntent.averageTrackSeconds * Double(PlaylistIntent.maximumTrackCount))
            intent.targetDuration = capped
            intent.targetCount = clampCount(Int((capped / PlaylistIntent.averageTrackSeconds).rounded()))
        }
    }

    private static func parseEra(lowered: String, currentYear: Int, working: inout String, intent: inout PlaylistIntent) {
        let year = #"((?:19|20)\d{2})"#
        func valid(_ value: Int) -> Bool { (1900...(currentYear + 1)).contains(value) }

        if let groups = PlaylistText.firstMatch(year + #"\s*(?:-|–|~|to|through|until|부터|에서)\s*"# + year, in: lowered),
           let start = groups[1].flatMap(Int.init), let end = groups[2].flatMap(Int.init), valid(start), valid(end) {
            intent.yearRange = min(start, end)...max(start, end)
            return
        }
        var decades: [Int] = []
        for pattern in [#"(?<![\d])((?:19|20)?\d0)'?s(?![a-z])"#, #"((?:19|20)?\d0)\s*년대"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)) {
                guard let range = Range(match.range(at: 1), in: lowered), let raw = Int(lowered[range]) else { continue }
                let decade: Int
                if raw >= 1900 { decade = raw } else { decade = raw <= (currentYear % 100) / 10 * 10 ? 2000 + raw : 1900 + raw }
                if valid(decade) { decades.append(decade) }
            }
        }
        if let first = decades.min(), let last = decades.max() {
            intent.yearRange = first...min(last + 9, currentYear)
            return
        }
        if let groups = PlaylistText.firstMatch(#"(?:since|after|from)\s+"# + year + #"|"# + year + #"\s*년?\s*(?:이후|부터)"#, in: lowered),
           let value = (groups[1] ?? groups[2]).flatMap(Int.init), valid(value) {
            intent.yearRange = value...currentYear
            return
        }
        if let groups = PlaylistText.firstMatch(#"(?:before|pre)\s*-?\s*"# + year + #"|"# + year + #"\s*년?\s*(?:이전|전)"#, in: lowered),
           let value = (groups[1] ?? groups[2]).flatMap(Int.init), valid(value) {
            intent.yearRange = 1900...(value - 1)
            return
        }
        if let groups = PlaylistText.firstMatch(#"(?<![\d])"# + year + #"(?:\s*년)?(?![\d']|s\b|\s*년대)"#, in: lowered),
           let value = groups[1].flatMap(Int.init), valid(value) {
            intent.yearRange = value...value
        }
    }

    private static func parseTempo(lowered: String, intent: inout PlaylistIntent) {
        if let groups = PlaylistText.firstMatch(#"(\d{2,3})\s*bpm"#, in: lowered),
           let bpm = groups[1].flatMap(Double.init), (50...220).contains(bpm) {
            intent.tempoRange = (bpm - 8)...(bpm + 8)
            intent.targetEnergy = min(1, max(0, (bpm - 70) / 80))
        }
    }

    private static func keywords(from working: String) -> [String] {
        var seen = Set<String>()
        return working.split(separator: " ").map(String.init).filter { token in
            guard !stopWords.contains(token), !token.allSatisfy(\.isNumber) else { return false }
            let minimum = PlaylistText.containsHangul(token) ? 2 : 3
            return token.count >= minimum && seen.insert(token).inserted
        }.prefix(6).map { $0 }
    }

    private static func clampCount(_ value: Int) -> Int {
        min(PlaylistIntent.maximumTrackCount, max(PlaylistIntent.minimumTrackCount, value))
    }
}
