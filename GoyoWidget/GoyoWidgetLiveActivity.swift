import ActivityKit
import WidgetKit
import SwiftUI

struct GoyoWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GoyoAttributes.self) { context in
            // 🌟 아이폰 알림창(알림 센터) & 잠금화면에 표시되는 실시간 카드
            HStack(spacing: 14) {
                Text(context.state.emoji)
                    .font(.system(size: 28))
                    .frame(width: 46, height: 46)
                    .background(Color.white.opacity(0.15))
                    .cornerRadius(12)
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(context.state.titlePrefix)
                            .font(.system(size: 13, weight: .black))
                            .foregroundColor(.white)
                        
                        Text("\(context.state.modeName) 모드")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white.opacity(0.9))
                        
                        Text(context.state.isSilent ? "무음" : "소리")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(context.state.isSilent ? Color.red : Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(4)
                    }
                    
                    if !context.state.periodText.isEmpty {
                        Text("적용 시간: \(context.state.periodText)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                
                Spacer()
                
                Image(systemName: context.state.isSilent ? "bell.slash.fill" : "bell.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(context.state.isSilent ? .red : .green)
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.85))
            .activitySystemActionForegroundColor(Color.white)
            
        } dynamicIsland: { context in
            // Dynamic Island 설정 (생략 시 기본형 적용)
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("\(context.state.emoji) \(context.state.modeName)")
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.periodText)
                        .font(.caption)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.isSilent ? "🔕 시스템 무음 스위치 켜짐" : "🔔 소리 알림 켜짐")
                        .font(.caption2)
                }
            } compactLeading: {
                Text(context.state.emoji)
            } compactTrailing: {
                Image(systemName: context.state.isSilent ? "bell.slash.fill" : "bell.fill")
                    .foregroundColor(context.state.isSilent ? .red : .green)
            } minimal: {
                Text(context.state.emoji)
            }
        }
    }
}
