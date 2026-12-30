import SwiftUI
import UIKit
import PhotosUI

/// Catalog used only to notice newly unlocked rewards and show the red dot.
/// Thresholds are the shared StampPrices for each kind, mirroring
/// the selectable options in ContentView.
struct UnlockCatalogItem: Identifiable {
    let id: String
    let label: String
    let requiredStamps: Int
    let isNewInThisVersion: Bool
}

enum UnlockCatalog {
    static let items: [UnlockCatalogItem] = [
        .init(id: "character:cat", label: "キャラクター「ねこ」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "character:rabbit", label: "キャラクター「うさぎ」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "character:penguin", label: "キャラクター「ペンギン」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "character:bird", label: "キャラクター「ことり」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "character:panda", label: "キャラクター「ぱんだ」", requiredStamps: 14, isNewInThisVersion: true),
        .init(id: "character:hamster", label: "キャラクター「はむすたー」", requiredStamps: 14, isNewInThisVersion: true),
        .init(id: "character:sheep", label: "キャラクター「ひつじ」", requiredStamps: 14, isNewInThisVersion: true),
        .init(id: "character:frog", label: "キャラクター「かえる」", requiredStamps: 14, isNewInThisVersion: true),
        .init(id: "accessory:flower", label: "小物「花」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "accessory:hat", label: "小物「帽子」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "accessory:ribbon", label: "小物「リボン」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "accessory:scarf", label: "小物「マフラー」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "accessory:starPin", label: "小物「ほしピン」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "accessory:glasses", label: "小物「まるメガネ」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "accessory:bag", label: "小物「ミニバッグ」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "accessory:flowerCrown", label: "小物「花かんむり」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "scarf:pink", label: "マフラー色「ピンク」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "scarf:blue", label: "マフラー色「青」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "scarf:yellow", label: "マフラー色「黄色」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "scarf:lavender", label: "マフラー色「ラベンダー」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "scarf:mint", label: "マフラー色「ミント」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "scarf:strawberry", label: "マフラー色「いちごミルク」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "theme:pink", label: "アクセントカラー「ピンク」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:orange", label: "アクセントカラー「オレンジ」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:blue", label: "アクセントカラー「ブルー」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:green", label: "アクセントカラー「グリーン」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:purple", label: "アクセントカラー「パープル」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:pastelPink", label: "アクセントカラー「パステルピンク」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:mint", label: "アクセントカラー「ミント」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:lavender", label: "アクセントカラー「ラベンダー」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:pastelYellow", label: "アクセントカラー「パステルイエロー」", requiredStamps: 10, isNewInThisVersion: false),
        .init(id: "theme:strawberry", label: "アクセントカラー「いちご」", requiredStamps: 10, isNewInThisVersion: true),
        .init(id: "theme:skySoda", label: "アクセントカラー「そらソーダ」", requiredStamps: 10, isNewInThisVersion: true),
        .init(id: "theme:cocoa", label: "アクセントカラー「ココア」", requiredStamps: 10, isNewInThisVersion: true),
        .init(id: "theme:grapeSoda", label: "アクセントカラー「ぶどうソーダ」", requiredStamps: 10, isNewInThisVersion: true),
        .init(id: "font:rounded", label: "フォント「丸ゴシック風」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "font:serif", label: "フォント「明朝風」", requiredStamps: 7, isNewInThisVersion: false),
        .init(id: "font:soft", label: "フォント「やさしい丸文字」", requiredStamps: 7, isNewInThisVersion: true),
        .init(id: "icon:PawIcon", label: "アイコン「足跡だけ」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "icon:BookStarIcon", label: "アイコン「本と星」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "icon:CheckIcon", label: "アイコン「チェックマーク」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "icon:WhiteBear", label: "アイコン「しろくま」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "icon:MaiIcon", label: "アイコン「「毎」の文字」", requiredStamps: 14, isNewInThisVersion: false),
        .init(id: "icon:HeartPawIcon", label: "アイコン「ハート肉球」", requiredStamps: 14, isNewInThisVersion: true),
        .init(id: "icon:RibbonStarIcon", label: "アイコン「リボン星」", requiredStamps: 14, isNewInThisVersion: true),
        .init(id: "icon:PuddingIcon", label: "アイコン「プリン」", requiredStamps: 14, isNewInThisVersion: true)
    ]

    static func label(for id: String) -> String {
        items.first { $0.id == id }?.label ?? id
    }
}

struct UnlockNoticeView: View {
    let unseenIDs: [String]
    let onConfirm: () -> Void

