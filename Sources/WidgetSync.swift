import SwiftUI
import WidgetKit

/// iPhone side of the home/lock-screen widget sync. The app publishes
/// a snapshot (today plus the next several logical days) into the App
/// Group and asks WidgetKit to reload; done/skip actions taken in the
/// widget are queued in the App Group and applied by ContentView on
/// launch, foreground and state refresh, mirroring the Watch flow.
enum PhoneWidgetSync {
    static func publish(_ snapshot: PhoneWidgetSnapshot) {
        PhoneWidgetStore.saveSnapshot(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func drainPendingActions() -> [PhoneWidgetAction] {
        PhoneWidgetStore.drainPendingActions()
    }
}

/// In-app widget settings. These are the defaults a newly added
/// widget starts from; each widget's own long-press configuration
/// ("automatic" there means these values) wins for that widget.
struct PhoneWidgetSettingsSection: View {
    let tags: [String]
    @Binding var tag: String
    @Binding var scope: String
    @Binding var includeOptional: Bool
    @Binding var background: String
    @Binding var showCharacter: Bool
    @Binding var homeActionMode: String
    @Binding var lockActionMode: String
    let theme: SeasonalThemeDefinition
    let specialBackgroundID: String
    let characterID: String
    let previewEntries: [PhoneWidgetEntry]
    var onChange: () -> Void = {}

    var body: some View {
        Section {
            if !PhoneWidgetAppGroup.isAvailable {
                Label("ウィジェット共有が使えません。署名プロファイルにApp Groupが含まれていないため、一覧とポモドーロはアプリと連動しません。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let snapshot = PhoneWidgetStore.loadSnapshot() {
                Label("共有できています（\(snapshot.days.first?.entries.count ?? 0)件・\(snapshot.generatedAt.formatted(date: .omitted, time: .shortened))更新）",
                      systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("共有先は使えますが、まだ一覧が公開されていません。",
                      systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            preview
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            Picker("表示するタグ", selection: $tag) {
                Text("すべて").tag("すべて")
                ForEach(tags, id: \.self) { name in Text(name).tag(name) }
                Text("なし").tag("なし")
            }
            .tint(.primary)
            Picker("表示範囲", selection: $scope) {
                Text("残り全部").tag("all")
                Text("今日の対象だけ").tag("today")
            }
            .tint(.primary)
            Toggle("任意サイトを含める", isOn: $includeOptional)
            Picker("背景", selection: $background) {
                Text("季節テーマ").tag("seasonal")
                Text("タグ色").tag("tag")
                Text("アプリと合わせる").tag("app")
                Text("シンプル").tag("simple")
            }
            .tint(.primary)
            Toggle("キャラクターを表示", isOn: $showCharacter)
            Picker("ホーム画面の操作", selection: $homeActionMode) {
                Text("即時").tag("immediate")
                Text("二段階").tag("twoStep")
                Text("変更なし（表示だけ）").tag("displayOnly")
            }
            .tint(.primary)
            Picker("ロック画面の操作", selection: $lockActionMode) {
                Text("即時").tag("immediate")
                Text("二段階").tag("twoStep")
                Text("変更なし（表示だけ）").tag("displayOnly")
            }
            .tint(.primary)
        } header: {
            Text("ウィジェット")
        } footer: {
            Text("ここは新しいウィジェットの初期値です。置いたウィジェットは長押しの「ウィジェットを編集」で、タグ・背景・操作などを個別に変えられます。肉球が済み、足跡が今日はやらないです。")
        }
        .onChange(of: tag) { _, _ in onChange() }
        .onChange(of: scope) { _, _ in onChange() }
        .onChange(of: includeOptional) { _, _ in onChange() }
        .onChange(of: background) { _, _ in onChange() }
        .onChange(of: showCharacter) { _, _ in onChange() }
        .onChange(of: homeActionMode) { _, _ in onChange() }
        .onChange(of: lockActionMode) { _, _ in onChange() }
    }

    private var preview: some View {
        ZStack(alignment: .bottomTrailing) {
            SeasonalDecorationView(theme: theme, specialBackgroundID: specialBackgroundID, keepsPastelInDarkMode: true)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: theme.symbol)
                    Text(tag).font(.caption.weight(.bold))
                    Spacer()
                    Text("残り\(previewEntries.count)件").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(Color(hex: theme.inkHex))
                if previewEntries.isEmpty {
                    HStack(spacing: 8) {
                        if showCharacter {
                            CharacterPortrait(themeColor: Color(hex: theme.accentHex), happy: false,
                                              accessory: "season", sleeping: true,
                                              character: characterID, size: 52)
                        }
                        Text("今日はおしまい")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: theme.inkHex))
                        Spacer()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ForEach(Array(previewEntries.prefix(2))) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                if !entry.memo.isEmpty {
                                    Text(entry.memo).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Color(hex: theme.accentHex), in: Circle())
                                .accessibilityLabel("\(entry.title)を済みにする")
                            Image(systemName: "shoeprints.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color(hex: theme.inkHex).opacity(0.65))
                                .frame(width: 38, height: 38)
                                .background(Color.white.opacity(0.85), in: Circle())
                                .accessibilityLabel("\(entry.title)を今日はやらない")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(12)
            if showCharacter, !previewEntries.isEmpty {
                CharacterPortrait(themeColor: Color(hex: theme.accentHex), happy: true,
                                  accessory: "season", sleeping: false,
                                  character: characterID, size: 54)
                    .padding(.trailing, 4)
                    .opacity(0.95)
            }
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("ウィジェットの見本")
    }
}
