# HelloApp（MacなしiPhoneアプリ最小構成）

GitHub Actions の macOS ランナーで署名なし IPA をビルドし、
SideStore / AltStore で自分の Apple ID で署名して iPhone に入れるための最小サンプルです。

## 使い方

1. GitHub で新しいリポジトリを作る（公開リポジトリだと Actions の標準ランナーが無料・分制限なし）。
2. このフォルダの中身をすべてリポジトリの直下に置く
   （`.github` フォルダも含める。フォルダごと入れ子にしない）。
3. `main` ブランチへ push するか、Actions タブで「Build IPA」→「Run workflow」を押す。
4. 完了したら Actions の実行結果下部「Artifacts」から `HelloApp-ipa` をダウンロードする。
   中に入っている `HelloApp.ipa` が本体（Artifact は zip で包まれている）。
5. `HelloApp.ipa` を SideStore で開き、Apple ID で署名してインストールする。
6. 初回は iPhone の「設定 > 一般 > VPNとデバイス管理」で開発者を信頼する。
7. 無料 Apple ID の署名は 7 日で切れるので、切れる前に SideStore の
   「Refresh All」を押して更新する（Wi-Fi と LocalDevVPN が必要）。

## 注意

- 無料 Apple ID では同時に入れられるアプリは 3 つまで
  （SideStore 自体も 1 つに数えるので、自作は実質 2 つ）。
- App ID は週 10 個まで。Bundle ID（`com.example.helloapp`）を頻繁に変えないこと。
- プッシュ通知・iCloud など無料署名で使えない機能がある。
- SideStore の初回セットアップには Windows / Linux / Mac のいずれか 1 台で
  ペアリングファイルを作る作業が必要。
- 秘密情報（パスワード・トークン等）はリポジトリに入れないこと。
