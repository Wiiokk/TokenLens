<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <strong>日本語</strong> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-ja.jpg" width="1080" alt="Token Lens · 今月、トークンを何に使いましたか？"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Mac 版をダウンロード</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ 予告編をダウンロード · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.ja.md">使い方</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">更新履歴</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# 今月、トークンを何に使いましたか？

Token Lens は、AI ツールが Mac に書き出す利用記録を読み取ります。**Codex、Claude、Antigravity、DeepSeek** の利用量を比べ、急増した日からプロジェクトやセッションをたどって、きっかけになったリクエストを見つけられます。

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><img src="./docs/images/0.25/dashboard-operating-en.gif" width="992" alt="2 種類の利用枠、累積利用量、キャッシュの内訳を示す Token Lens のダッシュボード"></a>
  <br><sub>macOS ネイティブの画面 · 画像と動画にはサンプルデータを使用</sub>
</p>

<details>
<summary>ダッシュボードを拡大して見る</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-ja-dark.png">
    <img src="./docs/images/0.25/dashboard-ja-light.png" width="1080" alt="2 種類の利用枠、累積利用量、キャッシュの内訳を示す Token Lens のダッシュボード">
  </picture>
</p>

</details>

### Mac での操作を見る · 英語

[**01:00** · 予告編をダウンロード](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · 機能紹介](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · 操作ガイド](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**チャプター一覧**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

## エディタを開いたまま確認

<table>
<tr>
<td width="43%" valign="middle" align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><img src="./docs/images/0.25/hud-en.gif" width="400" alt="HUD を開いてサービスを切り替え、新着の返信を確認する様子"></a>
</td>
<td width="57%" valign="middle">
  <p><strong>リセットまで利用枠は持ちそう？</strong><br>ノッチや画面上部のカプセルにポインタを合わせ、サービスのアイコンをクリックします。残りの利用枠とリセット時刻に加え、記録が十分にある場合は使い切る時刻の目安も表示します。</p>
  <p><strong>今回の作業で使った量は？</strong><br><strong>Boost</strong> をオンにしてプロジェクトを選択。新しいリクエストだけを集計し、直近 1 分間のどこに処理が集中したかを折れ線で示します。</p>
  <p><strong>返事が必要なタスクは？</strong><br>返信、質問、承認依頼を区別してお知らせします。初期設定では質問と承認依頼が画面に残ります。デスクトップの相棒、リンもそばに置けます。</p>
</td>
</tr>
</table>

## 費用のかかったセッションをたどる

**セッション → タイムライン** で棒をクリックすると、新規入力、推論、出力、キャッシュ読み取りを下のコンテキストグラフと比較できます。クライアントがターン ID を残さない場合はリクエスト単位で表示します。**実行** では、ツールの呼び出しとモデルの応答が重なった時間帯を確認できます。

<details>
<summary><strong>サンプルのセッションをタイムラインで見る</strong></summary>

![サンプルのセッションをタイムラインで見る](./docs/images/0.25/sessions-en.png)

セッションの分類と会話全文の保存は個別に設定します。ローカルでの暗号化保存は初期設定ではオフです。ツールの入出力も別途選択できます。

</details>

## 3 ステップで始める

1. 上の ZIP をダウンロードして展開し、**Token Lens.app** を「アプリケーション」に移動します。アプリはローカル署名済みで、Apple の公証は受けていません。インストール済みの方はアプリで **アップデートを確認** を選択できます。
2. **データソース** でクライアントのフォルダから利用記録を読み取れることを確認します。ローカル集計に API キーは不要です。
3. サービスと期間を選び、**⌘2** でリクエストを開きます。言語はシステムに合わせるか、**設定 → 一般** で 8 言語から選択できます。

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [使い方](./docs/guide.ja.md)

## 対応クライアント

| 対応クライアント | 確認できる情報 |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | 現在とアーカイブ済みの Codex セッション、アカウントごとの利用枠の履歴、提供元が明示した共有枠。Codex のローカル記録だけでは Web チャットの利用量は測れません。 |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code と Cowork の利用量、取得できた利用枠、任意の claude.ai 会話同期。 |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | デスクトップ、IDE、CLI で利用量が記録されたステップ。対応する CLI にログインしている場合、モデルごとの利用枠も取得できます。 |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness のセッションと識別可能な DeepSeek リクエスト。アカウント残高の確認には API キーが必要です。 |

**≈** は推定値です。API 換算額は既知の単価で計算します。価格が不明でもトークン数には含めます。実際の請求額は提供元の明細をご確認ください。

## Mac に残るデータ

利用量のインデックスはローカルに保存されます。Codex の利用枠の自動確認と為替レートの更新は初期設定でオンです。アカウントや価格の照会、任意の同期、アプリの更新には通信が発生します。共有前に書き出した内容を確認し、必要に応じてプロジェクト名を隠してください。認証情報、生のログ、会話は公開の Issue に投稿しないでください。

[Liquid Glass · HUD · リン](./docs/guide.ja.md#desktop)

---

**[Token Lens を支援](./SUPPORT.md)** &nbsp; · &nbsp; [不具合の報告・機能の提案](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [セキュリティの問題を非公開で報告](./SECURITY.md) &nbsp; · &nbsp; [利用条件](./LICENSE)

公式配布版は個人の非商用利用に限り無料です。ソースは閲覧用に公開しています。改変、再配布、商用利用には事前の書面による許可が必要です。第三者のコードには各ライセンスが適用されます。 [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
