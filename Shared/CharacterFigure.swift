import SwiftUI
import UIKit

/// Catalog of every selectable character, grouped by family.
/// One character per family is free from the start; the rest all
/// share the same unlock price (see PointPrices / StampPrices in
/// the app target).
enum CharacterCatalog {
    struct Entry: Identifiable {
        var id: String
        var name: String
        var isFree: Bool = false
    }

    struct Group: Identifiable {
        var title: String
        var entries: [Entry]
        var id: String { title }
    }

    static let groups: [Group] = [
        Group(title: "動物", entries: [
            Entry(id: "bear", name: "くま", isFree: true),
            Entry(id: "cat", name: "ねこ"),
            Entry(id: "penguin", name: "ペンギン"),
            Entry(id: "bird", name: "ことり"),
            Entry(id: "panda", name: "ぱんだ"),
            Entry(id: "hamster", name: "はむすたー"),
            Entry(id: "frog", name: "かえる")
        ]),
        Group(title: "干支", entries: [
            Entry(id: "mouse", name: "ねずみ", isFree: true),
            Entry(id: "cow", name: "うし"),
            Entry(id: "tiger", name: "とら"),
            Entry(id: "rabbit", name: "うさぎ"),
            Entry(id: "dragon", name: "たつ"),
            Entry(id: "snake", name: "へび"),
            Entry(id: "horse", name: "うま"),
            Entry(id: "sheep", name: "ひつじ"),
            Entry(id: "monkey", name: "さる"),
            Entry(id: "rooster", name: "とり"),
            Entry(id: "dog", name: "いぬ"),
            Entry(id: "boar", name: "いのしし")
        ]),
        Group(title: "野菜", entries: [
            Entry(id: "carrot", name: "にんじん", isFree: true),
            Entry(id: "daikon", name: "だいこん"),
            Entry(id: "pumpkin", name: "かぼちゃ"),
            Entry(id: "corn", name: "とうもろこし"),
            Entry(id: "broccoli", name: "ブロッコリー"),
            Entry(id: "eggplant", name: "なす"),
            Entry(id: "negi", name: "長ネギ"),
            Entry(id: "cabbage", name: "キャベツ"),
            Entry(id: "hakusai", name: "白菜"),
            Entry(id: "tomato", name: "トマト"),
            Entry(id: "cucumber", name: "きゅうり"),
            Entry(id: "goya", name: "ゴーヤ"),
            Entry(id: "komatsuna", name: "小松菜")
        ]),
        Group(title: "パン", entries: [
            Entry(id: "shokupan", name: "食パン", isFree: true),
            Entry(id: "croissant", name: "クロワッサン"),
            Entry(id: "melonpan", name: "メロンパン"),
            Entry(id: "anpan", name: "あんぱん"),
            Entry(id: "koppepan", name: "コッペパン"),
            Entry(id: "donut", name: "ドーナツ")
        ]),
        Group(title: "魚", entries: [
            Entry(id: "goldfish", name: "きんぎょ", isFree: true),
            Entry(id: "octopus", name: "たこ"),
            Entry(id: "squid", name: "いか"),
            Entry(id: "jellyfish", name: "くらげ"),
            Entry(id: "whale", name: "くじら"),
            Entry(id: "whaleShark", name: "ジンベエザメ")
        ]),
        Group(title: "車", entries: [
            Entry(id: "policeCar", name: "パトカー", isFree: true),
            Entry(id: "fireTruck", name: "消防車"),
            Entry(id: "bus", name: "バス"),
            Entry(id: "taxi", name: "タクシー"),
            Entry(id: "truck", name: "トラック"),
            Entry(id: "train", name: "電車")
        ]),
        Group(title: "花", entries: [
            Entry(id: "sakura", name: "さくら", isFree: true),
            Entry(id: "sunflower", name: "ひまわり"),
            Entry(id: "tulip", name: "チューリップ"),
            Entry(id: "dandelion", name: "たんぽぽ"),
            Entry(id: "hydrangea", name: "あじさい"),
            Entry(id: "cosmos", name: "コスモス"),
            Entry(id: "lavender", name: "ラベンダー")
        ]),
        Group(title: "果物", entries: [
            Entry(id: "strawberry", name: "いちご", isFree: true),
            Entry(id: "apple", name: "りんご"),
            Entry(id: "mikan", name: "みかん"),
            Entry(id: "peach", name: "もも"),
            Entry(id: "grapes", name: "ぶどう"),
            Entry(id: "watermelon", name: "すいか"),
            Entry(id: "cherry", name: "さくらんぼ"),
            Entry(id: "lemon", name: "レモン"),
            Entry(id: "melon", name: "メロン"),
            Entry(id: "pear", name: "梨"),
            Entry(id: "orange", name: "オレンジ"),
            Entry(id: "pineapple", name: "パイナップル")
        ]),
        Group(title: "空・天気", entries: [
            Entry(id: "star", name: "ほし", isFree: true),
            Entry(id: "moon", name: "つき"),
            Entry(id: "sun", name: "たいよう"),
            Entry(id: "cloud", name: "くも"),
            Entry(id: "snowman", name: "ゆきだるま"),
            Entry(id: "raindrop", name: "あめ"),
            Entry(id: "rainbow", name: "にじ"),
            Entry(id: "snowflake", name: "ゆき")
        ]),
        Group(title: "文房具", entries: [
            Entry(id: "pencil", name: "えんぴつ", isFree: true),
            Entry(id: "eraser", name: "消しゴム"),
            Entry(id: "crayon", name: "クレヨン"),
            Entry(id: "scissors", name: "はさみ"),
            Entry(id: "glue", name: "のり"),
            Entry(id: "ruler", name: "定規"),
            Entry(id: "notebook", name: "ノート"),
            Entry(id: "book", name: "ほん"),
            Entry(id: "pencilCase", name: "ふでばこ")
        ]),
        Group(title: "自然", entries: [
            Entry(id: "mushroom", name: "きのこ", isFree: true),
            Entry(id: "acorn", name: "どんぐり"),
            Entry(id: "leaf", name: "はっぱ"),
            Entry(id: "stone", name: "石ころ"),
            Entry(id: "pinecone", name: "まつぼっくり"),
            Entry(id: "shell", name: "かいがら")
        ])
    ]

    static var all: [Entry] { groups.flatMap(\.entries) }

    static func entry(id: String) -> Entry? { all.first { $0.id == id } }

    static func name(for id: String) -> String { entry(id: id)?.name ?? "くま" }
}

/// The one shared drawing of every character, used by the app, the
/// home/lock-screen widgets, Live Activities and Watch so a
/// character looks the same everywhere. Every character is the
/// artwork in the bear's taste (`CharacterImage`, shared from
/// Shared/), fitted in a 100x110 design box and scaled to `size`
/// (the width). The drawn figures below remain only as the
/// fallback for a character whose artwork cannot be loaded, so
/// a character never disappears. The artwork has one fixed
/// expression; the happy heart and sleeping Zzz overlays in
/// `body` still apply on top of it.
struct CharacterFigureView: View {
    var character: String = "bear"
    var size: CGFloat = 56
    var happy: Bool = false
    var sleeping: Bool = false
    /// The app drives blinking; widgets leave the eyes open.
    var eyesOpen: Bool = true

    private var u: CGFloat { size / 100 }

    var body: some View {
        ZStack {
            figure
            if happy {
                Image(systemName: "heart.fill")
                    .font(.system(size: 13 * u, weight: .bold))
                    .foregroundStyle(.pink)
                    .offset(x: 38 * u, y: -46 * u)
            }
            if sleeping {
                Text("Zzz")
                    .font(.system(size: 15 * u, weight: .bold))
                    .foregroundStyle(Color(red: 0.45, green: 0.42, blue: 0.75))
                    .offset(x: 40 * u, y: -48 * u)
            }
        }
        .frame(width: size, height: size * 1.1)
        .accessibilityHidden(true)
    }

    // MARK: - Primitives (coordinates in the 100x110 design box,
    // origin at the centre, y down)

    private func ellipse(_ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat,
                         _ color: Color, rotation: Double = 0) -> some View {
        Ellipse().fill(color)
            .frame(width: w * u, height: h * u)
            .rotationEffect(.degrees(rotation))
            .offset(x: x * u, y: y * u)
    }

    private func circle(_ d: CGFloat, _ x: CGFloat, _ y: CGFloat, _ color: Color) -> some View {
        ellipse(d, d, x, y, color)
    }

    private func roundedRect(_ w: CGFloat, _ h: CGFloat, _ radius: CGFloat,
                             _ x: CGFloat, _ y: CGFloat, _ color: Color,
                             rotation: Double = 0) -> some View {
        RoundedRectangle(cornerRadius: radius * u).fill(color)
            .frame(width: w * u, height: h * u)
            .rotationEffect(.degrees(rotation))
            .offset(x: x * u, y: y * u)
    }

    private func capsule(_ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat,
                         _ color: Color, rotation: Double = 0) -> some View {
        Capsule().fill(color)
            .frame(width: w * u, height: h * u)
            .rotationEffect(.degrees(rotation))
            .offset(x: x * u, y: y * u)
    }

    private func triangle(_ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat,
                          _ color: Color, rotation: Double = 0) -> some View {
        CharacterTriangleShape().fill(color)
            .frame(width: w * u, height: h * u)
            .rotationEffect(.degrees(rotation))
            .offset(x: x * u, y: y * u)
    }

    /// Small hands at the sides and feet at the bottom, the
    /// local-mascot finishing touch shared by most characters.
    @ViewBuilder
    private func handsAndFeet(_ color: Color, handY: CGFloat = 14, footY: CGFloat = 46) -> some View {
        ellipse(15, 11, -36, handY, color, rotation: 24)
        ellipse(15, 11, 36, handY, color, rotation: -24)
        ellipse(19, 12, -17, footY, color)
        ellipse(19, 12, 17, footY, color)
    }

    /// Eyes, cheeks and a smile. `mouth` picks the variant:
    /// smile / omega (cat) / beak / tooth / wide (frog).
    @ViewBuilder
    private func face(x: CGFloat = 0, y: CGFloat = 0, spread: CGFloat = 15,
                      mouth: String = "smile", ink: Color = Color(red: 0.25, green: 0.18, blue: 0.14)) -> some View {
        if sleeping || !eyesOpen {
            capsule(11, 3.4, x - spread, y - 4, ink, rotation: sleeping ? 0 : -8)
            capsule(11, 3.4, x + spread, y - 4, ink, rotation: sleeping ? 0 : 8)
        } else {
            ellipse(7.5, 10, x - spread, y - 4, ink)
            ellipse(7.5, 10, x + spread, y - 4, ink)
            circle(2.6, x - spread - 1.2, y - 6.5, .white)
            circle(2.6, x + spread - 1.2, y - 6.5, .white)
        }
        ellipse(13, 9, x - spread - 11, y + 7, Color.pink.opacity(0.55))
        ellipse(13, 9, x + spread + 11, y + 7, Color.pink.opacity(0.55))
        switch mouth {
        case "omega":
            // ω: two small arcs side by side under a tiny nose.
            ellipse(6, 4.4, x, y + 4.5, Color(red: 0.95, green: 0.55, blue: 0.62))
            arc(radius: 5, x: x - 5, y: y + 5, ink: ink)
            arc(radius: 5, x: x + 5, y: y + 5, ink: ink)
        case "beak":
            triangle(13, 10, x, y + 7, Color(red: 0.98, green: 0.62, blue: 0.25), rotation: 180)
        case "tooth":
            arc(radius: 6, x: x, y: y + 4, ink: ink)
            roundedRect(8, 8, 2, x, y + 11, .white)
        case "wide":
            arc(radius: 15, x: x, y: y + 2, ink: ink, lineWidth: 3)
        case "carrot":
            triangle(20, 8, x + 6, y + 6, Color(red: 0.97, green: 0.55, blue: 0.22), rotation: 90)
        default:
            arc(radius: 6.5, x: x, y: y + 4, ink: ink)
        }
    }

