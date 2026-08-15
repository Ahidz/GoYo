import SwiftUI
import AppIntents
import MapKit
import CoreLocation
import Combine
import ActivityKit

// MARK: - 1. Live Activity 제어 매니저 (자유 모드 시 즉각 종료 보장)
class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var currentActivity: Activity<GoyoAttributes>?
    
    func updateActivity(mode: CustomMode, periodText: String) {
        // 자유 모드이거나 소리 모드일 때는 즉시 알림창 위젯 완전 종료
        if mode.name == "자유" || !mode.isSilent {
            endActivity()
            return
        }
        
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        
        let state = GoyoAttributes.ContentState(
            modeName: mode.name,
            emoji: mode.emoji,
            isSilent: mode.isSilent,
            periodText: periodText,
            titlePrefix: mode.titlePrefix
        )
        
        if let activity = currentActivity {
            Task {
                await activity.update(using: state)
            }
        } else {
            let attributes = GoyoAttributes()
            do {
                currentActivity = try Activity.request(
                    attributes: attributes,
                    contentState: state,
                    pushType: nil
                )
            } catch {
                print("Live Activity 시작 실패: \(error.localizedDescription)")
            }
        }
    }
    
    func endActivity() {
        Task {
            for activity in Activity<GoyoAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            currentActivity = nil
        }
    }
}

// MARK: - 2. iOS AppIntents
struct SyncCurrentRoutineIntent: AppIntent {
    static var title: LocalizedStringResource = "고요 루틴 자동 동기화"
    static var description = IntentDescription("현재 시간표와 장소를 확인하여 알아서 무음/소리를 적용합니다.")

    func perform() async throws -> some IntentResult {
        let now = Date()
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let slotIndex = (hour * 60 + minute) / 30
        
        let isSilent = (slotIndex >= 18 && slotIndex < 36)
        UserDefaults.standard.set(isSilent, forKey: "isSilentModeActive")
        
        return .result()
    }
}

struct EnableSilentModeIntent: AppIntent {
    static var title: LocalizedStringResource = "고요 무음 모드 켜기"
    static var description = IntentDescription("시스템 무음 스위치를 켭니다.")

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "isSilentModeActive")
        return .result()
    }
}

struct DisableSilentModeIntent: AppIntent {
    static var title: LocalizedStringResource = "고요 소리 모드로 전환"
    static var description = IntentDescription("무음을 해제하고 벨소리/알림 소리를 켭니다.")

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(false, forKey: "isSilentModeActive")
        return .result()
    }
}

// MARK: - 3. UI Shape & Logo View
struct TopRoundedRectangle: Shape {
    var radius: CGFloat = 32
    
    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

struct GoyoLogoView: View {
    var themeColor: Color
    var isDarkMode: Bool
    
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [themeColor, themeColor.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)
                    .shadow(color: themeColor.opacity(0.35), radius: 6, x: 0, y: 3)
                
                Image(systemName: "bell.slash.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
            }
            
            Text("고요")
                .font(.system(size: 19, weight: .black, design: .rounded))
                .foregroundColor(isDarkMode ? .white : .black)
        }
    }
}

// MARK: - 4. Models
struct CustomMode: Identifiable, Hashable {
    let id: UUID
    var name: String
    var emoji: String
    var isSilent: Bool
    var themeColor: Color
    var backgroundColor: Color
    var titlePrefix: String
    
    init(id: UUID = UUID(), name: String, emoji: String, isSilent: Bool, themeColor: Color, backgroundColor: Color, titlePrefix: String = "쉿!") {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.isSilent = isSilent
        self.themeColor = themeColor
        self.backgroundColor = backgroundColor
        self.titlePrefix = titlePrefix
    }
}

struct PlaceItem: Identifiable, Equatable {
    let id = UUID()
    var emoji: String
    var name: String
    var modeName: String
    var isSilent: Bool
    var color: Color
    var latitude: Double
    var longitude: Double
    var radius: Double
}

