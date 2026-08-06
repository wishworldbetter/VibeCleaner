import Foundation

public enum Formatting {
    public static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    /// 「多久没动过」。用来判断一个目录还活着没有,粒度粗一点反而好读:
    /// 「3 个月前」比「2026-04-15 14:32」更能让人决定删不删。
    public static func age(since date: Date, now: Date = Date()) -> String {
        let days = Int(now.timeIntervalSince(date) / 86_400)
        switch days {
        case ..<0: return L("刚刚")
        case 0: return L("今天")
        case 1: return L("昨天")
        case 2..<30: return L("\(days) 天前")
        case 30..<365: return L("\(days / 30) 个月前")
        default:
            let years = days / 365
            return years >= 2 ? L("\(years) 年前") : L("1 年多前")
        }
    }
}