    private func arc(radius: CGFloat, x: CGFloat, y: CGFloat, ink: Color,
                     lineWidth: CGFloat = 2.6) -> some View {
        Path { path in
            path.addArc(center: CGPoint(x: radius * u, y: radius * u),
                        radius: radius * u,
                        startAngle: .degrees(25), endAngle: .degrees(155),
                        clockwise: false)
        }
        .stroke(ink, style: StrokeStyle(lineWidth: lineWidth * u, lineCap: .round))
        .frame(width: radius * 2 * u, height: radius * 2 * u)
        .offset(x: x * u, y: y * u)
    }

    private func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                      _ color: Color, width: CGFloat = 2.6) -> some View {
        Path { path in
            path.move(to: CGPoint(x: (x1 + 50) * u, y: (y1 + 55) * u))
            path.addLine(to: CGPoint(x: (x2 + 50) * u, y: (y2 + 55) * u))
        }
        .stroke(color, style: StrokeStyle(lineWidth: width * u, lineCap: .round))
        .frame(width: size, height: size * 1.1)
    }

    // MARK: - Characters

    // AnyView erasure: with 92 characters the opaque type of one
    // switch over every figure is too large for the type checker.
    private var figure: AnyView {
        // Pre-resized to this display size: handing the
        // original bitmap to a small Live Activity
        // presentation renders as a grey square there.
        if let image = CharacterImage.image(
            id: character,
            fitting: CGSize(width: size, height: size * 1.1)) {
            return AnyView(
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size * 1.1))
        }
        if Self.richSeriesIDs.contains(character) {
            return richFigure
        }
        return legacyFigure
    }

    private static let richSeriesIDs: Set<String> = [
        "mouse", "cow", "tiger", "rabbit", "dragon", "snake", "horse", "sheep",
        "monkey", "rooster", "dog", "boar",
        "carrot", "daikon", "pumpkin", "corn", "broccoli", "eggplant",
        "shokupan", "croissant", "melonpan", "anpan", "koppepan", "donut",
        "goldfish", "octopus", "squid", "jellyfish", "whale", "whaleShark",
        "policeCar", "fireTruck", "bus", "taxi", "truck", "train",
        "scissors", "glue", "ruler",
        "sakura", "sunflower", "tulip", "dandelion", "hydrangea", "cosmos",
        "pencil", "eraser", "crayon"
    ]

    private var richFigure: AnyView {
        switch character {
        case "mouse", "cow", "tiger", "rabbit", "dragon", "snake",
             "horse", "sheep", "monkey", "rooster", "dog", "boar":
            return zodiacFigure
        case "carrot", "daikon", "pumpkin", "corn", "broccoli", "eggplant",
             "shokupan", "croissant", "melonpan", "anpan", "koppepan", "donut":
            return foodFigure
        case "goldfish", "octopus", "squid", "jellyfish", "whale", "whaleShark",
             "policeCar", "fireTruck", "bus", "taxi", "truck", "train":
            return seaVehicleFigure
        default:
            return stationeryFlowerFigure
        }
    }

    private var zodiacFigure: AnyView {
        switch character {
        case "rabbit": return AnyView(rabbitRich)
        case "sheep": return AnyView(sheepRich)
        case "mouse": return AnyView(mouse)
        case "cow": return AnyView(cow)
        case "tiger": return AnyView(tiger)
        case "dragon": return AnyView(dragon)
        case "snake": return AnyView(snake)
        case "horse": return AnyView(horse)
        case "monkey": return AnyView(monkey)
        case "rooster": return AnyView(rooster)
        case "dog": return AnyView(dog)
        case "boar": return AnyView(boar)
        default: return AnyView(bear)
        }
    }

    private var foodFigure: AnyView {
        switch character {
        case "carrot": return AnyView(carrot)
        case "daikon": return AnyView(daikon)
        case "pumpkin": return AnyView(pumpkin)
        case "corn": return AnyView(corn)
        case "broccoli": return AnyView(broccoli)
        case "eggplant": return AnyView(eggplant)
        case "shokupan": return AnyView(shokupan)
        case "croissant": return AnyView(croissant)
        case "melonpan": return AnyView(melonpan)
        case "anpan": return AnyView(anpan)
        case "koppepan": return AnyView(koppepan)
        case "donut": return AnyView(donut)
        default: return AnyView(bear)
        }
    }

    private var seaVehicleFigure: AnyView {
        switch character {
        case "goldfish": return AnyView(goldfish)
        case "octopus": return AnyView(octopus)
        case "squid": return AnyView(squid)
        case "jellyfish": return AnyView(jellyfish)
        case "whale": return AnyView(whale)
        case "whaleShark": return AnyView(whaleShark)
        case "policeCar": return AnyView(policeCar)
        case "fireTruck": return AnyView(fireTruck)
        case "bus": return AnyView(bus)
        case "taxi": return AnyView(taxi)
        case "truck": return AnyView(truck)
        case "train": return AnyView(train)
        default: return AnyView(bear)
        }
    }

    private var stationeryFlowerFigure: AnyView {
        switch character {
        case "sakura": return AnyView(sakuraRich)
        case "sunflower": return AnyView(sunflowerRich)
        case "tulip": return AnyView(tulipRich)
        case "dandelion": return AnyView(dandelionRich)
        case "hydrangea": return AnyView(hydrangeaRich)
        case "cosmos": return AnyView(cosmosRich)
        case "pencil": return AnyView(pencilRich)
        case "eraser": return AnyView(eraserRich)
        case "crayon": return AnyView(crayonRich)
        case "scissors": return AnyView(scissors)
        case "glue": return AnyView(glue)
        case "ruler": return AnyView(ruler)
        default: return AnyView(bear)
        }
    }
    private var legacyFigure: AnyView {
        switch character {
        case "cat": return AnyView(cat)
        case "penguin": return AnyView(penguin)
        case "bird": return AnyView(bird)
        case "panda": return AnyView(panda)
        case "hamster": return AnyView(hamster)
        case "frog": return AnyView(frog)
        case "lavender": return AnyView(lavender)
        case "strawberry": return AnyView(strawberry)
        case "apple": return AnyView(fruit(body: Color(red: 0.94, green: 0.36, blue: 0.34)))
        case "mikan": return AnyView(fruit(body: Color(red: 0.99, green: 0.66, blue: 0.28), dots: true))
        case "peach": return AnyView(peach)
        case "grapes": return AnyView(grapes)
        case "watermelon": return AnyView(watermelon)
        case "cherry": return AnyView(cherry)
        case "lemon": return AnyView(lemon)
        case "star": return AnyView(star)
        case "moon": return AnyView(moon)
        case "sun": return AnyView(sun)
        case "cloud": return AnyView(cloud)
        case "snowman": return AnyView(snowman)
        case "raindrop": return AnyView(raindrop)
        case "rainbow": return AnyView(rainbow)
        case "snowflake": return AnyView(snowflake)
        case "notebook": return AnyView(notebook)
        case "book": return AnyView(book)
        case "pencilCase": return AnyView(pencilCase)
        case "mushroom": return AnyView(mushroom)
        case "acorn": return AnyView(acorn)
        case "leaf": return AnyView(leaf)
        case "stone": return AnyView(stone)
        case "pinecone": return AnyView(pinecone)
        case "shell": return AnyView(shell)
        default: return AnyView(bear)
        }
    }
    // Animals

    private var bear: some View {
        // Same artwork as the main screen, fitted inside the
        // design box so small surfaces keep their planned width.
        // The happy heart / sleeping Zzz overlays in `body` still
        // apply on top of the image.
        Group {
            // Pre-resized to this display size: handing the
            // original bitmap to a small Live Activity
            // presentation renders as a grey square there.
            if let image = BearPortraitImage.image(
                fitting: CGSize(width: size, height: size * 1.1)) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                drawnBear
            }
        }
        .frame(width: size, height: size * 1.1)
    }

    /// Fallback if the embedded portrait cannot be decoded.
    private var drawnBear: some View {
        let body = Color(red: 0.72, green: 0.52, blue: 0.36)
        return ZStack {
            handsAndFeet(body)
            circle(27, -27, -34, body)
            circle(27, 27, -34, body)
            circle(14, -27, -34, Color(red: 0.98, green: 0.82, blue: 0.70))
            circle(14, 27, -34, Color(red: 0.98, green: 0.82, blue: 0.70))
            ellipse(72, 78, 0, 2, body)
            ellipse(40, 34, 0, 22, Color(red: 0.99, green: 0.92, blue: 0.80))
            face(y: -6)
            ellipse(11, 8, 0, 8, Color(red: 0.30, green: 0.20, blue: 0.14))
        }
    }

    private var cat: some View {
        let body = Color(red: 0.99, green: 0.74, blue: 0.44)
        let stripe = Color(red: 0.93, green: 0.58, blue: 0.30)
        return ZStack {
            // Tail curling up on the right.
            capsule(13, 44, 40, 18, body, rotation: -18)
            capsule(13, 16, 46, -2, stripe, rotation: -18)
            handsAndFeet(body)
            // Triangular ears with pink inners.
            triangle(30, 34, -25, -38, body, rotation: -10)
            triangle(30, 34, 25, -38, body, rotation: 10)
            triangle(16, 20, -25, -36, Color(red: 0.99, green: 0.72, blue: 0.78), rotation: -10)
            triangle(16, 20, 25, -36, Color(red: 0.99, green: 0.72, blue: 0.78), rotation: 10)
            ellipse(74, 76, 0, 3, body)
            ellipse(42, 36, 0, 24, Color(red: 1.0, green: 0.96, blue: 0.88))
            // Forehead stripes.
            capsule(5, 13, -11, -28, stripe, rotation: -8)
            capsule(5, 15, 0, -30, stripe)
            capsule(5, 13, 11, -28, stripe, rotation: 8)
            face(y: -4, mouth: "omega")
            // Whiskers.
            line(-38, 2, -22, 5, Color(red: 0.55, green: 0.42, blue: 0.32), width: 2.2)
            line(-38, 11, -22, 10, Color(red: 0.55, green: 0.42, blue: 0.32), width: 2.2)
            line(38, 2, 22, 5, Color(red: 0.55, green: 0.42, blue: 0.32), width: 2.2)
            line(38, 11, 22, 10, Color(red: 0.55, green: 0.42, blue: 0.32), width: 2.2)
        }
    }

    private var rabbit: some View {
        let body = Color(red: 0.97, green: 0.90, blue: 0.92)
        return ZStack {
            handsAndFeet(body)
            capsule(17, 46, -17, -42, body, rotation: -8)
            capsule(17, 46, 17, -42, body, rotation: 8)
            capsule(8, 32, -17, -42, Color(red: 0.99, green: 0.74, blue: 0.82), rotation: -8)
            capsule(8, 32, 17, -42, Color(red: 0.99, green: 0.74, blue: 0.82), rotation: 8)
            ellipse(70, 72, 0, 8, body)
            face(y: 0, mouth: "tooth")
        }
    }

    private var penguin: some View {
        let body = Color(red: 0.24, green: 0.32, blue: 0.46)
        return ZStack {
            ellipse(16, 34, -36, 10, body, rotation: 18)
            ellipse(16, 34, 36, 10, body, rotation: -18)
            ellipse(20, 11, -16, 47, Color(red: 0.99, green: 0.66, blue: 0.28))
            ellipse(20, 11, 16, 47, Color(red: 0.99, green: 0.66, blue: 0.28))
            ellipse(70, 84, 0, 2, body)
            ellipse(48, 62, 0, 10, .white)
            face(y: -10, mouth: "beak")
        }
    }

    private var bird: some View {
        let body = Color(red: 0.52, green: 0.78, blue: 0.96)
        return ZStack {
            handsAndFeet(Color(red: 0.36, green: 0.64, blue: 0.90))
            capsule(8, 20, -6, -42, body, rotation: -18)
            capsule(8, 22, 4, -44, body, rotation: 10)
            ellipse(72, 76, 0, 3, body)
            ellipse(44, 40, 0, 22, Color(red: 0.94, green: 0.98, blue: 1.0))
            face(y: -6, mouth: "beak")
        }
    }

    private var panda: some View {
        return ZStack {
            handsAndFeet(.white)
            circle(26, -27, -33, Color(red: 0.22, green: 0.22, blue: 0.26))
            circle(26, 27, -33, Color(red: 0.22, green: 0.22, blue: 0.26))
            ellipse(74, 78, 0, 3, .white)
            ellipse(17, 22, -16, -8, Color(red: 0.22, green: 0.22, blue: 0.26), rotation: -16)
            ellipse(17, 22, 16, -8, Color(red: 0.22, green: 0.22, blue: 0.26), rotation: 16)
            face(y: -4)
            ellipse(10, 7, 0, 7, Color(red: 0.22, green: 0.22, blue: 0.26))
        }
    }

    private var hamster: some View {
        let body = Color(red: 0.97, green: 0.78, blue: 0.52)
        return ZStack {
            handsAndFeet(body)
            circle(22, -27, -30, body)
            circle(22, 27, -30, body)
            circle(11, -27, -30, Color(red: 0.99, green: 0.74, blue: 0.78))
            circle(11, 27, -30, Color(red: 0.99, green: 0.74, blue: 0.78))
            ellipse(76, 72, 0, 6, body)
            ellipse(30, 24, -24, 14, Color(red: 1.0, green: 0.95, blue: 0.86))
            ellipse(30, 24, 24, 14, Color(red: 1.0, green: 0.95, blue: 0.86))
            face(y: -2, mouth: "tooth")
        }
    }

    private var sheep: some View {
        let wool = Color(red: 0.99, green: 0.96, blue: 0.92)
        let faceColor = Color(red: 0.58, green: 0.46, blue: 0.42)
        return ZStack {
            handsAndFeet(wool)
            ellipse(16, 10, -35, -8, faceColor, rotation: 24)
            ellipse(16, 10, 35, -8, faceColor, rotation: -24)
            ellipse(66, 70, 0, 10, wool)
            ellipse(46, 50, 0, 2, faceColor)
            ForEach([-24, -12, 0, 12, 24], id: \.self) { x in
                circle(24, CGFloat(x), -30 - abs(CGFloat(x)) * 0.18, wool)
            }
            face(y: 2, ink: Color(red: 0.20, green: 0.14, blue: 0.12))
        }
    }

    private var frog: some View {
        let body = Color(red: 0.52, green: 0.84, blue: 0.54)
        return ZStack {
            handsAndFeet(body)
            circle(24, -20, -32, body)
            circle(24, 20, -32, body)
            circle(16, -20, -32, .white)
            circle(16, 20, -32, .white)
            ellipse(76, 68, 0, 10, body)
            ellipse(44, 34, 0, 26, Color(red: 0.94, green: 0.99, blue: 0.88))
            if sleeping || !eyesOpen {
                capsule(10, 3.4, -20, -32, Color(red: 0.25, green: 0.18, blue: 0.14))
                capsule(10, 3.4, 20, -32, Color(red: 0.25, green: 0.18, blue: 0.14))
            } else {
                ellipse(7.5, 10, -20, -32, Color(red: 0.25, green: 0.18, blue: 0.14))
                ellipse(7.5, 10, 20, -32, Color(red: 0.25, green: 0.18, blue: 0.14))
                circle(2.6, -21.2, -34.5, .white)
                circle(2.6, 18.8, -34.5, .white)
            }
            ellipse(13, 9, -27, 10, Color.pink.opacity(0.55))
            ellipse(13, 9, 27, 10, Color.pink.opacity(0.55))
            arc(radius: 15, x: 0, y: 2, ink: Color(red: 0.25, green: 0.18, blue: 0.14), lineWidth: 3)
        }
    }

    // Flowers

    private func flower(petal: Color, centre: Color, petals: Int, petalSize: CGFloat) -> some View {
        let stem = Color(red: 0.42, green: 0.76, blue: 0.46)
        return ZStack {
            capsule(9, 34, 0, 34, stem)
            ellipse(22, 12, -18, 38, stem, rotation: -28)
            ellipse(22, 12, 18, 44, stem, rotation: 28)
            ellipse(19, 12, -16, 50, stem)
            ellipse(19, 12, 16, 50, stem)
            ForEach(0..<petals, id: \.self) { index in
                let angle = Double(index) / Double(petals) * 360
                ellipse(petalSize, petalSize * 1.25,
                        CGFloat(sin(angle * .pi / 180)) * 27,
                        -14 - CGFloat(cos(angle * .pi / 180)) * 27,
                        petal, rotation: angle)
            }
            circle(46, 0, -14, centre)
            face(y: -12, spread: 11)
        }
    }

    private var tulip: some View {
        let stem = Color(red: 0.42, green: 0.76, blue: 0.46)
        let petal = Color(red: 0.96, green: 0.42, blue: 0.48)
        return ZStack {
            capsule(9, 36, 0, 32, stem)
            ellipse(20, 34, -18, 36, stem, rotation: -24)
            ellipse(20, 34, 18, 36, stem, rotation: 24)
            ellipse(19, 12, -16, 50, stem)
            ellipse(19, 12, 16, 50, stem)
            triangle(24, 26, -20, -34, petal, rotation: -12)
            triangle(24, 30, 0, -38, petal)
            triangle(24, 26, 20, -34, petal, rotation: 12)
            ellipse(62, 62, 0, -8, petal)
            ellipse(20, 44, -16, -10, Color(red: 0.98, green: 0.56, blue: 0.60))
            face(y: -6, spread: 13)
        }
    }

    private var hydrangea: some View {
        let stem = Color(red: 0.42, green: 0.76, blue: 0.46)
        let colors = [Color(red: 0.62, green: 0.72, blue: 0.98),
                      Color(red: 0.76, green: 0.66, blue: 0.96),
                      Color(red: 0.92, green: 0.70, blue: 0.90)]
        return ZStack {
            capsule(9, 34, 0, 34, stem)
            ellipse(24, 14, -20, 40, stem, rotation: -26)
            ellipse(24, 14, 20, 40, stem, rotation: 26)
            ellipse(19, 12, -16, 50, stem)
            ellipse(19, 12, 16, 50, stem)
            ForEach(0..<14, id: \.self) { index in
                let angle = Double(index) / 14 * 360
                circle(25, CGFloat(sin(angle * .pi / 180)) * 27,
                       -14 - CGFloat(cos(angle * .pi / 180)) * 27,
                       colors[index % colors.count])
            }
            circle(44, 0, -14, Color(red: 0.94, green: 0.92, blue: 1.0))
            face(y: -12, spread: 11)
        }
    }

    private var lavender: some View {
        let stem = Color(red: 0.42, green: 0.76, blue: 0.46)
        let bud = Color(red: 0.66, green: 0.54, blue: 0.92)
        let budLight = Color(red: 0.80, green: 0.70, blue: 0.98)
        return ZStack {
            capsule(9, 40, 0, 30, stem)
            ellipse(24, 13, -19, 40, stem, rotation: -26)
            ellipse(24, 13, 19, 40, stem, rotation: 26)
            ellipse(19, 12, -16, 50, stem)
            ellipse(19, 12, 16, 50, stem)
            ForEach(0..<5, id: \.self) { row in
                let y = -44 + CGFloat(row) * 13
                let spread = 8 + CGFloat(row) * 4
                circle(19, -spread, y, row.isMultiple(of: 2) ? bud : budLight)
                circle(19, spread, y, row.isMultiple(of: 2) ? budLight : bud)
                circle(19, 0, y - 4, bud)
            }
            circle(40, 0, 2, Color(red: 0.94, green: 0.90, blue: 1.0))
            face(y: 4, spread: 10)
        }
    }

    // Fruits

    private func stemAndLeaf(y: CGFloat = -40) -> some View {
        ZStack {
            capsule(7, 20, 2, y, Color(red: 0.52, green: 0.38, blue: 0.24), rotation: 14)
            ellipse(28, 15, 18, y - 4, Color(red: 0.42, green: 0.76, blue: 0.46), rotation: -22)
        }
    }

    private func fruit(body: Color, dots: Bool = false) -> some View {
        ZStack {
            handsAndFeet(body)
            stemAndLeaf()
            ellipse(72, 76, 0, 4, body)
            ellipse(18, 26, -20, -14, Color.white.opacity(0.35), rotation: -18)
            if dots {
                ForEach(Array([(-24, 18), (24, 22), (-8, 34), (12, 36), (28, -2), (-30, -4)].enumerated()), id: \.offset) { _, point in
                    circle(4, CGFloat(point.0), CGFloat(point.1), Color.white.opacity(0.4))
                }
            }
            face(y: 0)
        }
    }

    private var strawberry: some View {
        let body = Color(red: 0.96, green: 0.36, blue: 0.42)
        let leaf = Color(red: 0.42, green: 0.76, blue: 0.46)
        return ZStack {
            handsAndFeet(body)
            triangle(58, 52, 0, 26, body, rotation: 180)
            ellipse(72, 62, 0, -6, body)
            ForEach(Array([(-22, -16), (0, -22), (22, -16), (-28, 6), (28, 6), (-14, 18), (14, 18), (0, 32)].enumerated()), id: \.offset) { _, point in
                ellipse(5, 7, CGFloat(point.0), CGFloat(point.1), Color(red: 1.0, green: 0.92, blue: 0.72))
            }
            triangle(26, 20, -22, -38, leaf, rotation: -24)
            triangle(26, 22, 0, -42, leaf)
            triangle(26, 20, 22, -38, leaf, rotation: 24)
            capsule(7, 16, 0, -50, leaf)
            face(y: -2)
        }
    }

    private var peach: some View {
        let body = Color(red: 0.99, green: 0.72, blue: 0.62)
        return ZStack {
            handsAndFeet(body)
            stemAndLeaf()
            ellipse(72, 76, 0, 4, body)
            ellipse(34, 62, -16, 2, Color(red: 0.99, green: 0.82, blue: 0.68))
            line(0, -30, -3, 26, Color(red: 0.94, green: 0.56, blue: 0.50), width: 3)
            face(y: 2)
        }
    }

    private var grapes: some View {
        let grape = Color(red: 0.56, green: 0.42, blue: 0.86)
        let grapeLight = Color(red: 0.70, green: 0.58, blue: 0.94)
        return ZStack {
            handsAndFeet(grape)
            stemAndLeaf(y: -46)
            ForEach(0..<4, id: \.self) { row in
                let count = 4 - row
                let y = -22 + CGFloat(row) * 21
                ForEach(0..<count, id: \.self) { index in
                    let x = (CGFloat(index) - CGFloat(count - 1) / 2) * 23
                    circle(27, x, y, (row + index).isMultiple(of: 2) ? grape : grapeLight)
                }
            }
            face(y: -6, spread: 13)
        }
    }

    private var watermelon: some View {
        let body = Color(red: 0.34, green: 0.74, blue: 0.44)
        let stripe = Color(red: 0.20, green: 0.56, blue: 0.34)
        return ZStack {
            handsAndFeet(body)
            stemAndLeaf()
            ellipse(74, 78, 0, 4, body)
            capsule(9, 66, -24, 4, stripe, rotation: 6)
            capsule(9, 72, 0, 4, stripe)
            capsule(9, 66, 24, 4, stripe, rotation: -6)
            face(y: 0)
        }
    }

    private var cherry: some View {
        let body = Color(red: 0.92, green: 0.30, blue: 0.38)
        return ZStack {
            handsAndFeet(body)
            line(16, -18, 30, -48, Color(red: 0.42, green: 0.66, blue: 0.40), width: 4)
            line(-24, -2, 30, -48, Color(red: 0.42, green: 0.66, blue: 0.40), width: 4)
            ellipse(30, 16, 30, -48, Color(red: 0.42, green: 0.76, blue: 0.46), rotation: -20)
            circle(44, -26, 16, Color(red: 0.85, green: 0.26, blue: 0.34))
            ellipse(13, 18, -34, 6, Color.white.opacity(0.4), rotation: -18)
            circle(62, 14, 14, body)
            ellipse(16, 22, -2, 0, Color.white.opacity(0.4), rotation: -18)
            face(x: 14, y: 12, spread: 12)
        }
    }

    private var lemon: some View {
        let body = Color(red: 0.99, green: 0.86, blue: 0.32)
        return ZStack {
            handsAndFeet(body)
            stemAndLeaf(y: -36)
            ellipse(80, 64, 0, 6, body, rotation: -14)
            circle(16, -38, 16, body)
            circle(16, 38, -4, body)
            ellipse(18, 24, -18, -8, Color.white.opacity(0.4), rotation: -20)
            face(y: 4)
        }
    }

    // Sky and weather

    private var star: some View {
        let body = Color(red: 0.99, green: 0.82, blue: 0.30)
        return ZStack {
            handsAndFeet(body, handY: 20, footY: 48)
            CharacterStarShape().fill(body)
                .frame(width: 92 * u, height: 92 * u)
                .offset(y: -4 * u)
            face(y: -2, spread: 12)
        }
    }

    private var moon: some View {
        let body = Color(red: 0.99, green: 0.86, blue: 0.42)
        return ZStack {
            handsAndFeet(body, handY: 22)
            CharacterCrescentShape().fill(body, style: FillStyle(eoFill: true))
                .frame(width: 78 * u, height: 92 * u)
                .offset(y: -4 * u)
            circle(11, -24, -26, Color(red: 0.96, green: 0.76, blue: 0.32))
            circle(8, -30, 22, Color(red: 0.96, green: 0.76, blue: 0.32))
            face(x: -14, y: -2, spread: 11)
        }
    }

    private var sun: some View {
        let body = Color(red: 0.99, green: 0.72, blue: 0.28)
        return ZStack {
            handsAndFeet(body, handY: 24)
            ForEach(0..<12, id: \.self) { index in
                let angle = Double(index) / 12 * 360
                triangle(17, 24,
                         CGFloat(sin(angle * .pi / 180)) * 40,
                         -6 - CGFloat(cos(angle * .pi / 180)) * 40,
                         body, rotation: angle)
            }
            circle(66, 0, -6, body)
            circle(56, 0, -6, Color(red: 0.99, green: 0.82, blue: 0.42))
            face(y: -8, spread: 13)
        }
    }

    private var cloud: some View {
        let body = Color(red: 0.96, green: 0.98, blue: 1.0)
        let shade = Color(red: 0.82, green: 0.90, blue: 0.98)
        return ZStack {
            handsAndFeet(shade, handY: 26)
            circle(44, -26, 6, body)
            circle(54, 0, -12, body)
            circle(44, 26, 6, body)
            ellipse(82, 42, 0, 16, body)
            ellipse(82, 20, 0, 28, shade.opacity(0.7))
            face(y: 2)
        }
    }

    private var snowman: some View {
        return ZStack {
            line(-30, 8, -48, -10, Color(red: 0.52, green: 0.38, blue: 0.24), width: 4.5)
            line(30, 8, 48, -10, Color(red: 0.52, green: 0.38, blue: 0.24), width: 4.5)
            ellipse(20, 12, -17, 50, Color(red: 0.88, green: 0.92, blue: 0.98))
            ellipse(20, 12, 17, 50, Color(red: 0.88, green: 0.92, blue: 0.98))
            ellipse(68, 56, 0, 26, .white)
            circle(7, 0, 20, Color(red: 0.30, green: 0.30, blue: 0.36))
            circle(7, 0, 34, Color(red: 0.30, green: 0.30, blue: 0.36))
            circle(52, 0, -20, .white)
            capsule(48, 13, 0, 2, Color(red: 0.94, green: 0.42, blue: 0.46))
            capsule(14, 26, 18, 14, Color(red: 0.94, green: 0.42, blue: 0.46), rotation: 10)
            face(y: -22, spread: 11, mouth: "carrot")
        }
    }

    private var raindrop: some View {
        let body = Color(red: 0.48, green: 0.76, blue: 0.98)
        return ZStack {
            handsAndFeet(body, handY: 24)
            CharacterTeardropShape().fill(body)
                .frame(width: 70 * u, height: 92 * u)
                .offset(y: -2 * u)
            ellipse(15, 24, -16, 8, Color.white.opacity(0.45), rotation: -16)
            face(y: 10)
        }
    }

    private var rainbow: some View {
        let colors = [Color(red: 0.96, green: 0.44, blue: 0.46),
                      Color(red: 0.99, green: 0.72, blue: 0.34),
                      Color(red: 0.99, green: 0.88, blue: 0.36),
                      Color(red: 0.50, green: 0.82, blue: 0.52),
                      Color(red: 0.48, green: 0.72, blue: 0.98)]
        return ZStack {
            handsAndFeet(Color(red: 0.88, green: 0.92, blue: 0.98), handY: 30)
            ForEach(0..<colors.count, id: \.self) { index in
                let radius = 44 - CGFloat(index) * 8
                Path { path in
                    path.addArc(center: CGPoint(x: radius * u, y: radius * u),
                                radius: radius * u,
                                startAngle: .degrees(180), endAngle: .degrees(360),
                                clockwise: false)
                }
                .stroke(colors[index], style: StrokeStyle(lineWidth: 8.5 * u, lineCap: .round))
                .frame(width: radius * 2 * u, height: radius * 2 * u)
                .offset(y: 18 * u)
            }
            circle(36, -30, 22, .white)
            circle(36, 30, 22, .white)
            ellipse(64, 40, 0, 26, .white)
            face(y: 22, spread: 12)
        }
    }

    private var snowflake: some View {
        let body = Color(red: 0.72, green: 0.88, blue: 0.99)
        return ZStack {
            handsAndFeet(body, handY: 26)
            ForEach(0..<6, id: \.self) { index in
                let angle = Double(index) / 6 * 360
                capsule(9, 52,
                        CGFloat(sin(angle * .pi / 180)) * 24,
                        -8 - CGFloat(cos(angle * .pi / 180)) * 24,
                        body, rotation: angle)
                circle(13, CGFloat(sin(angle * .pi / 180)) * 46,
                       -8 - CGFloat(cos(angle * .pi / 180)) * 46, body)
            }
            circle(50, 0, -8, Color(red: 0.92, green: 0.97, blue: 1.0))
            face(y: -10, spread: 11)
        }
    }

    // Stationery

    private var pencil: some View {
        let body = Color(red: 0.99, green: 0.78, blue: 0.32)
        return ZStack {
            handsAndFeet(body, handY: 18)
            triangle(44, 34, 0, -40, Color(red: 0.97, green: 0.86, blue: 0.66))
            triangle(16, 16, 0, -47, Color(red: 0.32, green: 0.30, blue: 0.34))
            roundedRect(44, 72, 7, 0, 8, body)
            capsule(8, 66, -13, 8, Color(red: 0.96, green: 0.66, blue: 0.24))
            capsule(8, 66, 13, 8, Color(red: 0.96, green: 0.66, blue: 0.24))
            roundedRect(44, 15, 6, 0, 46, Color(red: 0.99, green: 0.70, blue: 0.78))
            face(y: 4, spread: 11)
        }
    }

    private var eraser: some View {
        return ZStack {
            handsAndFeet(Color(red: 0.62, green: 0.78, blue: 0.98), handY: 22)
            roundedRect(74, 62, 14, 0, 4, .white)
            roundedRect(74, 40, 12, 0, 16, Color(red: 0.48, green: 0.70, blue: 0.98))
            roundedRect(74, 12, 6, 0, -2, Color(red: 0.99, green: 0.62, blue: 0.72))
            face(y: 14, spread: 13)
        }
    }

    private var notebook: some View {
        return ZStack {
            handsAndFeet(Color(red: 0.62, green: 0.84, blue: 0.72), handY: 20)
            roundedRect(66, 82, 10, 0, 2, Color(red: 0.98, green: 0.99, blue: 0.97))
            roundedRect(66, 24, 10, 0, -28, Color(red: 0.52, green: 0.80, blue: 0.66))
            ForEach([-22, -11, 0, 11, 22], id: \.self) { x in
                circle(9, CGFloat(x), -42, Color(red: 0.55, green: 0.58, blue: 0.64))
            }
            line(-22, 24, 22, 24, Color(red: 0.78, green: 0.86, blue: 0.92), width: 3.4)
            line(-22, 34, 14, 34, Color(red: 0.78, green: 0.86, blue: 0.92), width: 3.4)
            face(y: -2, spread: 12)
        }
    }

    private var book: some View {
        let cover = Color(red: 0.94, green: 0.50, blue: 0.52)
        return ZStack {
            handsAndFeet(cover, handY: 20)
            roundedRect(68, 84, 9, 0, 2, cover)
            roundedRect(10, 84, 5, 30, 2, Color(red: 0.99, green: 0.96, blue: 0.88))
            capsule(7, 78, -26, 2, Color(red: 0.86, green: 0.38, blue: 0.42))
            triangle(16, 22, 18, 42, Color(red: 0.99, green: 0.80, blue: 0.34), rotation: 180)
            roundedRect(34, 22, 6, 0, -24, Color(red: 1.0, green: 0.94, blue: 0.82))
            Image(systemName: "star.fill")
                .font(.system(size: 14 * u, weight: .bold))
                .foregroundStyle(Color(red: 0.99, green: 0.72, blue: 0.30))
                .offset(y: -24 * u)
            face(y: 8, spread: 12)
        }
    }

    private var crayon: some View {
        let body = Color(red: 0.56, green: 0.80, blue: 0.52)
        return ZStack {
            handsAndFeet(body, handY: 18)
            triangle(40, 36, 0, -38, body)
            roundedRect(42, 74, 8, 0, 10, body)
            roundedRect(42, 34, 6, 0, 22, Color(red: 0.42, green: 0.70, blue: 0.42))
            capsule(42, 7, 0, 6, Color(red: 0.98, green: 0.94, blue: 0.78))
            capsule(42, 7, 0, 38, Color(red: 0.98, green: 0.94, blue: 0.78))
            face(y: 18, spread: 11)
        }
    }

    private var pencilCase: some View {
        let body = Color(red: 0.72, green: 0.62, blue: 0.96)
        return ZStack {
            handsAndFeet(body, handY: 24)
            roundedRect(82, 58, 20, 0, 8, body)
            capsule(70, 7, 0, -12, Color(red: 0.58, green: 0.46, blue: 0.88))
            circle(13, 30, -12, Color(red: 0.99, green: 0.82, blue: 0.34))
            Image(systemName: "star.fill")
                .font(.system(size: 13 * u, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.85))
                .offset(x: -28 * u, y: 26 * u)
            Image(systemName: "heart.fill")
                .font(.system(size: 12 * u, weight: .bold))
                .foregroundStyle(Color(red: 0.99, green: 0.72, blue: 0.82))
                .offset(x: 28 * u, y: 28 * u)
            face(y: 12, spread: 13)
        }
    }

    // Nature

    private var mushroom: some View {
        let cap = Color(red: 0.94, green: 0.40, blue: 0.40)
        let stem = Color(red: 0.99, green: 0.93, blue: 0.82)
        return ZStack {
            handsAndFeet(stem, handY: 26)
            ellipse(52, 58, 0, 18, stem)
            ellipse(86, 54, 0, -22, cap)
            roundedRect(86, 22, 11, 0, -8, cap)
            circle(15, -26, -30, .white)
            circle(11, 4, -40, .white)
            circle(13, 28, -26, .white)
            circle(8, -6, -18, .white)
            face(y: 14, spread: 12)
        }
    }

    private var acorn: some View {
        let body = Color(red: 0.92, green: 0.70, blue: 0.44)
        let cap = Color(red: 0.58, green: 0.40, blue: 0.26)
        return ZStack {
            handsAndFeet(body, handY: 20)
            triangle(52, 46, 0, 28, body, rotation: 180)
            ellipse(64, 62, 0, 2, body)
            ellipse(72, 36, 0, -28, cap)
            capsule(8, 18, 4, -50, cap, rotation: 16)
            ForEach([-24, -12, 0, 12, 24], id: \.self) { x in
                circle(7, CGFloat(x), -26 - abs(CGFloat(x)) * 0.22, Color(red: 0.70, green: 0.52, blue: 0.36))
            }
            face(y: 6, spread: 13)
        }
    }

    private var leaf: some View {
        let body = Color(red: 0.46, green: 0.80, blue: 0.48)
        return ZStack {
            handsAndFeet(body, handY: 24)
            CharacterLeafShape().fill(body)
                .frame(width: 76 * u, height: 92 * u)
                .rotationEffect(.degrees(14))
                .offset(y: -4 * u)
            line(-14, 34, 16, -38, Color(red: 0.32, green: 0.66, blue: 0.38), width: 3.4)
            capsule(7, 20, -18, 46, Color(red: 0.52, green: 0.38, blue: 0.24), rotation: 28)
            face(y: 2, spread: 13)
        }
    }

    private var stone: some View {
        let body = Color(red: 0.72, green: 0.74, blue: 0.78)
        return ZStack {
            handsAndFeet(body, handY: 26)
            ellipse(78, 64, 0, 10, body)
            ellipse(52, 40, -10, -8, Color(red: 0.82, green: 0.84, blue: 0.88))
            ellipse(16, 10, -22, -16, Color.white.opacity(0.55), rotation: -18)
            circle(6, 26, 26, Color(red: 0.60, green: 0.62, blue: 0.68))
            circle(5, -30, 28, Color(red: 0.60, green: 0.62, blue: 0.68))
            // A tiny sprout on top.
            capsule(5, 16, 8, -30, Color(red: 0.42, green: 0.76, blue: 0.46), rotation: 10)
            ellipse(18, 11, 0, -38, Color(red: 0.52, green: 0.84, blue: 0.52), rotation: -26)
            ellipse(18, 11, 18, -40, Color(red: 0.46, green: 0.80, blue: 0.48), rotation: 26)
            face(y: 8)
        }
    }

    private var pinecone: some View {
        let body = Color(red: 0.66, green: 0.46, blue: 0.30)
        let scale = Color(red: 0.78, green: 0.58, blue: 0.38)
        return ZStack {
            handsAndFeet(body, handY: 22)
            ellipse(62, 84, 0, 4, body)
            ForEach(0..<5, id: \.self) { row in
                let y = -30 + CGFloat(row) * 17
                let spread = 12 + CGFloat(row) * 3
                ellipse(24, 17, -spread, y, scale)
                ellipse(24, 17, spread, y, scale)
                ellipse(24, 17, 0, y + 7, scale)
            }
            capsule(8, 16, 0, -48, Color(red: 0.52, green: 0.38, blue: 0.24))
            face(y: 4, spread: 12)
        }
    }

    private var shell: some View {
        let body = Color(red: 0.99, green: 0.78, blue: 0.76)
        let ridge = Color(red: 0.96, green: 0.62, blue: 0.64)
        return ZStack {
            handsAndFeet(body, handY: 28)
            ForEach(0..<7, id: \.self) { index in
                let angle = -66 + Double(index) * 22
                ellipse(30, 62,
                        CGFloat(sin(angle * .pi / 180)) * 22,
                        16 - CGFloat(cos(angle * .pi / 180)) * 22,
                        body, rotation: angle)
            }
            ForEach(0..<7, id: \.self) { index in
                let angle = -66 + Double(index) * 22
                line(0, 34,
                     CGFloat(sin(angle * .pi / 180)) * 40,
                     16 - CGFloat(cos(angle * .pi / 180)) * 40,
                     ridge, width: 3)
            }
            ellipse(34, 22, 0, 36, ridge)
            face(y: 8, spread: 13)
        }
    }
    // MARK: - Rich chibi series (7.20)
    // The sample sheet the user liked is a shaded, two-head-tall
    // mascot style. These drawings keep that roundness and density
    // in the shared code drawing, so every surface shows the same
    // character without image assets.

    private func gloss(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 16, _ h: CGFloat = 24) -> some View {
        ellipse(w, h, x, y, Color.white.opacity(0.38), rotation: -18)
    }

    private func leafyTop(_ color: Color = Color(red: 0.36, green: 0.76, blue: 0.36)) -> some View {
        ZStack {
            capsule(11, 30, -14, -46, color, rotation: -24)
            capsule(11, 34, 0, -50, color)
            capsule(11, 30, 14, -46, color, rotation: 24)
        }
    }

    private func richFlower(petal: Color, petalDark: Color, centre: Color,
                            petals: Int, petalW: CGFloat, petalH: CGFloat,
                            radius: CGFloat = 28, centreSize: CGFloat = 48) -> some View {
        let stem = Color(red: 0.34, green: 0.72, blue: 0.40)
        return ZStack {
            capsule(9, 36, 0, 34, stem)
            ellipse(26, 14, -20, 40, stem, rotation: -28)
            ellipse(26, 14, 20, 44, stem, rotation: 28)
            ellipse(19, 12, -16, 51, stem)
            ellipse(19, 12, 16, 51, stem)
            ForEach(0..<petals, id: \.self) { index in
                let angle = Double(index) / Double(petals) * 360
                ellipse(petalW + 4, petalH + 4,
                        CGFloat(sin(angle * .pi / 180)) * radius,
                        -14 - CGFloat(cos(angle * .pi / 180)) * radius,
                        petalDark, rotation: angle)
                ellipse(petalW, petalH,
                        CGFloat(sin(angle * .pi / 180)) * radius,
                        -15 - CGFloat(cos(angle * .pi / 180)) * radius,
                        petal, rotation: angle)
            }
            circle(centreSize, 0, -14, centre)
            gloss(-14, -28, 13, 18)
            face(y: -12, spread: 11)
        }
    }

    private var sakuraRich: some View {
        ZStack {
            richFlower(petal: Color(red: 0.99, green: 0.76, blue: 0.86),
                       petalDark: Color(red: 0.96, green: 0.58, blue: 0.74),
                       centre: Color(red: 1.0, green: 0.92, blue: 0.88),
                       petals: 5, petalW: 38, petalH: 42, radius: 27, centreSize: 42)
            ForEach([-12, -6, 0, 6, 12], id: \.self) { x in
                line(CGFloat(x) * 0.4, -8, CGFloat(x), -22, Color(red: 0.98, green: 0.72, blue: 0.34), width: 2.2)
                circle(4.5, CGFloat(x), -23, Color(red: 0.99, green: 0.82, blue: 0.36))
            }
        }
    }

    private var sunflowerRich: some View {
        ZStack {
            richFlower(petal: Color(red: 0.99, green: 0.78, blue: 0.24),
                       petalDark: Color(red: 0.94, green: 0.62, blue: 0.16),
                       centre: Color(red: 0.55, green: 0.36, blue: 0.20),
                       petals: 14, petalW: 24, petalH: 36, radius: 31, centreSize: 52)
            ForEach(Array([(-16, -28), (0, -34), (16, -28), (-20, -8), (20, -8), (-10, 2), (10, 2)].enumerated()), id: \.offset) { _, point in
                circle(4, CGFloat(point.0), CGFloat(point.1), Color(red: 0.38, green: 0.24, blue: 0.14))
            }
        }
    }

    private var tulipRich: some View {
        let stem = Color(red: 0.34, green: 0.72, blue: 0.40)
        let petal = Color(red: 0.98, green: 0.62, blue: 0.72)
        let dark = Color(red: 0.94, green: 0.44, blue: 0.58)
        return ZStack {
            capsule(9, 38, 0, 32, stem)
            ellipse(22, 36, -19, 36, stem, rotation: -24)
            ellipse(22, 36, 19, 36, stem, rotation: 24)
            ellipse(19, 12, -16, 51, stem)
            ellipse(19, 12, 16, 51, stem)
            ellipse(68, 72, 0, -10, dark)
            triangle(28, 34, -21, -38, dark, rotation: -12)
            triangle(30, 38, 0, -42, petal)
            triangle(28, 34, 21, -38, dark, rotation: 12)
            ellipse(62, 66, 0, -12, petal)
            ellipse(24, 48, -17, -14, Color(red: 0.99, green: 0.74, blue: 0.80))
            gloss(-20, -28, 13, 22)
            face(y: -8, spread: 13)
        }
    }

    private var dandelionRich: some View {
        richFlower(petal: Color(red: 0.99, green: 0.84, blue: 0.26),
                   petalDark: Color(red: 0.94, green: 0.68, blue: 0.14),
                   centre: Color(red: 0.98, green: 0.74, blue: 0.24),
                   petals: 18, petalW: 20, petalH: 34, radius: 30, centreSize: 46)
    }

    private var hydrangeaRich: some View {
        let stem = Color(red: 0.34, green: 0.72, blue: 0.40)
        let colors = [Color(red: 0.58, green: 0.70, blue: 0.99),
                      Color(red: 0.74, green: 0.64, blue: 0.97),
                      Color(red: 0.90, green: 0.68, blue: 0.92),
                      Color(red: 0.66, green: 0.82, blue: 0.99)]
        return ZStack {
            capsule(9, 36, 0, 34, stem)
            ellipse(28, 15, -21, 41, stem, rotation: -26)
            ellipse(28, 15, 21, 41, stem, rotation: 26)
            ellipse(19, 12, -16, 51, stem)
            ellipse(19, 12, 16, 51, stem)
            ForEach(0..<18, id: \.self) { index in
                let angle = Double(index) / 18 * 360
                let r: CGFloat = index.isMultiple(of: 2) ? 30 : 22
                circle(27, CGFloat(sin(angle * .pi / 180)) * r,
                       -14 - CGFloat(cos(angle * .pi / 180)) * r,
                       colors[index % colors.count])
            }
            circle(46, 0, -14, Color(red: 0.82, green: 0.84, blue: 1.0))
            gloss(-14, -28, 13, 18)
            face(y: -12, spread: 11)
        }
    }

    private var cosmosRich: some View {
        richFlower(petal: Color(red: 0.98, green: 0.66, blue: 0.82),
                   petalDark: Color(red: 0.94, green: 0.50, blue: 0.70),
                   centre: Color(red: 0.99, green: 0.84, blue: 0.34),
                   petals: 8, petalW: 32, petalH: 42, radius: 29, centreSize: 42)
    }

    private var rabbitRich: some View {
        let body = Color(red: 0.98, green: 0.93, blue: 0.94)
        let shade = Color(red: 0.90, green: 0.80, blue: 0.86)
        return ZStack {
            handsAndFeet(shade)
            capsule(20, 52, -18, -44, shade, rotation: -8)
            capsule(20, 52, 18, -44, shade, rotation: 8)
            capsule(17, 50, -18, -46, body, rotation: -8)
            capsule(17, 50, 18, -46, body, rotation: 8)
            capsule(8, 36, -18, -46, Color(red: 0.99, green: 0.70, blue: 0.80), rotation: -8)
            capsule(8, 36, 18, -46, Color(red: 0.99, green: 0.70, blue: 0.80), rotation: 8)
            ellipse(76, 78, 0, 9, shade)
            ellipse(72, 74, 0, 6, body)
            ellipse(42, 38, 0, 26, .white)
            gloss(-20, -16)
            face(y: 0, mouth: "tooth")
        }
    }

    private var sheepRich: some View {
        let wool = Color(red: 0.99, green: 0.97, blue: 0.94)
        let shade = Color(red: 0.90, green: 0.86, blue: 0.82)
        let faceColor = Color(red: 0.62, green: 0.50, blue: 0.46)
        return ZStack {
            handsAndFeet(shade)
            ellipse(18, 11, -36, -8, faceColor, rotation: 24)
            ellipse(18, 11, 36, -8, faceColor, rotation: -24)
            ellipse(72, 76, 0, 12, shade)
            ellipse(68, 72, 0, 9, wool)
            ForEach([-30, -18, -6, 6, 18, 30], id: \.self) { x in
                circle(27, CGFloat(x), -28 - abs(CGFloat(x)) * 0.16, wool)
            }
            ellipse(48, 52, 0, 3, faceColor)
            gloss(-14, -12, 12, 18)
            face(y: 3, ink: Color(red: 0.20, green: 0.14, blue: 0.12))
        }
    }

    private var pencilRich: some View {
        let body = Color(red: 0.99, green: 0.76, blue: 0.28)
        let dark = Color(red: 0.94, green: 0.60, blue: 0.18)
        return ZStack {
            handsAndFeet(dark, handY: 18)
            triangle(50, 40, 0, -40, Color(red: 0.92, green: 0.76, blue: 0.52))
            triangle(46, 36, 0, -41, Color(red: 0.98, green: 0.87, blue: 0.66))
            triangle(17, 17, 0, -48, Color(red: 0.28, green: 0.26, blue: 0.30))
            roundedRect(50, 78, 8, 0, 9, dark)
            roundedRect(46, 74, 7, 0, 7, body)
            capsule(9, 68, -14, 8, dark)
            capsule(9, 68, 14, 8, dark)
            gloss(-8, -12, 10, 30)
            roundedRect(46, 16, 6, 0, 47, Color(red: 0.99, green: 0.68, blue: 0.78))
            face(y: 5, spread: 11)
        }
    }

    private var eraserRich: some View {
        let sleeve = Color(red: 0.42, green: 0.68, blue: 0.99)
        return ZStack {
            handsAndFeet(sleeve, handY: 22)
            roundedRect(80, 68, 16, 0, 5, Color(red: 0.82, green: 0.88, blue: 0.96))
            roundedRect(76, 64, 15, 0, 2, .white)
            roundedRect(76, 30, 13, 0, -15, Color(red: 0.99, green: 0.68, blue: 0.78))
            roundedRect(76, 42, 12, 0, 17, sleeve)
            gloss(-22, -18, 14, 22)
            face(y: 15, spread: 13)
        }
    }

    private var crayonRich: some View {
        let body = Color(red: 0.98, green: 0.44, blue: 0.42)
        let dark = Color(red: 0.88, green: 0.32, blue: 0.34)
        return ZStack {
            handsAndFeet(dark, handY: 18)
            triangle(46, 42, 0, -39, dark)
            triangle(42, 38, 0, -40, body)
            roundedRect(48, 80, 9, 0, 11, dark)
            roundedRect(44, 76, 8, 0, 9, body)
            roundedRect(44, 36, 6, 0, 23, dark)
            capsule(44, 8, 0, 5, Color(red: 0.98, green: 0.90, blue: 0.74))
            capsule(44, 8, 0, 40, Color(red: 0.98, green: 0.90, blue: 0.74))
            gloss(-9, -10, 10, 30)
            face(y: 19, spread: 11)
        }
    }

    private var scissors: some View {
        let handle = Color(red: 0.42, green: 0.70, blue: 0.99)
        let blade = Color(red: 0.86, green: 0.88, blue: 0.92)
        return ZStack {
            ellipse(19, 12, -17, 51, handle)
            ellipse(19, 12, 17, 51, handle)
            triangle(30, 76, -15, 8, blade, rotation: 18)
            triangle(30, 76, 15, 8, blade, rotation: -18)
            circle(11, 0, -2, Color(red: 0.62, green: 0.66, blue: 0.72))
            ellipse(34, 42, -22, -38, handle, rotation: -16)
            ellipse(34, 42, 22, -38, handle, rotation: 16)
            ellipse(18, 27, -22, -38, .white, rotation: -16)
            ellipse(18, 27, 22, -38, .white, rotation: 16)
            gloss(-12, 18, 9, 24)
            face(y: 18, spread: 11)
        }
    }

    private var glue: some View {
        let body = Color(red: 0.98, green: 0.96, blue: 0.90)
        let label = Color(red: 0.42, green: 0.76, blue: 0.96)
        return ZStack {
            handsAndFeet(label, handY: 22)
            triangle(34, 30, 0, -42, Color(red: 0.99, green: 0.62, blue: 0.42))
            roundedRect(34, 18, 7, 0, -27, Color(red: 0.94, green: 0.48, blue: 0.34))
            roundedRect(66, 72, 16, 0, 12, Color(red: 0.88, green: 0.86, blue: 0.80))
            roundedRect(62, 68, 15, 0, 9, body)
            roundedRect(62, 38, 12, 0, 22, label)
            gloss(-18, -8, 13, 26)
            face(y: 18, spread: 12)
        }
    }

    private var ruler: some View {
        let body = Color(red: 0.99, green: 0.84, blue: 0.48)
        let dark = Color(red: 0.92, green: 0.68, blue: 0.30)
        return ZStack {
            handsAndFeet(dark, handY: 22)
            roundedRect(58, 92, 10, 0, 2, dark)
            roundedRect(54, 88, 9, 0, 0, body)
            ForEach(0..<7, id: \.self) { index in
                let y = -36 + CGFloat(index) * 12
                line(-27, y, index.isMultiple(of: 2) ? -12 : -18, y,
                     Color(red: 0.62, green: 0.44, blue: 0.22), width: 2.6)
            }
            gloss(-8, -18, 11, 30)
            face(x: 6, y: 8, spread: 11)
        }
    }

    // Vegetables

    private var carrot: some View {
        let body = Color(red: 0.99, green: 0.58, blue: 0.24)
        let dark = Color(red: 0.94, green: 0.46, blue: 0.18)
        return ZStack {
            handsAndFeet(dark, handY: 12, footY: 50)
            leafyTop()
            triangle(66, 74, 0, 22, dark, rotation: 180)
            ellipse(70, 66, 0, -8, body)
            triangle(58, 66, 0, 24, body, rotation: 180)
            line(-20, 14, -4, 14, dark, width: 3)
            line(8, 30, 22, 30, dark, width: 3)
            gloss(-18, -18, 14, 24)
            face(y: -6)
        }
    }

    private var daikon: some View {
        let body = Color(red: 0.98, green: 0.98, blue: 0.94)
        let shade = Color(red: 0.86, green: 0.92, blue: 0.88)
        return ZStack {
            handsAndFeet(shade, handY: 14, footY: 50)
            leafyTop()
            triangle(62, 72, 0, 24, shade, rotation: 180)
            ellipse(68, 64, 0, -8, body)
            triangle(54, 64, 0, 26, body, rotation: 180)
            ellipse(30, 22, 0, -30, Color(red: 0.82, green: 0.94, blue: 0.78))
            gloss(-18, -16, 14, 24)
            face(y: -4)
        }
    }

    private var pumpkin: some View {
        let body = Color(red: 0.99, green: 0.62, blue: 0.22)
        let dark = Color(red: 0.92, green: 0.48, blue: 0.16)
        return ZStack {
            handsAndFeet(dark, handY: 18)
            capsule(10, 24, 2, -44, Color(red: 0.42, green: 0.68, blue: 0.34), rotation: 18)
            ellipse(28, 16, 20, -42, Color(red: 0.46, green: 0.78, blue: 0.40), rotation: -20)
            ellipse(84, 76, 0, 6, dark)
            ellipse(80, 72, 0, 3, body)
            capsule(8, 62, -26, 4, dark)
            capsule(8, 68, 0, 4, dark)
            capsule(8, 62, 26, 4, dark)
            gloss(-24, -18, 15, 24)
            face(y: 2)
        }
    }

    private var corn: some View {
        let body = Color(red: 0.99, green: 0.82, blue: 0.30)
        let dark = Color(red: 0.94, green: 0.66, blue: 0.18)
        let husk = Color(red: 0.44, green: 0.78, blue: 0.42)
        return ZStack {
            handsAndFeet(husk, handY: 24)
            ellipse(30, 66, -30, 18, husk, rotation: -20)
            ellipse(30, 66, 30, 18, husk, rotation: 20)
            ellipse(62, 88, 0, 0, dark)
            ellipse(58, 84, 0, -3, body)
            ForEach(0..<5, id: \.self) { row in
                ForEach(0..<4, id: \.self) { col in
                    circle(9, -18 + CGFloat(col) * 12, -32 + CGFloat(row) * 15,
                           (row + col).isMultiple(of: 2) ? Color(red: 1.0, green: 0.90, blue: 0.46) : dark)
                }
            }
            gloss(-16, -24, 12, 24)
            face(y: 8, spread: 12)
        }
    }

    private var broccoli: some View {
        let floret = Color(red: 0.30, green: 0.68, blue: 0.36)
        let light = Color(red: 0.46, green: 0.82, blue: 0.46)
        let stem = Color(red: 0.72, green: 0.90, blue: 0.58)
        return ZStack {
            handsAndFeet(stem, handY: 28)
            roundedRect(44, 52, 14, 0, 24, stem)
            ForEach(Array([(-30, -22), (-16, -38), (2, -44), (20, -38), (32, -20), (-24, -6), (24, -6), (0, -22)].enumerated()), id: \.offset) { index, point in
                circle(38, CGFloat(point.0), CGFloat(point.1), index.isMultiple(of: 2) ? floret : light)
            }
            gloss(-20, -34, 14, 20)
            face(y: 20, spread: 11)
        }
    }

    private var eggplant: some View {
        let body = Color(red: 0.48, green: 0.34, blue: 0.78)
        let dark = Color(red: 0.38, green: 0.26, blue: 0.66)
        let cap = Color(red: 0.40, green: 0.76, blue: 0.42)
        return ZStack {
            handsAndFeet(dark, handY: 20)
            capsule(9, 22, 4, -48, cap, rotation: 16)
            ellipse(72, 84, 0, 8, dark)
            ellipse(68, 80, 0, 5, body)
            triangle(30, 24, -20, -34, cap, rotation: -18)
            triangle(32, 26, 0, -38, cap)
            triangle(30, 24, 20, -34, cap, rotation: 18)
            gloss(-20, -12, 15, 28)
            face(y: 6)
        }
    }

    // Zodiac

    private func animalBody(_ body: Color, _ shade: Color, belly: Color? = nil) -> some View {
        ZStack {
            handsAndFeet(shade)
            ellipse(78, 80, 0, 6, shade)
            ellipse(74, 76, 0, 3, body)
            if let belly {
                ellipse(44, 40, 0, 24, belly)
            }
            gloss(-21, -18)
        }
    }

    private var mouse: some View {
        let body = Color(red: 0.78, green: 0.78, blue: 0.82)
        let shade = Color(red: 0.64, green: 0.64, blue: 0.70)
        return ZStack {
            capsule(8, 42, 42, 24, Color(red: 0.98, green: 0.70, blue: 0.76), rotation: -28)
            circle(34, -30, -34, shade)
            circle(34, 30, -34, shade)
            circle(30, -30, -35, body)
            circle(30, 30, -35, body)
            circle(18, -30, -35, Color(red: 0.99, green: 0.74, blue: 0.82))
            circle(18, 30, -35, Color(red: 0.99, green: 0.74, blue: 0.82))
            animalBody(body, shade, belly: .white)
            face(y: -2, spread: 14)
            ellipse(9, 7, 0, 8, Color(red: 0.96, green: 0.54, blue: 0.64))
        }
    }

    private var cow: some View {
        let body = Color(red: 0.99, green: 0.97, blue: 0.94)
        let patch = Color(red: 0.66, green: 0.46, blue: 0.32)
        return ZStack {
            triangle(20, 24, -24, -42, Color(red: 0.92, green: 0.78, blue: 0.58), rotation: -18)
            triangle(20, 24, 24, -42, Color(red: 0.92, green: 0.78, blue: 0.58), rotation: 18)
            ellipse(20, 12, -38, -22, body, rotation: 24)
            ellipse(20, 12, 38, -22, body, rotation: -24)
            animalBody(body, Color(red: 0.88, green: 0.84, blue: 0.80))
            ellipse(34, 28, -24, -24, patch)
            ellipse(30, 36, 28, 18, patch)
            ellipse(48, 32, 0, 16, Color(red: 0.99, green: 0.80, blue: 0.80))
            circle(6, -11, 16, Color(red: 0.72, green: 0.44, blue: 0.48))
            circle(6, 11, 16, Color(red: 0.72, green: 0.44, blue: 0.48))
            face(y: -10)
        }
    }

    private var tiger: some View {
        let body = Color(red: 0.99, green: 0.64, blue: 0.28)
        let stripe = Color(red: 0.34, green: 0.24, blue: 0.20)
        return ZStack {
            capsule(13, 44, 41, 20, body, rotation: -18)
            capsule(13, 15, 47, 2, stripe, rotation: -18)
            circle(28, -28, -34, body)
            circle(28, 28, -34, body)
            circle(14, -28, -34, Color(red: 0.99, green: 0.78, blue: 0.66))
            circle(14, 28, -34, Color(red: 0.99, green: 0.78, blue: 0.66))
            animalBody(body, Color(red: 0.92, green: 0.52, blue: 0.20), belly: Color(red: 1.0, green: 0.95, blue: 0.86))
            capsule(6, 16, -12, -30, stripe, rotation: -10)
            capsule(6, 18, 0, -32, stripe)
            capsule(6, 16, 12, -30, stripe, rotation: 10)
            capsule(16, 6, -32, -8, stripe, rotation: 18)
            capsule(16, 6, 32, -8, stripe, rotation: -18)
            face(y: -4, mouth: "omega")
        }
    }

    private var dragon: some View {
        let body = Color(red: 0.48, green: 0.84, blue: 0.54)
        let dark = Color(red: 0.34, green: 0.70, blue: 0.44)
        let horn = Color(red: 0.99, green: 0.84, blue: 0.42)
        return ZStack {
            ellipse(34, 24, -40, 4, dark, rotation: -28)
            ellipse(34, 24, 40, 4, dark, rotation: 28)
            capsule(12, 42, 42, 28, body, rotation: -32)
            triangle(18, 28, -20, -44, horn, rotation: -18)
            triangle(18, 28, 20, -44, horn, rotation: 18)
            animalBody(body, dark, belly: Color(red: 0.98, green: 0.94, blue: 0.72))
            ellipse(42, 28, 0, 12, Color(red: 0.82, green: 0.96, blue: 0.78))
            circle(5, -9, 10, dark)
            circle(5, 9, 10, dark)
            face(y: -12)
        }
    }

    private var snake: some View {
        let body = Color(red: 0.52, green: 0.84, blue: 0.52)
        let dark = Color(red: 0.38, green: 0.70, blue: 0.42)
        return ZStack {
            ellipse(82, 34, 0, 38, dark)
            ellipse(78, 30, 0, 35, body)
            ellipse(58, 28, 0, 22, Color(red: 0.68, green: 0.90, blue: 0.58))
            ellipse(58, 66, 0, -12, dark)
            ellipse(54, 62, 0, -15, body)
            ellipse(34, 42, 0, 2, Color(red: 0.94, green: 0.98, blue: 0.82))
            gloss(-15, -30, 12, 22)
            face(y: -18, spread: 12)
            line(0, -2, 0, 8, Color(red: 0.94, green: 0.42, blue: 0.48), width: 3)
            line(0, 8, -6, 14, Color(red: 0.94, green: 0.42, blue: 0.48), width: 3)
            line(0, 8, 6, 14, Color(red: 0.94, green: 0.42, blue: 0.48), width: 3)
        }
    }

    private var horse: some View {
        let body = Color(red: 0.82, green: 0.60, blue: 0.42)
        let mane = Color(red: 0.48, green: 0.32, blue: 0.24)
        return ZStack {
            triangle(22, 34, -22, -42, body, rotation: -12)
            triangle(22, 34, 22, -42, body, rotation: 12)
            ellipse(34, 70, 30, -12, mane, rotation: 16)
            animalBody(body, Color(red: 0.70, green: 0.48, blue: 0.32))
            ellipse(30, 58, -8, -24, mane, rotation: -12)
            ellipse(46, 38, 0, 18, Color(red: 0.96, green: 0.82, blue: 0.68))
            circle(6, -11, 20, mane)
            circle(6, 11, 20, mane)
            face(y: -10)
        }
    }

    private var monkey: some View {
        let body = Color(red: 0.72, green: 0.52, blue: 0.38)
        let faceColor = Color(red: 0.99, green: 0.86, blue: 0.70)
        return ZStack {
            capsule(9, 46, 43, 18, body, rotation: -24)
            circle(28, -34, -16, body)
            circle(28, 34, -16, body)
            circle(15, -34, -16, faceColor)
            circle(15, 34, -16, faceColor)
            animalBody(body, Color(red: 0.60, green: 0.42, blue: 0.30), belly: faceColor)
            ellipse(58, 52, 0, -10, faceColor)
            ellipse(30, 24, 0, 6, Color(red: 0.99, green: 0.78, blue: 0.62))
            face(y: -12)
        }
    }

    private var rooster: some View {
        let body = Color(red: 0.99, green: 0.96, blue: 0.90)
        let red = Color(red: 0.94, green: 0.36, blue: 0.38)
        return ZStack {
            ellipse(22, 48, -38, -6, Color(red: 0.42, green: 0.70, blue: 0.90), rotation: -28)
            ellipse(22, 54, 38, -10, Color(red: 0.52, green: 0.84, blue: 0.58), rotation: 28)
            animalBody(body, Color(red: 0.88, green: 0.84, blue: 0.78), belly: .white)
            circle(20, -12, -42, red)
            circle(24, 2, -48, red)
            circle(20, 16, -42, red)
            ellipse(14, 22, -10, 12, red)
            ellipse(14, 22, 10, 12, red)
            face(y: -12, mouth: "beak")
        }
    }

    private var dog: some View {
        let body = Color(red: 0.92, green: 0.72, blue: 0.50)
        let ear = Color(red: 0.62, green: 0.42, blue: 0.30)
        return ZStack {
            capsule(13, 40, 41, 22, body, rotation: -24)
            ellipse(24, 48, -36, -18, ear, rotation: 18)
            ellipse(24, 48, 36, -18, ear, rotation: -18)
            animalBody(body, Color(red: 0.80, green: 0.58, blue: 0.38), belly: Color(red: 1.0, green: 0.95, blue: 0.86))
            ellipse(34, 28, -22, -24, ear)
            ellipse(44, 34, 0, 14, Color(red: 1.0, green: 0.95, blue: 0.86))
            ellipse(13, 10, 0, 8, Color(red: 0.30, green: 0.20, blue: 0.16))
            face(y: -10)
        }
    }

    private var boar: some View {
        let body = Color(red: 0.62, green: 0.50, blue: 0.46)
        let dark = Color(red: 0.48, green: 0.38, blue: 0.34)
        return ZStack {
            triangle(24, 30, -26, -38, body, rotation: -14)
            triangle(24, 30, 26, -38, body, rotation: 14)
            animalBody(body, dark, belly: Color(red: 0.86, green: 0.76, blue: 0.68))
            ellipse(52, 38, 0, 14, Color(red: 0.92, green: 0.72, blue: 0.68))
            circle(7, -12, 14, dark)
            circle(7, 12, 14, dark)
            triangle(14, 20, -28, 8, .white, rotation: -18)
            triangle(14, 20, 28, 8, .white, rotation: 18)
            ForEach([-18, -6, 6, 18], id: \.self) { x in
                capsule(6, 18, CGFloat(x), -42, dark, rotation: Double(x) * 0.6)
            }
            face(y: -12)
        }
    }

    // Bread

    private func breadBase(_ body: Color, _ dark: Color) -> some View {
        ZStack {
            handsAndFeet(dark, handY: 20)
            ellipse(82, 76, 0, 6, dark)
            ellipse(78, 72, 0, 3, body)
            gloss(-22, -18)
        }
    }

    private var shokupan: some View {
        let crust = Color(red: 0.88, green: 0.58, blue: 0.32)
        return ZStack {
            handsAndFeet(crust, handY: 22)
            roundedRect(78, 80, 24, 0, 2, crust)
            roundedRect(66, 68, 20, 0, 4, Color(red: 1.0, green: 0.96, blue: 0.88))
            gloss(-20, -20, 14, 24)
            face(y: 2)
        }
    }

    private var croissant: some View {
        let body = Color(red: 0.92, green: 0.64, blue: 0.34)
        let dark = Color(red: 0.80, green: 0.48, blue: 0.22)
        return ZStack {
            handsAndFeet(dark, handY: 24)
            ellipse(42, 58, -32, 8, body, rotation: 28)
            ellipse(42, 58, 32, 8, body, rotation: -28)
            ellipse(64, 72, 0, 0, dark)
            ellipse(60, 68, 0, -3, body)
            capsule(8, 54, -18, 0, dark, rotation: 18)
            capsule(8, 58, 0, -2, dark)
            capsule(8, 54, 18, 0, dark, rotation: -18)
            gloss(-18, -22, 13, 22)
            face(y: 4, spread: 12)
        }
    }

    private var melonpan: some View {
        let body = Color(red: 0.98, green: 0.82, blue: 0.48)
        let dark = Color(red: 0.90, green: 0.68, blue: 0.32)
        return ZStack {
            breadBase(body, dark)
            ForEach([-24, -8, 8, 24], id: \.self) { x in
                line(CGFloat(x) - 18, -34, CGFloat(x) + 18, 38, dark, width: 3)
                line(CGFloat(x) + 18, -34, CGFloat(x) - 18, 38, dark, width: 3)
            }
            face(y: 4)
        }
    }

    private var anpan: some View {
        let body = Color(red: 0.90, green: 0.62, blue: 0.36)
        return ZStack {
            breadBase(body, Color(red: 0.78, green: 0.48, blue: 0.24))
            circle(24, 0, -30, Color(red: 0.42, green: 0.24, blue: 0.18))
            ForEach(Array([(-6, -36), (6, -34), (0, -26)].enumerated()), id: \.offset) { _, point in
                ellipse(5, 8, CGFloat(point.0), CGFloat(point.1), Color(red: 0.98, green: 0.90, blue: 0.72), rotation: 24)
            }
            face(y: 8)
        }
    }

    private var koppepan: some View {
        let body = Color(red: 0.94, green: 0.72, blue: 0.44)
        return ZStack {
            handsAndFeet(Color(red: 0.82, green: 0.56, blue: 0.30), handY: 24)
            ellipse(90, 62, 0, 8, Color(red: 0.82, green: 0.56, blue: 0.30))
            ellipse(86, 58, 0, 5, body)
            capsule(62, 8, 0, -16, Color(red: 0.82, green: 0.56, blue: 0.30))
            gloss(-24, -10, 16, 18)
            face(y: 8)
        }
    }

    private var donut: some View {
        let dough = Color(red: 0.92, green: 0.66, blue: 0.38)
        let icing = Color(red: 0.99, green: 0.62, blue: 0.78)
        return ZStack {
            handsAndFeet(dough, handY: 22)
            circle(82, 0, 4, dough)
            circle(78, 0, 0, icing)
            ForEach(0..<14, id: \.self) { index in
                let angle = Double(index) / 14 * 360
                capsule(10, 4,
                        CGFloat(sin(angle * .pi / 180)) * 29,
                        -2 - CGFloat(cos(angle * .pi / 180)) * 29,
                        [Color.white, Color.yellow, Color.cyan, Color.green][index % 4],
                        rotation: angle + 35)
            }
            circle(30, 0, 0, Color(red: 0.99, green: 0.94, blue: 0.88))
            gloss(-24, -24, 14, 20)
            face(y: 24, spread: 12)
        }
    }

    // Fish

    private func fishBody(_ body: Color, _ dark: Color, belly: Color? = nil) -> some View {
        ZStack {
            handsAndFeet(dark, handY: 24)
            triangle(36, 52, 42, 2, dark, rotation: 90)
            ellipse(84, 72, -4, 4, dark)
            ellipse(80, 68, -6, 1, body)
            if let belly {
                ellipse(58, 36, -8, 20, belly)
            }
            ellipse(24, 16, 12, 18, dark, rotation: -24)
            gloss(-28, -18)
        }
    }

    private var goldfish: some View {
        let body = Color(red: 0.99, green: 0.62, blue: 0.28)
        let dark = Color(red: 0.94, green: 0.48, blue: 0.20)
        return ZStack {
            ellipse(34, 58, 38, -2, Color(red: 0.99, green: 0.72, blue: 0.36), rotation: -18)
            ellipse(30, 24, 2, -38, dark, rotation: -12)
            fishBody(body, dark, belly: Color(red: 1.0, green: 0.86, blue: 0.62))
            face(x: -10, y: 0, spread: 13)
        }
    }

    private var octopus: some View {
        let body = Color(red: 0.98, green: 0.56, blue: 0.56)
        let dark = Color(red: 0.92, green: 0.42, blue: 0.46)
        return ZStack {
            ForEach([-32, -20, -7, 7, 20, 32], id: \.self) { x in
                capsule(15, 34, CGFloat(x), 38, dark, rotation: Double(x) * 0.45)
            }
            ellipse(80, 78, 0, -2, dark)
            ellipse(76, 74, 0, -5, body)
            gloss(-22, -28)
            face(y: -2)
        }
    }

    private var squid: some View {
        let body = Color(red: 0.86, green: 0.78, blue: 0.98)
        let dark = Color(red: 0.72, green: 0.62, blue: 0.92)
        return ZStack {
            ForEach([-28, -17, -6, 6, 17, 28], id: \.self) { x in
                capsule(13, 32, CGFloat(x), 40, dark, rotation: Double(x) * 0.5)
            }
            triangle(62, 54, 0, -28, dark)
            ellipse(66, 72, 0, 8, dark)
            ellipse(62, 68, 0, 5, body)
            gloss(-18, -18)
            face(y: 8, spread: 12)
        }
    }

    private var jellyfish: some View {
        let body = Color(red: 0.78, green: 0.86, blue: 1.0)
        let dark = Color(red: 0.62, green: 0.74, blue: 0.98)
        return ZStack {
            ForEach([-30, -18, -6, 6, 18, 30], id: \.self) { x in
                capsule(10, 42, CGFloat(x), 36, dark, rotation: Double(x) * 0.35)
            }
            ellipse(84, 70, 0, -8, dark)
            ellipse(80, 66, 0, -11, body)
            roundedRect(80, 22, 11, 0, 16, body)
            gloss(-24, -28, 15, 24)
            face(y: -8)
        }
    }

    private var whale: some View {
        let body = Color(red: 0.42, green: 0.72, blue: 0.99)
        let dark = Color(red: 0.30, green: 0.58, blue: 0.90)
        return ZStack {
            capsule(7, 24, -8, -52, body, rotation: -24)
            capsule(7, 28, 2, -54, body)
            capsule(7, 24, 12, -52, body, rotation: 24)
            fishBody(body, dark, belly: Color(red: 0.90, green: 0.96, blue: 1.0))
            face(x: -12, y: -2, spread: 13)
        }
    }

    private var whaleShark: some View {
        let body = Color(red: 0.52, green: 0.68, blue: 0.84)
        let dark = Color(red: 0.40, green: 0.56, blue: 0.74)
        return ZStack {
            triangle(30, 34, 18, -38, dark, rotation: 12)
            fishBody(body, dark, belly: .white)
            ForEach(Array([(-30, -24), (-12, -32), (8, -28), (24, -16), (-34, -4), (18, 2), (32, 12), (-4, -12)].enumerated()), id: \.offset) { _, point in
                circle(6, CGFloat(point.0), CGFloat(point.1), Color.white.opacity(0.9))
            }
            face(x: -14, y: 0, spread: 13)
        }
    }

    // Vehicles (front view, face on the windshield)

    private func vehicle(body: Color, dark: Color, accent: Color) -> some View {
        ZStack {
            circle(24, -28, 42, Color(red: 0.24, green: 0.24, blue: 0.28))
            circle(24, 28, 42, Color(red: 0.24, green: 0.24, blue: 0.28))
            circle(11, -28, 42, Color(red: 0.82, green: 0.84, blue: 0.88))
            circle(11, 28, 42, Color(red: 0.82, green: 0.84, blue: 0.88))
            roundedRect(88, 66, 20, 0, 8, dark)
            roundedRect(84, 62, 18, 0, 5, body)
            roundedRect(62, 34, 14, 0, -12, Color(red: 0.82, green: 0.93, blue: 0.99))
            gloss(-20, -20, 13, 20)
            circle(13, -32, 24, Color(red: 1.0, green: 0.90, blue: 0.52))
            circle(13, 32, 24, Color(red: 1.0, green: 0.90, blue: 0.52))
            roundedRect(34, 12, 6, 0, 30, accent)
            face(y: -8, spread: 13)
        }
    }

    private var policeCar: some View {
        ZStack {
            vehicle(body: .white, dark: Color(red: 0.30, green: 0.32, blue: 0.38),
                    accent: Color(red: 0.30, green: 0.32, blue: 0.38))
            roundedRect(24, 14, 6, -13, -34, Color(red: 0.94, green: 0.36, blue: 0.38))
            roundedRect(24, 14, 6, 13, -34, Color(red: 0.36, green: 0.56, blue: 0.99))
            capsule(84, 10, 0, 14, Color(red: 0.30, green: 0.32, blue: 0.38))
        }
    }

    private var fireTruck: some View {
        ZStack {
            vehicle(body: Color(red: 0.94, green: 0.36, blue: 0.34),
                    dark: Color(red: 0.82, green: 0.26, blue: 0.26),
                    accent: Color(red: 0.99, green: 0.84, blue: 0.42))
            roundedRect(58, 13, 6, 0, -36, Color(red: 0.78, green: 0.80, blue: 0.84))
            ForEach([-22, -11, 0, 11, 22], id: \.self) { x in
                capsule(5, 12, CGFloat(x), -36, Color(red: 0.58, green: 0.60, blue: 0.66))
            }
            circle(12, 0, -24, Color(red: 0.99, green: 0.62, blue: 0.30))
        }
    }

    private var bus: some View {
        ZStack {
            vehicle(body: Color(red: 0.62, green: 0.82, blue: 0.98),
                    dark: Color(red: 0.42, green: 0.66, blue: 0.90),
                    accent: Color(red: 0.99, green: 0.84, blue: 0.42))
            roundedRect(44, 13, 6, 0, -36, Color(red: 0.30, green: 0.38, blue: 0.48))
            capsule(84, 9, 0, 15, Color(red: 0.99, green: 0.84, blue: 0.42))
        }
    }

    private var taxi: some View {
        ZStack {
            vehicle(body: Color(red: 0.99, green: 0.80, blue: 0.28),
                    dark: Color(red: 0.92, green: 0.66, blue: 0.18),
                    accent: Color(red: 0.30, green: 0.30, blue: 0.34))
            roundedRect(30, 16, 6, 0, -35, .white)
            ForEach([-9, 0, 9], id: \.self) { x in
                roundedRect(8, 8, 2, CGFloat(x), -35, Color(red: 0.30, green: 0.30, blue: 0.34))
            }
            ForEach([-30, -18, -6, 6, 18, 30], id: \.self) { x in
                roundedRect(10, 10, 2, CGFloat(x), 14, Color(red: 0.30, green: 0.30, blue: 0.34))
            }
        }
    }

    private var truck: some View {
        ZStack {
            roundedRect(52, 58, 12, 22, -8, Color(red: 0.94, green: 0.96, blue: 0.98))
            roundedRect(52, 58, 12, 22, -11, .white)
            vehicle(body: Color(red: 0.52, green: 0.84, blue: 0.62),
                    dark: Color(red: 0.36, green: 0.70, blue: 0.48),
                    accent: Color(red: 0.30, green: 0.42, blue: 0.36))
            Image(systemName: "leaf.fill")
                .font(.system(size: 20 * u, weight: .bold))
                .foregroundStyle(Color(red: 0.42, green: 0.78, blue: 0.48))
                .offset(x: 24 * u, y: -12 * u)
        }
    }

    private var train: some View {
        ZStack {
            vehicle(body: Color(red: 0.94, green: 0.96, blue: 0.98),
                    dark: Color(red: 0.62, green: 0.70, blue: 0.80),
                    accent: Color(red: 0.42, green: 0.70, blue: 0.96))
            roundedRect(52, 14, 7, 0, -36, Color(red: 0.42, green: 0.70, blue: 0.96))
            capsule(84, 10, 0, 14, Color(red: 0.42, green: 0.70, blue: 0.96))
            line(-34, 54, -18, 44, Color(red: 0.55, green: 0.58, blue: 0.64), width: 4)
            line(34, 54, 18, 44, Color(red: 0.55, green: 0.58, blue: 0.64), width: 4)
        }
    }

}

// MARK: - Shapes

struct CharacterTriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct CharacterStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.55
        for index in 0..<10 {
            let radius = index.isMultiple(of: 2) ? outer : inner
            let angle = -Double.pi / 2 + Double(index) * .pi / 5
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius,
                                y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

struct CharacterCrescentShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        let cut = CGRect(x: rect.minX + rect.width * 0.38,
                         y: rect.minY - rect.height * 0.06,
                         width: rect.width * 0.92,
                         height: rect.height * 1.02)
        path.addEllipse(in: cut)
        return path
    }
}

struct CharacterTeardropShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.68),
                      control1: CGPoint(x: rect.midX + rect.width * 0.10, y: rect.minY + rect.height * 0.34),
                      control2: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.48))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.68),
                    radius: rect.width / 2,
                    startAngle: .degrees(0), endAngle: .degrees(180),
                    clockwise: false)
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                      control1: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.48),
                      control2: CGPoint(x: rect.midX - rect.width * 0.10, y: rect.minY + rect.height * 0.34))
        path.closeSubpath()
        return path
    }
}

struct CharacterLeafShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.30),
                      control2: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.72))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                      control1: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.72),
                      control2: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.30))
        path.closeSubpath()
        return path
    }
}