// MARK: - 5. CoreLocation Manager
class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationManager()
    private let locationManager = CLLocationManager()
    
    @Published var monitoredPlaces: [PlaceItem] = []
    
    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.requestAlwaysAuthorization()
    }
    
    func startMonitoring(place: PlaceItem) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        
        let center = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        let region = CLCircularRegion(center: center, radius: place.radius, identifier: place.id.uuidString)
        region.notifyOnEntry = true
        region.notifyOnExit = true
        
        locationManager.startMonitoring(for: region)
    }
    
    func stopMonitoring(place: PlaceItem) {
        for region in locationManager.monitoredRegions {
            if region.identifier == place.id.uuidString {
                locationManager.stopMonitoring(for: region)
            }
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        DispatchQueue.main.async { [weak self] in
            if let place = self?.monitoredPlaces.first(where: { $0.id.uuidString == region.identifier }) {
                self?.triggerSilentMode(isSilent: place.isSilent)
            }
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        DispatchQueue.main.async { [weak self] in
            if self?.monitoredPlaces.first(where: { $0.id.uuidString == region.identifier }) != nil {
                self?.triggerSilentMode(isSilent: false)
            }
        }
    }
    
    private func triggerSilentMode(isSilent: Bool) {
        Task {
            if isSilent {
                let intent = EnableSilentModeIntent()
                _ = try? await intent.perform()
            } else {
                let intent = DisableSilentModeIntent()
                _ = try? await intent.perform()
            }
        }
    }
}

// MARK: - 6. Main View
struct MainView: View {
    @StateObject private var locationManager = LocationManager.shared
    @AppStorage("isDarkMode") private var isDarkMode: Bool = false
    
    @State private var modes: [CustomMode] = [
        CustomMode(name: "회의", emoji: "🤫", isSilent: true, themeColor: Color(red: 0.90, green: 0.33, blue: 0.25), backgroundColor: Color(red: 0.98, green: 0.89, blue: 0.87), titlePrefix: "쉿!"),
        CustomMode(name: "공부", emoji: "📚", isSilent: true, themeColor: Color(red: 0.35, green: 0.34, blue: 0.93), backgroundColor: Color(red: 0.89, green: 0.89, blue: 0.99), titlePrefix: "집중!"),
        CustomMode(name: "자유", emoji: "🌿", isSilent: false, themeColor: Color(red: 0.13, green: 0.62, blue: 0.46), backgroundColor: Color(red: 0.87, green: 0.95, blue: 0.92), titlePrefix: "편안하게!")
    ]
    
    private var freeMode: CustomMode {
        modes.first(where: { $0.name == "자유" }) ?? CustomMode(name: "자유", emoji: "🌿", isSilent: false, themeColor: Color(red: 0.13, green: 0.62, blue: 0.46), backgroundColor: Color(red: 0.87, green: 0.95, blue: 0.92), titlePrefix: "편안하게!")
    }
    
    @State private var currentMode: CustomMode?
    @State private var selectedPalette: CustomMode?
    
    @State private var gridData: [[CustomMode?]] = Array(
        repeating: Array(repeating: nil, count: 48),
        count: 7
    )
    
    @State private var currentDate = Date()
    let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
    
    @State private var places: [PlaceItem] = [
        PlaceItem(emoji: "🏫", name: "학교 도서관", modeName: "공부 모드", isSilent: true, color: Color(red: 0.35, green: 0.34, blue: 0.93), latitude: 37.5665, longitude: 126.9780, radius: 100),
        PlaceItem(emoji: "🏢", name: "회사", modeName: "회의 모드", isSilent: true, color: Color(red: 0.90, green: 0.33, blue: 0.25), latitude: 37.5172, longitude: 127.0473, radius: 150),
        PlaceItem(emoji: "🏠", name: "집", modeName: "자유 모드", isSilent: false, color: Color(red: 0.13, green: 0.62, blue: 0.46), latitude: 37.5000, longitude: 127.0000, radius: 200)
    ]
    
    @State private var showModeEditSheet = false
    @State private var editingMode: CustomMode? = nil
    
    @State private var showRoutineEditSheet = false
    @State private var showAddPlaceSheet = false
    @State private var showAutomationGuide = false
    
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    
                    let activeMode = currentMode ?? freeMode
                    HeroSection(
                        currentMode: activeMode,
                        modes: modes,
                        currentDateString: currentDateFormatted,
                        nextScheduleInfo: nextScheduleText,
                        isDarkMode: $isDarkMode,
                        onTapHelp: { showAutomationGuide = true },
                        // 🌟 모드 버튼 선택 시: 현재 시간표 슬롯도 함께 업데이트하여 덮어쓰기 방지
                        onSelectMode: { selected in
                            let now = Date()
                            let calendar = Calendar.current
                            let weekday = calendar.component(.weekday, from: now)
                            let dayIndex = (weekday + 5) % 7
                            let hour = calendar.component(.hour, from: now)
                            let minute = calendar.component(.minute, from: now)
                            let currentSlot = (hour * 60 + minute) / 30
                            
                            if currentSlot >= 0 && currentSlot < 48 {
                                if selected.name == "자유" {
                                    gridData[dayIndex][currentSlot] = nil
                                } else {
                                    gridData[dayIndex][currentSlot] = selected
                                }
                            }
                            
                            currentMode = selected
                            triggerSilentMode(isSilent: selected.isSilent)
                            LiveActivityManager.shared.updateActivity(mode: selected, periodText: activePeriodString)
                        },
                        onAddModeClick: {
                            editingMode = nil
                            showModeEditSheet = true
                        },
                        onEditMode: { modeToEdit in
                            editingMode = modeToEdit
                            showModeEditSheet = true
                        },
                        onDeleteMode: { modeToDelete in
                            deleteMode(modeToDelete)
                        },
                        onPullUp: {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                                proxy.scrollTo("editPage", anchor: .top)
                            }
                        }
                    )
                    .containerRelativeFrame(.vertical)
                    .id("heroPage")
                    
                    EditPageSection(
                        modes: modes,
                        selectedPalette: $selectedPalette,
                        gridData: $gridData,
                        places: $places,
                        isDarkMode: isDarkMode,
                        onOpenRoutineEdit: { showRoutineEditSheet = true },
                        onAddPlaceClick: { showAddPlaceSheet = true },
                        onDeletePlace: { placeToDelete in
                            deletePlace(placeToDelete)
                        },
                        onBackToMain: {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                                proxy.scrollTo("heroPage", anchor: .top)
                            }
                        }
                    )
                    .containerRelativeFrame(.vertical, alignment: .top)
                    .id("editPage")
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .ignoresSafeArea(.all)
        }
        .background((isDarkMode ? Color(red: 0.08, green: 0.08, blue: 0.10) : Color(red: 0.95, green: 0.96, blue: 0.96)).ignoresSafeArea())
        .preferredColorScheme(isDarkMode ? .dark : .light)
        .onAppear {
            if selectedPalette == nil { selectedPalette = modes.first }
            seedDefaultRoutineIfNeeded()
            updateCurrentModeFromRoutine(force: true)
            syncMonitoredPlaces()
        }
        .onReceive(timer) { _ in
            currentDate = Date()
            updateCurrentModeFromRoutine()
        }
        .onChange(of: gridData) { _ in
            updateCurrentModeFromRoutine(force: true)
        }
        .onChange(of: places) { newPlaces in
            syncMonitoredPlaces()
        }
        .sheet(isPresented: $showAutomationGuide) {
            AutomationGuideSheet(isDarkMode: isDarkMode)
                .preferredColorScheme(isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: $showModeEditSheet) {
            ModeEditSheet(modeToEdit: editingMode) { savedMode in
                saveMode(savedMode)
            }
            .preferredColorScheme(isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: $showRoutineEditSheet, onDismiss: {
            updateCurrentModeFromRoutine(force: true)
        }) {
            RoutineEditSheet(
                modes: modes,
                selectedPalette: $selectedPalette,
                gridData: $gridData,
                isDarkMode: isDarkMode
            )
            .preferredColorScheme(isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: $showAddPlaceSheet) {
            AddPlaceSheet(modes: modes) { newPlace in
                places.append(newPlace)
            }
            .preferredColorScheme(isDarkMode ? .dark : .light)
        }
    }
    
    private func saveMode(_ mode: CustomMode) {
        if let index = modes.firstIndex(where: { $0.id == mode.id }) {
            modes[index] = mode
            for day in 0..<7 {
                for slot in 0..<48 {
                    if gridData[day][slot]?.id == mode.id {
                        gridData[day][slot] = mode
                    }
                }
            }
            if currentMode?.id == mode.id {
                currentMode = mode
            }
            updateCurrentModeFromRoutine(force: true)
        } else {
            modes.append(mode)
        }
    }
    
    private func deleteMode(_ mode: CustomMode) {
        modes.removeAll(where: { $0.id == mode.id })
        for day in 0..<7 {
            for slot in 0..<48 {
                if gridData[day][slot]?.id == mode.id {
                    gridData[day][slot] = nil
                }
            }
        }
        if currentMode?.id == mode.id {
            currentMode = nil
            updateCurrentModeFromRoutine(force: true)
        }
    }
    
    private func deletePlace(_ place: PlaceItem) {
        locationManager.stopMonitoring(place: place)
        places.removeAll(where: { $0.id == place.id })
    }
    
    private func syncMonitoredPlaces() {
        locationManager.monitoredPlaces = places
        for place in places {
            locationManager.startMonitoring(place: place)
        }
    }
    
    private func updateCurrentModeFromRoutine(force: Bool = false) {
        let now = currentDate
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: now)
        let dayIndex = (weekday + 5) % 7
        
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let slotIndex = (hour * 60 + minute) / 30
        
        var activeMode: CustomMode
        if slotIndex >= 0 && slotIndex < 48 {
            if let scheduledMode = gridData[dayIndex][slotIndex] {
                activeMode = scheduledMode
            } else {
                activeMode = freeMode
            }
        } else {
            activeMode = freeMode
        }
        
        if force || currentMode?.id != activeMode.id || currentMode?.isSilent != activeMode.isSilent || currentMode?.name != activeMode.name {
            currentMode = activeMode
            triggerSilentMode(isSilent: activeMode.isSilent)
            LiveActivityManager.shared.updateActivity(mode: activeMode, periodText: activePeriodString)
        }
    }
    
    private var activePeriodString: String {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: currentDate)
        let dayIndex = (weekday + 5) % 7
        let hour = calendar.component(.hour, from: currentDate)
        let minute = calendar.component(.minute, from: currentDate)
        
        let currentSlot = (hour * 60 + minute) / 30
        guard currentSlot >= 0 && currentSlot < 48 else { return "" }
        
        guard let currentSlotMode = gridData[dayIndex][currentSlot], currentSlotMode.name != "자유" else {
            return ""
        }
        
        var startSlot = currentSlot
        while startSlot > 0 && gridData[dayIndex][startSlot - 1]?.id == currentSlotMode.id {
            startSlot -= 1
        }
        
        var endSlot = currentSlot
        while endSlot < 47 && gridData[dayIndex][endSlot + 1]?.id == currentSlotMode.id {
            endSlot += 1
        }
        
        let startH = startSlot / 2
        let startM = (startSlot % 2) * 30
        let endH = (endSlot + 1) / 2
        let endM = ((endSlot + 1) % 2) * 30
        
        return String(format: "%02d:%02d ~ %02d:%02d", startH, startM, endH, endM)
    }
    
    private func seedDefaultRoutineIfNeeded() {
        var isGridEmpty = true
        for day in 0..<7 {
            for slot in 0..<48 {
                if gridData[day][slot] != nil { isGridEmpty = false; break }
            }
        }
        
        if isGridEmpty {
            let studyMode = modes.first(where: { $0.name == "공부" })
            let meetingMode = modes.first(where: { $0.name == "회의" })
            
            for day in 0..<5 {
                for slot in 18..<24 { gridData[day][slot] = studyMode }
                for slot in 26..<34 { gridData[day][slot] = meetingMode }
            }
        }
    }
    
    private var currentDateFormatted: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일 EEEE"
        return formatter.string(from: currentDate)
    }
    
    private var nextScheduleText: String {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: currentDate)
        let dayIndex = (weekday + 5) % 7
        let hour = calendar.component(.hour, from: currentDate)
        let minute = calendar.component(.minute, from: currentDate)
        
        let nowTimeStr = String(format: "%02d:%02d", hour, minute)
        let currentSlot = (hour * 60 + minute) / 30
        
        guard currentSlot >= 0 && currentSlot < 48 else {
            return "\(nowTimeStr)  |  00:00 · 일과 시작"
        }
        
        let currentSlotMode = gridData[dayIndex][currentSlot]
        
        if currentSlot + 1 < 48 {
            for slot in (currentSlot + 1)..<48 {
                let nextSlotMode = gridData[dayIndex][slot]
                if nextSlotMode?.id != currentSlotMode?.id {
                    let nextHour = slot / 2
                    let nextMin = (slot % 2) * 30
                    let nextTimeStr = String(format: "%02d:%02d", nextHour, nextMin)
                    let modeName = nextSlotMode?.name ?? "자유"
                    return "\(nowTimeStr)  |  \(nextTimeStr) · \(modeName) 시간"
                }
            }
        }
        
        return "\(nowTimeStr)  |  24:00 · 하루 종료"
    }
    
    private func triggerSilentMode(isSilent: Bool) {
        Task {
            if isSilent {
                let intent = EnableSilentModeIntent()
                _ = try? await intent.perform()
            } else {
                let intent = DisableSilentModeIntent()
                _ = try? await intent.perform()
            }
        }
    }
}

