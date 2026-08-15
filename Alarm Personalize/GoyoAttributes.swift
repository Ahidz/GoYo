import Foundation
import ActivityKit

// 알림창 라이브 액티비티에 전달될 실시간 데이터 모델
struct GoyoAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var modeName: String        // 예: "회의", "공부"
        var emoji: String           // 예: "🤫", "📚"
        var isSilent: Bool          // true/false
        var periodText: String      // 예: "13:30 ~ 16:00"
        var titlePrefix: String     // 예: "쉿!", "집중!"
    }
    
    var appName: String = "고요"
}
