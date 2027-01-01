import Foundation

struct QuranVerse: Identifiable, Equatable {
    let id: Int
    let arabic: String
    let english: String
    let reference: String

    static let collection: [QuranVerse] = [
        QuranVerse(
            id: 0,
            arabic: "فَإِنَّ مَعَ الْعُسْرِ يُسْرًا",
            english: "For indeed, with hardship comes ease.",
            reference: "Surah Ash-Sharh · 94:5"
        ),
        QuranVerse(
            id: 1,
            arabic: "أَلَا بِذِكْرِ اللَّهِ تَطْمَئِنُّ الْقُلُوبُ",
            english: "Verily, in the remembrance of Allah do hearts find rest.",
            reference: "Surah Ar-Ra'd · 13:28"
        ),
        QuranVerse(
            id: 2,
            arabic: "وَلَسَوْفَ يُعْطِيكَ رَبُّكَ فَتَرْضَىٰ",
            english: "And your Lord is going to give you, and you will be satisfied.",
            reference: "Surah Ad-Duha · 93:5"
        ),
        QuranVerse(
            id: 3,
            arabic: "فَاذْكُرُونِي أَذْكُرْكُمْ وَاشْكُرُوا لِي",
            english: "So remember Me; I will remember you. And be grateful to Me.",
            reference: "Surah Al-Baqarah · 2:152"
        ),
        QuranVerse(
            id: 4,
            arabic: "وَمَن يَتَوَكَّلْ عَلَى اللَّهِ فَهُوَ حَسْبُهُ",
            english: "And whoever relies upon Allah — then He is sufficient for him.",
            reference: "Surah At-Talaq · 65:3"
        ),
        QuranVerse(
            id: 5,
            arabic: "لَا يُكَلِّفُ اللَّهُ نَفْسًا إِلَّا وُسْعَهَا",
            english: "Allah does not burden a soul beyond that it can bear.",
            reference: "Surah Al-Baqarah · 2:286"
        ),
        QuranVerse(
            id: 6,
            arabic: "وَهُوَ مَعَكُمْ أَيْنَ مَا كُنتُمْ",
            english: "And He is with you wherever you are.",
            reference: "Surah Al-Hadid · 57:4"
        ),
        QuranVerse(
            id: 7,
            arabic: "لَا تَقْنَطُوا مِن رَّحْمَةِ اللَّهِ",
            english: "Do not despair of the mercy of Allah.",
            reference: "Surah Az-Zumar · 39:53"
        ),
        QuranVerse(
            id: 8,
            arabic: "لَئِن شَكَرْتُمْ لَأَزِيدَنَّكُمْ",
            english: "If you are grateful, I will surely increase you.",
            reference: "Surah Ibrahim · 14:7"
        ),
        QuranVerse(
            id: 9,
            arabic: "اللَّهُ نُورُ السَّمَاوَاتِ وَالْأَرْضِ",
            english: "Allah is the Light of the heavens and the earth.",
            reference: "Surah An-Nur · 24:35"
        ),
        QuranVerse(
            id: 10,
            arabic: "وَإِذَا سَأَلَكَ عِبَادِي عَنِّي فَإِنِّي قَرِيبٌ",
            english: "And when My servants ask you concerning Me — indeed I am near.",
            reference: "Surah Al-Baqarah · 2:186"
        ),
        QuranVerse(
            id: 11,
            arabic: "حَسْبُنَا اللَّهُ وَنِعْمَ الْوَكِيلُ",
            english: "Sufficient for us is Allah, and He is the best Disposer of affairs.",
            reference: "Surah Ali 'Imran · 3:173"
        )
    ]
}

enum QuranFadeStyle: String, CaseIterable, Identifiable, Codable {
    case whisper
    case ambient
    case clear

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .whisper: return "Whisper"
        case .ambient: return "Balanced"
        case .clear: return "Crisp"
        }
    }

    var primaryOpacity: Double {
        switch self {
        case .whisper: return 0.56
        case .ambient: return 0.78
        case .clear: return 0.94
        }
    }

    var secondaryOpacity: Double {
        switch self {
        case .whisper: return 0.44
        case .ambient: return 0.66
        case .clear: return 0.84
        }
    }
}