// MARK: - 7. Hero Section
struct HeroSection: View {
    let currentMode: CustomMode
    let modes: [CustomMode]
    let currentDateString: String
    let nextScheduleInfo: String
    @Binding var isDarkMode: Bool
    let onTapHelp: () -> Void
    let onSelectMode: (CustomMode) -> Void
    let onAddModeClick: () -> Void
    let onEditMode: (CustomMode) -> Void
    let onDeleteMode: (CustomMode) -> Void
    let onPullUp: () -> Void
    
    @State private var isAuraPulsing = false
    
    private var modeSuffixText: String {
        if currentMode.name == "자유" || !currentMode.isSilent {
            return "시간이에요"
        } else {
            return " 중이에요"
        }
    }
    
    var body: some View {
        ZStack {
            (isDarkMode ? Color(red: 0.10, green: 0.10, blue: 0.12) : currentMode.backgroundColor)
                .animation(.easeInOut(duration: 0.5), value: currentMode)
                .ignoresSafeArea()
            
            Circle()
                .fill(currentMode.themeColor.opacity(isDarkMode ? 0.25 : 0.35))
                .frame(width: 290, height: 280)
                .blur(radius: 65)
                .scaleEffect(isAuraPulsing ? 1.15 : 0.88)
                .offset(y: -20)
                .animation(
                    .easeInOut(duration: 3.5).repeatForever(autoreverses: true),
                    value: isAuraPulsing
                )
                .onAppear { isAuraPulsing = true }
            
            VStack(spacing: 0) {
                Color.clear.frame(height: 54)
                
                HStack(spacing: 8) {
                    GoyoLogoView(themeColor: currentMode.themeColor, isDarkMode: isDarkMode)
                    
                    Spacer()
                    
                    Text(currentDateString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(isDarkMode ? .white.opacity(0.6) : .gray)
                    
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            isDarkMode.toggle()
                        }
                    }) {
                        Image(systemName: isDarkMode ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(isDarkMode ? .yellow : .black.opacity(0.7))
                            .frame(width: 32, height: 32)
                            .background(isDarkMode ? Color.white.opacity(0.12) : Color.white.opacity(0.85))
                            .clipShape(Circle())
                            .shadow(color: Color.black.opacity(0.04), radius: 4, x: 0, y: 2)
                    }
                    
                    Button(action: onTapHelp) {
                        Image(systemName: "questionmark")
                            .font(.system(size: 13, weight: .black))
                            .foregroundColor(isDarkMode ? .white : .black.opacity(0.8))
                            .frame(width: 32, height: 32)
                            .background(isDarkMode ? Color.white.opacity(0.12) : Color.white.opacity(0.85))
                            .clipShape(Circle())
                            .shadow(color: Color.black.opacity(0.04), radius: 4, x: 0, y: 2)
                    }
                }
                .padding(.horizontal, 20)
                
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(modes) { mode in
                            Button(action: { onSelectMode(mode) }) {
                                HStack(spacing: 4) {
                                    Text(mode.emoji)
                                    Text(mode.name)
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(currentMode.id == mode.id ? (isDarkMode ? Color.white.opacity(0.2) : Color.white) : Color.clear)
                                .foregroundColor(currentMode.id == mode.id ? (isDarkMode ? .white : .black) : (isDarkMode ? .white.opacity(0.5) : .gray))
                                .cornerRadius(8)
                            }
                            .contextMenu {
                                Button {
                                    onEditMode(mode)
                                } label: {
                                    Label("모드 편집", systemImage: "pencil")
                                }
                                
                                Button(role: .destructive) {
                                    onDeleteMode(mode)
                                } label: {
                                    Label("모드 삭제", systemImage: "trash")
                                }
                            }
                        }
                        
                        Button(action: onAddModeClick) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                                .padding(8)
                                .background(isDarkMode ? Color.white.opacity(0.15) : Color.white.opacity(0.6))
                                .foregroundColor(isDarkMode ? .white : .black)
                                .clipShape(Circle())
                        }
                    }
                    .padding(4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                
                Spacer()
                
                VStack(spacing: 16) {
                    HStack(spacing: 6) {
                        Text("NOW")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(isDarkMode ? Color.white.opacity(0.15) : currentMode.themeColor.opacity(0.2))
                            .foregroundColor(isDarkMode ? .white : currentMode.themeColor)
                            .cornerRadius(6)

                        Text(currentMode.isSilent ? "🤫 무음 차단 중" : "🔊 소리 모드")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(currentMode.isSilent ? (isDarkMode ? Color.red.opacity(0.8) : Color.black) : Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(6)
                    }
                    
                    Text(currentMode.emoji)
                        .font(.system(size: 76))
                        .shadow(color: currentMode.themeColor.opacity(0.4), radius: 24, x: 0, y: 12)
                    
                    VStack(spacing: 6) {
                        Text(currentMode.titlePrefix)
                            .font(.system(size: 36, weight: .black, design: .rounded))
                            .foregroundColor(isDarkMode ? .white : .black)
                        
                        HStack(spacing: 0) {
                            Text("지금은 ")
                            Text(currentMode.name)
                                .foregroundColor(currentMode.themeColor)
                            Text(modeSuffixText)
                        }
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundColor(isDarkMode ? .white : .black)
                    }
                    
                    Text(currentMode.isSilent ? "벨소리와 알림 소리가 조용하게 차단 중입니다" : "알림 소리를 편하게 받을 수 있는 상태입니다")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(isDarkMode ? .white.opacity(0.65) : .gray)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                
                Spacer()
                
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(currentMode.themeColor)
                    
                    Text(nextScheduleInfo)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(isDarkMode ? .white : .black)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(isDarkMode ? Color(red: 0.18, green: 0.18, blue: 0.20) : Color.white.opacity(0.85))
                        .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 4)
                )
                .padding(.bottom, 20)
                
                VStack(spacing: 8) {
                    Capsule()
                        .fill(isDarkMode ? Color.white.opacity(0.3) : Color.gray.opacity(0.35))
                        .frame(width: 40, height: 5)
                        .padding(.top, 12)
                    
                    HStack(spacing: 8) {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .semibold))
                        Text("지금 상태 수정하기")
                            .font(.system(size: 15, weight: .bold))
                        Image(systemName: "chevron.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(isDarkMode ? .white.opacity(0.5) : .gray)
                    }
                    .foregroundColor(isDarkMode ? .white : .black)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 18)
                    .background(
                        Capsule()
                            .fill(isDarkMode ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                    )
                    
                    Text("↑ 위로 쓸어올려서 이번주 루틴 이동하기")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(isDarkMode ? .white.opacity(0.5) : .gray)
                        .padding(.bottom, 28)
                }
                .frame(maxWidth: .infinity)
                .background(
                    TopRoundedRectangle(radius: 32)
                        .fill(isDarkMode ? Color(red: 0.14, green: 0.14, blue: 0.16) : Color.white)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    onPullUp()
                }
            }
        }
    }
}