    var body: some View {
        if !unseenIDs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("新しく解放されました", systemImage: "gift.fill")
                    .font(.headline)
                    .foregroundStyle(.pink)
                ForEach(unseenIDs, id: \.self) { id in
                    Text("・" + UnlockCatalog.label(for: id))
                        .font(.subheadline)
                }
                Button("確認した") { onConfirm() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.vertical, 4)
        }
    }
}

struct SpeechBubbleView: View {
    let text: String

    var body: some View {
        VStack(spacing: 0) {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(red: 0.30, green: 0.20, blue: 0.12))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.pink.opacity(0.45), lineWidth: 2))
                .shadow(color: Color.brown.opacity(0.20), radius: 6, y: 3)
            Image(systemName: "triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color.white.opacity(0.96))
                .rotationEffect(.degrees(180))
                .offset(y: -5)
        }
        .frame(maxWidth: 240)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

struct RewardBurstView: View {
    let phrase: String
    let decorationSymbol: String
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.red.opacity(0.75), lineWidth: 4)
                    .frame(width: 86, height: 86)
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(Color.red.opacity(0.82))
                Image(systemName: decorationSymbol)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.pink)
                    .offset(x: 42, y: -38)
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.yellow)
                    .offset(x: -44, y: -34)
            }
            .rotationEffect(.degrees(appeared ? -8 : 8))
            .scaleEffect(appeared ? 1 : 0.35)
            Text(phrase)
                .font(.headline)
                .foregroundStyle(Color(red: 0.30, green: 0.20, blue: 0.12))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.96), in: Capsule())
                .shadow(color: Color.brown.opacity(0.20), radius: 6, y: 3)
        }
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.42)) {
                appeared = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(phrase)
    }
}

struct TodayDecorationsView: View {
    let count: Int

    private let symbols = ["heart.fill", "star.fill", "camera.macro", "leaf.fill", "moon.fill", "sun.max.fill", "sparkles", "pawprint.fill"]
    private let colors: [Color] = [.pink, .yellow, .pink, .green, .indigo, .orange, .purple, .brown]

    var body: some View {
        if count > 0 {
            HStack(spacing: 5) {
                ForEach(0..<min(count, 12), id: \.self) { index in
                    Image(systemName: symbols[index % symbols.count])
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(colors[index % colors.count])
                        .shadow(color: Color.white.opacity(0.8), radius: 2)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.72), in: Capsule())
            .animation(.spring(response: 0.35, dampingFraction: 0.55), value: count)
            .accessibilityLabel("今日の飾り \(count)個")
        }
    }
}

enum CustomBackgroundStore {
    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-background.jpg")
    }

    /// The one background image, held in memory at
    /// its saved size (long side at most 2048
    /// pixels): the list background and the settings
    /// preview read this instead of reading and
    /// decoding the file on every redraw. Every
    /// change goes through `save` / `saveData` /
    /// `remove` below (choosing a photo, deleting
    /// it, a restore, a settings reset), and each of
    /// those replaces or clears the held image, so
    /// it can never be a stale photo. `cacheLoaded`
    /// tells "no image" apart from "not read yet".
    private static let cacheLock = NSLock()
    private static var cachedImage: UIImage?
    private static var cacheLoaded = false

    static func loadImage() -> UIImage? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cacheLoaded { return cachedImage }
        let image = (try? Data(contentsOf: fileURL))
            .flatMap { UIImage(data: $0) }
        cachedImage = image
        cacheLoaded = true
        return image
    }

    private static func hold(_ image: UIImage?) {
        cacheLock.lock()
        cachedImage = image
        cacheLoaded = true
        cacheLock.unlock()
    }

    static func save(_ image: UIImage) -> Bool {
        let maxSide: CGFloat = 2048
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(compressionQuality: 0.86) else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
            hold(resized)
            return true
        } catch {
            return false
        }
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        hold(nil)
    }

    static func loadData() -> Data? {
        try? Data(contentsOf: fileURL)
    }

    static func saveData(_ data: Data) -> Bool {
        guard let image = UIImage(data: data) else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
            hold(image)
            return true
        } catch {
            return false
        }
    }
}

