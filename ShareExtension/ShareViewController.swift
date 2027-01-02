import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share extension: adds one shared http/https URL as a site.
/// The entry lands in the App Group inbox; the app imports it the
/// next time it opens (or right away if it is already open and
/// comes to the foreground).
final class ShareViewController: UIViewController {
    private var didHandle = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = "毎日ちょっとずつ"
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        Task { await handleShare() }
    }

    @MainActor
    private func handleShare() async {
        guard !didHandle else { return }
        didHandle = true

        guard let shared = await extractSharedURL() else {
            showMessageAndClose("対応していないURLです。httpとhttpsのURLだけ追加できます。")
            return
        }
        let url = shared.url
        guard ShareSiteStore.isSupportedScheme(url) else {
            showMessageAndClose("対応していないURLです。httpとhttpsのURLだけ追加できます。")
            return
        }
        guard ShareSiteStore.isAvailable else {
            showMessageAndClose("共有不可。共有先に保存できませんでした。アプリの署名を確認してください。")
            return
        }

        let catalog = ShareSiteStore.loadCatalog()
        // Face ID lock: authenticate before anything is revealed
        // (duplicate check, confirmation screen) or added. The
        // shared lock config is the fallback when the catalog
        // predates the lock setting.
        let lockEnabled = catalog?.lockEnabled
            ?? AppLockStore.loadSharedConfig().enabled
        if lockEnabled {
            let authenticated = await AppLockStore.authenticate(
                reason: "共有シートからサイトを追加します")
            guard authenticated else {
                showMessageAndClose("認証できなかったため、追加しませんでした。")
                return
            }
        }
        let normalized = ShareSiteStore.normalizedURLString(url.absoluteString)
        let knownURLs = (catalog?.urls ?? []) + ShareSiteStore.loadInbox().map(\.urlString)
        if knownURLs.contains(where: { ShareSiteStore.normalizedURLString($0) == normalized }) {
            showMessageAndClose("このサイトは既にあります。")
            return
        }

        let fallbackTitle = url.host ?? url.absoluteString
        let title = shared.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialTitle = (title?.isEmpty == false) ? title! : fallbackTitle

        // The starting tags follow the site / novel
        // default tags in the catalog; an older
        // catalog keeps the old tagless start.
        let initialTags = catalog?.initialTags(
            urlString: url.absoluteString) ?? []
        if catalog?.confirmation == true {
            showConfirmation(
                title: initialTitle,
                urlString: url.absoluteString,
                tags: catalog?.tags ?? [],
                initialTags: initialTags
            )
        } else {
            appendAndClose(title: initialTitle, urlString: url.absoluteString, tags: initialTags)
        }
    }

    private struct SharedURL {
        var url: URL
        var title: String?
    }

    private func extractSharedURL() async -> SharedURL? {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            return nil
        }
        for item in items {
            let itemTitle = item.attributedContentText?.string
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let loaded = try? await provider.loadItem(
                        forTypeIdentifier: UTType.url.identifier, options: nil),
                       let url = loaded as? URL {
                        return SharedURL(url: url, title: itemTitle ?? provider.suggestedName)
                    }
                }
            }
        }
        return nil
    }

    @MainActor
    private func showConfirmation(title: String, urlString: String, tags: [String], initialTags: [String]) {
        let form = ShareConfirmationView(
            title: title,
            urlString: urlString,
            availableTags: tags,
            selectedTags: Set(initialTags),
            onAdd: { [weak self] editedTitle, selectedTags in
                self?.appendAndClose(title: editedTitle, urlString: urlString, tags: selectedTags)
            },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(
                    withError: NSError(domain: NSCocoaErrorDomain,
                                       code: NSUserCancelledError))
            }
        )
        let host = UIHostingController(rootView: form)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [UIView.AutoresizingMask.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    @MainActor
    private func appendAndClose(title: String, urlString: String, tags: [String]) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = ShareSiteInboxEntry(
            id: UUID(),
            title: trimmed.isEmpty ? (URL(string: urlString)?.host ?? urlString) : trimmed,
            urlString: urlString,
            tags: tags,
            createdAt: Date()
        )
        guard ShareSiteStore.appendToInbox(entry) else {
            showMessageAndClose("共有不可。共有先に保存できませんでした。アプリの署名を確認してください。")
            return
        }
        showMessageAndClose("追加しました。", autoClose: true)
    }

    @MainActor
    private func showMessageAndClose(_ message: String, autoClose: Bool = false) {
        if autoClose {
            let label = UILabel()
            label.text = message
            label.font = .preferredFont(forTextStyle: .body)
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 36)
            ])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        present(alert, animated: true)
    }
}

private struct ShareConfirmationView: View {
    @State var title: String
    let urlString: String
    let availableTags: [String]
    @State var selectedTags: Set<String>
    let onAdd: (String, [String]) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("タイトル") {
                    TextField("タイトル", text: $title)
                }
                Section {
                    Text(urlString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    Text("URL")
                } footer: {
                    Text("このURLは基準ページURLとして登録されます。目次ページを共有した場合は、登録後にアプリの編集画面で基準ページURLと目次URLを直してください。")
                }
                if !availableTags.isEmpty {
                    Section("タグ") {
                        ForEach(availableTags, id: \.self) { tag in
                            Button {
                                if selectedTags.contains(tag) {
                                    selectedTags.remove(tag)
                                } else {
                                    selectedTags.insert(tag)
                                }
                            } label: {
                                HStack {
                                    Text(tag)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if selectedTags.contains(tag) {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("サイトを追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") {
                        onAdd(title, availableTags.filter { selectedTags.contains($0) })
                    }
                }
            }
        }
    }
}