// MARK: - 8. Edit Page Section
struct EditPageSection: View {
    let modes: [CustomMode]
    @Binding var selectedPalette: CustomMode?
    @Binding var gridData: [[CustomMode?]]
    @Binding var places: [PlaceItem]
    let isDarkMode: Bool
    let onOpenRoutineEdit: () -> Void
    let onAddPlaceClick: () -> Void
    let onDeletePlace: (PlaceItem) -> Void
    let onBackToMain: () -> Void
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 24) {
                Color.clear.frame(height: 48)
                
                Button(action: onBackToMain) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .bold))
                        Text("메인 화면으로 돌아가기")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(isDarkMode ? .white : .black)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 16)
                    .background(isDarkMode ? Color.white.opacity(0.12) : Color.gray.opacity(0.12))
                    .cornerRadius(20)
                }
                
                WeeklyRoutinePreviewCard(
                    modes: modes,
                    gridData: gridData,
                    isDarkMode: isDarkMode,
                    onTapEdit: onOpenRoutineEdit
                )
                
                LocationSettingsSection(
                    places: $places,
                    isDarkMode: isDarkMode,
                    onAddPlaceClick: onAddPlaceClick,
                    onDeletePlace: onDeletePlace
                )
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isDarkMode ? Color(red: 0.14, green: 0.14, blue: 0.16) : Color.white)
    }
}