struct CustomBackgroundView: View {
    let image: UIImage
    let mode: String
    let scale: Double
    let offsetX: Double
    let offsetY: Double

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.99, green: 0.91, blue: 0.82)
                if mode == "fit" {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if mode == "adjust" {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(CGFloat(max(0.5, min(3, scale))))
                        .offset(x: CGFloat(offsetX) * geo.size.width * 0.35,
                                y: CGFloat(offsetY) * geo.size.height * 0.35)
                        .clipped()
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct CustomBackgroundSettingsView: View {
    @Binding var enabled: Bool
    @Binding var mode: String
    @Binding var scale: Double
    @Binding var offsetX: Double
    @Binding var offsetY: Double
    @Binding var version: Int

    @State private var pickerItem: PhotosPickerItem?
    @State private var message: String?
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    private var image: UIImage? {
        _ = version
        return CustomBackgroundStore.loadImage()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("指定した画像を背景にする", isOn: $enabled)
                .disabled(image == nil && !enabled)

            if let image {
                GeometryReader { geo in
                    CustomBackgroundView(
                        image: image,
                        mode: mode,
                        scale: scale * Double(magnification),
                        offsetX: offsetX + Double(dragTranslation.width / max(geo.size.width, 1)),
                        offsetY: offsetY + Double(dragTranslation.height / max(geo.size.height, 1))
                    )
                }
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.secondary.opacity(0.35), lineWidth: 1))
                .gesture(
                    DragGesture()
                        .updating($dragTranslation) { value, state, _ in
                            if mode == "adjust" { state = value.translation }
                        }
                        .onEnded { value in
                            guard mode == "adjust" else { return }
                            offsetX = max(-1, min(1, offsetX + Double(value.translation.width / 260)))
                            offsetY = max(-1, min(1, offsetY + Double(value.translation.height / 190)))
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .updating($magnification) { value, state, _ in
                            if mode == "adjust" { state = value }
                        }
                        .onEnded { value in
                            guard mode == "adjust" else { return }
                            scale = max(0.5, min(3, scale * Double(value)))
                        }
                )
            } else {
                Text("まだ画像が選ばれていません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label(image == nil ? "画像を選ぶ" : "画像を変える", systemImage: "photo")
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let selected = UIImage(data: data),
                       CustomBackgroundStore.save(selected) {
                        version += 1
                        enabled = true
                        message = nil
                    } else {
                        message = "画像を保存できませんでした。"
                    }
                    pickerItem = nil
                }
            }

            Picker("表示範囲", selection: $mode) {
                ForEach(AppSettings.choices(.customBackgroundMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .pickerStyle(.segmented)

            if mode == "adjust" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("プレビューをドラッグ・ピンチしても調整できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    sliderRow(title: "拡大率", value: $scale, range: 0.5...3)
                    sliderRow(title: "左右", value: $offsetX, range: -1...1)
                    sliderRow(title: "上下", value: $offsetY, range: -1...1)
                    Button("位置と拡大率を戻す") {
                        scale = 1
                        offsetX = 0
                        offsetY = 0
                    }
                    .font(.caption.weight(.semibold))
                }
            }

            if image != nil {
                Button(role: .destructive) {
                    CustomBackgroundStore.remove()
                    version += 1
                    enabled = false
                } label: {
                    Label("背景画像を削除", systemImage: "trash")
                }
            }

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: range)
        }
    }
}