// MARK: - 9. 축약형 루틴 프리뷰 카드
struct WeeklyRoutinePreviewCard: View {
    let modes: [CustomMode]
    let gridData: [[CustomMode?]]
    let isDarkMode: Bool
    let onTapEdit: () -> Void
    
    let days = ["월", "화", "수", "목", "금", "토", "일"]
    
    var body: some View {
        VStack(alignment: .center, spacing: 14) {
            HStack {
                Spacer()
                VStack(alignment: .center, spacing: 4) {
                    Text("이번주 루틴")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(isDarkMode ? .white : .black)
                    Text("00:00 - 24:00 전체 시간대의 모드 배치 현황입니다")
                        .font(.system(size: 12))
                        .foregroundColor(isDarkMode ? .white.opacity(0.6) : .gray)
                }
                Spacer()
            }
            
            VStack(spacing: 6) {
                HStack(spacing: 2) {
                    Text("").frame(width: 24)
                    ForEach(0..<7, id: \.self) { dayIdx in
                        Text(days[dayIdx])
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.gray)
                            .frame(maxWidth: .infinity)
                    }
                }
                
                HStack(alignment: .top, spacing: 2) {
                    VStack(spacing: 2) {
                        Text("00h").font(.system(size: 8, design: .monospaced)).foregroundColor(.gray).frame(height: 16)
                        Text("04h").font(.system(size: 8, design: .monospaced)).foregroundColor(.gray).frame(height: 16)
                        Text("08h").font(.system(size: 8, design: .monospaced)).foregroundColor(.gray).frame(height: 16)
                        Text("12h").font(.system(size: 8, design: .monospaced)).foregroundColor(.gray).frame(height: 16)
                        Text("16h").font(.system(size: 8, design: .monospaced)).foregroundColor(.gray).frame(height: 16)
                        Text("20h").font(.system(size: 8, design: .monospaced)).foregroundColor(.gray).frame(height: 16)
                    }
                    .frame(width: 24)
                    
                    HStack(spacing: 2) {
                        ForEach(0..<7, id: \.self) { dayIdx in
                            VStack(spacing: 2) {
                                ForEach(0..<6, id: \.self) { blockIdx in
                                    let startSlot = blockIdx * 8
                                    let activeCountColor = dominantColor(day: dayIdx, startSlot: startSlot)
                                    
                                    Rectangle()
                                        .fill(activeCountColor ?? (isDarkMode ? Color.white.opacity(0.08) : Color.gray.opacity(0.12)))
                                        .frame(height: 16)
                                        .cornerRadius(3)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(12)
            .background(isDarkMode ? Color(red: 0.10, green: 0.10, blue: 0.12) : Color(red: 0.97, green: 0.98, blue: 0.98))
            .cornerRadius(16)
            
            Button(action: onTapEdit) {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .bold))
                    Text("24시간 루틴 상세 편집하기")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundColor(isDarkMode ? .white : .black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isDarkMode ? Color.white.opacity(0.1) : Color.black.opacity(0.05))
                .cornerRadius(12)
            }
        }
        .padding(16)
        .background(isDarkMode ? Color(red: 0.18, green: 0.18, blue: 0.20) : Color.white)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(isDarkMode ? Color.white.opacity(0.08) : Color.gray.opacity(0.12), lineWidth: 1)
        )
        .onTapGesture {
            onTapEdit()
        }
    }
    
    private func dominantColor(day: Int, startSlot: Int) -> Color? {
        var counts: [UUID: (color: Color, count: Int)] = [:]
        
        for slot in startSlot..<(startSlot + 8) {
            if slot < 48, let mode = gridData[day][slot] {
                let current = counts[mode.id]?.count ?? 0
                counts[mode.id] = (mode.themeColor, current + 1)
            }
        }
        
        return counts.values.max(by: { $0.count < $1.count })?.color
    }
}

// MARK: - 10. 24시간 풀편집 모달 시트
struct RoutineEditSheet: View {
    @Environment(\.dismiss) var dismiss
    let modes: [CustomMode]
    @Binding var selectedPalette: CustomMode?
    @Binding var gridData: [[CustomMode?]]
    let isDarkMode: Bool
    
    let startHour = 0
    let endHour = 24
    let days = ["월", "화", "수", "목", "금", "토", "일"]
    
    var totalSlots: Int { 48 }

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 14) {
                Text("30분 단위로 드래그해서 0시~24시 루틴을 칠해보세요")
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
                    .padding(.horizontal, 16)
                
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(modes) { mode in
                            PaletteChip(
                                title: mode.name,
                                color: mode.themeColor,
                                isSelected: selectedPalette?.id == mode.id,
                                isDarkMode: isDarkMode
                            ) { selectedPalette = mode }
                        }
                        PaletteChip(
                            title: "지우기",
                            color: Color.gray.opacity(0.4),
                            isSelected: selectedPalette == nil,
                            isDarkMode: isDarkMode
                        ) { selectedPalette = nil }
                    }
                    .padding(.horizontal, 16)
                }
                
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                        HStack(spacing: 2) {
                            Text("").frame(width: 38)
                            ForEach(0..<7, id: \.self) { dayIdx in
                                Text(days[dayIdx])
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(dayIdx == 2 ? (isDarkMode ? .white : .black) : .gray)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        
                        GeometryReader { geo in
                            HStack(alignment: .top, spacing: 2) {
                                VStack(spacing: 2) {
                                    ForEach(0..<totalSlots, id: \.self) { slotIdx in
                                        let isHourMark = slotIdx % 2 == 0
                                        let hour = slotIdx / 2
                                        Text(isHourMark ? String(format: "%02d:00", hour) : "")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundColor(.gray)
                                            .frame(width: 38, height: 16, alignment: .trailing)
                                    }
                                }
                                
                                HStack(spacing: 2) {
                                    ForEach(0..<7, id: \.self) { dayIdx in
                                        VStack(spacing: 2) {
                                            ForEach(0..<totalSlots, id: \.self) { slotIdx in
                                                let currentCellMode = gridData[dayIdx][slotIdx]
                                                Rectangle()
                                                    .fill(currentCellMode?.themeColor ?? (isDarkMode ? Color.white.opacity(0.08) : Color.gray.opacity(0.12)))
                                                    .frame(height: 16)
                                                    .cornerRadius(2)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                        .onChanged { value in
                                            updateCellAt(location: value.location, containerSize: geo.size)
                                        }
                                )
                            }
                        }
                        .frame(height: CGFloat(totalSlots) * 18)
                    }
                    .padding(12)
                }
            }
            .padding(.top, 8)
            .navigationTitle("24시간 루틴 편집")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(
                trailing: Button("완료") { dismiss() }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(isDarkMode ? .white : .black)
            )
        }
    }
    
    private func updateCellAt(location: CGPoint, containerSize: CGSize) {
        let gridWidth = containerSize.width - 40
        guard gridWidth > 0 else { return }
        let cellWidth = gridWidth / 7.0
        let cellHeight: CGFloat = 18.0
        let dayIndex = Int(location.x / cellWidth)
        let slotIndex = Int(location.y / cellHeight)
        
        if dayIndex >= 0 && dayIndex < 7 && slotIndex >= 0 && slotIndex < totalSlots {
            if gridData[dayIndex][slotIndex]?.id != selectedPalette?.id {
                gridData[dayIndex][slotIndex] = selectedPalette
            }
        }
    }
}

struct PaletteChip: View {
    let title: String
    let color: Color
    let isSelected: Bool
    let isDarkMode: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isDarkMode ? Color(red: 0.20, green: 0.20, blue: 0.22) : Color(red: 0.96, green: 0.97, blue: 0.97))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? (isDarkMode ? Color.white : Color.black) : Color.gray.opacity(0.2), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .foregroundColor(isDarkMode ? .white : .black)
    }
}

// MARK: - 11. Mode Edit Sheet
struct ModeEditSheet: View {
    @Environment(\.dismiss) var dismiss
    var modeToEdit: CustomMode?
    
    @State private var name: String = ""
    @State private var emoji: String = "⚡️"
    @State private var titlePrefix: String = "쉿!"
    @State private var isSilent: Bool = true
    @State private var selectedColor: Color = .purple
    
    let onSave: (CustomMode) -> Void
    
    init(modeToEdit: CustomMode? = nil, onSave: @escaping (CustomMode) -> Void) {
        self.modeToEdit = modeToEdit
        self.onSave = onSave
        
        _name = State(initialValue: modeToEdit?.name ?? "")
        _emoji = State(initialValue: modeToEdit?.emoji ?? "⚡️")
        _titlePrefix = State(initialValue: modeToEdit?.titlePrefix ?? "쉿!")
        _isSilent = State(initialValue: modeToEdit?.isSilent ?? true)
        _selectedColor = State(initialValue: modeToEdit?.themeColor ?? .purple)
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("모드 정보")) {
                    TextField("모드 이름 (예: 운동, 독서, 회의)", text: $name)
                    TextField("이모지 (예: 🤫, 📚, 🏃)", text: $emoji)
                    TextField("중앙 글자 (예: 쉿!, 편안하게!, 집중!, 열공!)", text: $titlePrefix)
                }
                Section(header: Text("소리 설정")) {
                    Toggle("이 시간에 무음 모드 적용하기", isOn: $isSilent)
                }
                Section(header: Text("테마 색상")) {
                    ColorPicker("테마 색상 선택", selection: $selectedColor)
                }
            }
            .navigationTitle(modeToEdit == nil ? "새 모드 추가" : "모드 편집")
            .navigationBarItems(
                leading: Button("취소") { dismiss() },
                trailing: Button("저장") {
                    if !name.isEmpty {
                        let newMode = CustomMode(
                            id: modeToEdit?.id ?? UUID(),
                            name: name,
                            emoji: emoji.isEmpty ? "⚡️" : emoji,
                            isSilent: isSilent,
                            themeColor: selectedColor,
                            backgroundColor: selectedColor.opacity(0.15),
                            titlePrefix: titlePrefix.isEmpty ? "쉿!" : titlePrefix
                        )
                        onSave(newMode)
                        dismiss()
                    }
                }
            )
        }
    }
}

// MARK: - 12. Location Settings Section
struct LocationSettingsSection: View {
    @Binding var places: [PlaceItem]
    let isDarkMode: Bool
    let onAddPlaceClick: () -> Void
    let onDeletePlace: (PlaceItem) -> Void
    
    var body: some View {
        VStack(alignment: .center, spacing: 14) {
            HStack {
                Spacer()
                VStack(alignment: .center, spacing: 4) {
                    Text("공간별 설정")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(isDarkMode ? .white : .black)
                    Text("이 장소에 도착하면 자동으로 모드가 바뀌어요")
                        .font(.system(size: 12))
                        .foregroundColor(isDarkMode ? .white.opacity(0.6) : .gray)
                }
                Spacer()
            }
            
            VStack(spacing: 8) {
                ForEach(places) { place in
                    LocationRow(place: place, isDarkMode: isDarkMode, onDelete: {
                        onDeletePlace(place)
                    })
                }
            }
            
            Button(action: onAddPlaceClick) {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                    Text("새 공간 추가하기")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundColor(isDarkMode ? .white : .black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isDarkMode ? Color.white.opacity(0.1) : Color.black.opacity(0.05))
                .cornerRadius(12)
            }
        }
        .padding(16)
        .background(isDarkMode ? Color(red: 0.18, green: 0.18, blue: 0.20) : Color.white)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(isDarkMode ? Color.white.opacity(0.08) : Color.gray.opacity(0.12), lineWidth: 1)
        )
    }
}

struct LocationRow: View {
    let place: PlaceItem
    let isDarkMode: Bool
    let onDelete: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            Text(place.emoji)
                .font(.system(size: 18))
                .frame(width: 38, height: 38)
                .background(place.color.opacity(0.15))
                .cornerRadius(10)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isDarkMode ? .white : .black)
                Text("● \(place.modeName) (반경 \(Int(place.radius))m)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(place.color)
            }
            
            Spacer()
        }
        .padding(14)
        .background(isDarkMode ? Color(red: 0.10, green: 0.10, blue: 0.12) : Color(red: 0.97, green: 0.98, blue: 0.98))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isDarkMode ? Color.white.opacity(0.05) : Color.gray.opacity(0.08), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .contextMenu {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("공간 삭제", systemImage: "trash")
            }
        }
    }
}

// MARK: - 13. Add Place Sheet
struct AddPlaceSheet: View {
    @Environment(\.dismiss) var dismiss
    let modes: [CustomMode]
    
    @State private var placeName: String = ""
    @State private var emoji: String = "📍"
    @State private var selectedModeIndex: Int = 0
    
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.5665, longitude: 126.9780),
        span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
    )
    @State private var radius: Double = 100
    
    let onSave: (PlaceItem) -> Void
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("장소 정보")) {
                    TextField("장소 이름 (예: 카페, 헬스장)", text: $placeName)
                    TextField("이모지", text: $emoji)
                }
                
                Section(header: Text("지도에서 위치 지정 (핀 위치)")) {
                    ZStack {
                        Map(coordinateRegion: $region)
                            .frame(height: 200)
                            .cornerRadius(12)
                        
                        Image(systemName: "mappin")
                            .font(.title)
                            .foregroundColor(.red)
                            .offset(y: -12)
                    }
                    Text("지도를 이동해 중앙 핀의 위치를 정하세요")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
                
                Section(header: Text("반경 설정: \(Int(radius))m")) {
                    Slider(value: $radius, in: 50...500, step: 25) { Text("반경") }
                    Text("이 장소 중심으로 \(Int(radius))m 이내에 오면 자동 작동합니다.")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
                
                Section(header: Text("자동 전환할 모드")) {
                    Picker("모드 선택", selection: $selectedModeIndex) {
                        ForEach(0..<modes.count, id: \.self) { idx in
                            Text("\(modes[idx].emoji) \(modes[idx].name) (\(modes[idx].isSilent ? "무음" : "소리"))").tag(idx)
                        }
                    }
                }
            }
            .navigationTitle("새 공간 추가")
            .navigationBarItems(
                leading: Button("취소") { dismiss() },
                trailing: Button("저장") {
                    if !placeName.isEmpty && !modes.isEmpty {
                        let mode = modes[selectedModeIndex]
                        let newPlace = PlaceItem(
                            emoji: emoji.isEmpty ? "📍" : emoji,
                            name: placeName,
                            modeName: mode.name,
                            isSilent: mode.isSilent,
                            color: mode.themeColor,
                            latitude: region.center.latitude,
                            longitude: region.center.longitude,
                            radius: radius
                        )
                        onSave(newPlace)
                        dismiss()
                    }
                }
            )
        }
    }
}

// MARK: - 14. 자동화 가이드 Sheet
struct AutomationGuideSheet: View {
    @Environment(\.dismiss) var dismiss
    let isDarkMode: Bool
    
    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .foregroundColor(.orange)
                            Text("시간마다 일일이 만들 필요가 없어요!")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(isDarkMode ? .white : .black)
                        }
                        
                        Text("아이폰 단축어는 '현재 시간표 알아서 확인' 기능을 지원합니다. 아래 2가지 방법 중 편한 방법 1개만 등록해 두시면 앱의 24시간 시간표대로 폰이 알아서 작동합니다.")
                            .font(.system(size: 13))
                            .foregroundColor(isDarkMode ? .white.opacity(0.7) : .gray)
                            .lineSpacing(3)
                    }
                    .padding(16)
                    .background(isDarkMode ? Color.white.opacity(0.08) : Color.orange.opacity(0.08))
                    .cornerRadius(16)
                    
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("방법 1")
                                .font(.system(size: 11, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue)
                                .foregroundColor(.white)
                                .cornerRadius(4)
                            
                            Text("장소 도착/출발 자동화 (가장 간편 ⭐)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(isDarkMode ? .white : .black)
                        }
                        
                        GuideStepCard(
                            stepNumber: "1",
                            iconName: "mappin.and.ellipse",
                            iconColor: .blue,
                            title: "단축어 ➔ [자동화] ➔ [도착] 선택",
                            desc: "위치를 회사나 도서관으로 정하고, 실행 방식을 반드시 [즉시 실행]으로 체크하세요.",
                            isDarkMode: isDarkMode
                        )
                        
                        GuideStepCard(
                            stepNumber: "2",
                            iconName: "arrow.triangle.2.circlepath",
                            iconColor: .green,
                            title: "동작 ➔ '고요 루틴 자동 동기화' 추가",
                            desc: "장소에 도착하면 현재 시간표와 위치를 폰이 알아서 스캔하여 알맞은 모드를 적용합니다.",
                            isDarkMode: isDarkMode
                        )
                    }
                    
                    Divider().padding(.vertical, 4)
                    
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("방법 2")
                                .font(.system(size: 11, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.purple)
                                .foregroundColor(.white)
                                .cornerRadius(4)
                            
                            Text("특정 시간 자동화 (몇 시로 해야 하나요?)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(isDarkMode ? .white : .black)
                        }
                        
                        Text("💡 특정 시간은 매 시간마다 10개씩 만들 필요 없이, 하루 일과가 시작되는 시각(예: 오전 09:00 출근/등교 시간) 딱 1개만 걸어두시면 됩니다!")
                            .font(.system(size: 12.5))
                            .foregroundColor(isDarkMode ? .yellow.opacity(0.9) : Color(red: 0.7, green: 0.4, blue: 0.0))
                            .padding(12)
                            .background(isDarkMode ? Color.yellow.opacity(0.12) : Color.yellow.opacity(0.15))
                            .cornerRadius(12)
                        
                        GuideStepCard(
                            stepNumber: "1",
                            iconName: "clock.fill",
                            iconColor: .purple,
                            title: "단축어 ➔ [자동화] ➔ [특정 시간] 선택",
                            desc: "시간을 '오전 09:00' (일과 시작 시간)으로 정하고, [즉시 실행]으로 체크합니다.",
                            isDarkMode: isDarkMode
                        )
                        
                        GuideStepCard(
                            stepNumber: "2",
                            iconName: "bell.slash.fill",
                            iconColor: .red,
                            title: "동작 ➔ '고요 루틴 자동 동기화' 추가",
                            desc: "09:00에 하루 일과 루틴이 자동 작동을 시작합니다.",
                            isDarkMode: isDarkMode
                        )
                    }
                    
                    Button(action: {
                        if let url = URL(string: "shortcuts://") {
                            UIApplication.shared.open(url)
                        }
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 15, weight: .bold))
                            Text("지금 단축어 앱 열기")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.blue)
                        .cornerRadius(14)
                        .shadow(color: Color.blue.opacity(0.3), radius: 6, x: 0, y: 3)
                    }
                    .padding(.top, 8)
                }
                .padding(20)
            }
            .navigationTitle("무음 자동화 설정 가이드")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(
                trailing: Button("닫기") { dismiss() }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(isDarkMode ? .white : .black)
            )
            .background(isDarkMode ? Color(red: 0.12, green: 0.12, blue: 0.14) : Color(red: 0.97, green: 0.98, blue: 0.99))
        }
    }
}

// MARK: - 15. 가이드 Step Card
struct GuideStepCard: View {
    let stepNumber: String
    let iconName: String
    let iconColor: Color
    let title: String
    let desc: String
    let isDarkMode: Bool
    
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(iconColor.opacity(0.18))
                    .frame(width: 40, height: 40)
                
                Image(systemName: iconName)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(iconColor)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("STEP \(stepNumber)")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundColor(iconColor)
                    
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(isDarkMode ? .white : .black)
                }
                
                Text(desc)
                    .font(.system(size: 12))
                    .foregroundColor(isDarkMode ? .white.opacity(0.7) : .gray)
                    .lineSpacing(2)
            }
            
            Spacer()
        }
        .padding(12)
        .background(isDarkMode ? Color(red: 0.18, green: 0.18, blue: 0.20) : Color.white)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isDarkMode ? Color.white.opacity(0.08) : Color.gray.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - 16. App Entry Point
@main
struct Alarm_PersonalizeApp: App {
    var body: some Scene {
        WindowGroup {
            MainView()
        }
    }
}
