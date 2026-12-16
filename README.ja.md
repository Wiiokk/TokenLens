<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <a href="./README.en.md">English</a> · <a href="./README.ko.md">한국어</a> · <strong>日本語</strong> · <a href="./README.es.md">Español</a> · <a href="./README.fr.md">Français</a> · <a href="./README.de.md">Deutsch</a> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>Mac で AI の使用量、利用枠の残り、API 換算額を確認できます。</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Mac 版をダウンロード</strong></a> · <a href="./docs/guide.ja.md">ユーザーガイド</a> · <a href="./CHANGELOG.md">変更履歴</a> · <a href="./SUPPORT.md">プロジェクトを支援</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <strong>配布版</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>開発版</strong> <a href="./CHANGELOG.md">main (66)</a> 8 言語対応 · 複数アカウントと共有利用枠
</p>

## メニューバーで使用量を確認

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-ja-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-ja-dark.png">
    <img src="./docs/images/menu-ja-light.png" width="320" alt="Token Lens · メニューバー · サンプルデータ">
  </picture></a>
  <br><sub>メニューバー · サンプルデータ</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>利用枠の残りがひと目でわかる</strong><br>メニューバーで直近の使用量と利用枠の消費ペースを確認できます。データが十分に集まると、上限に達する予想時刻も表示されます。</p>
  <p><strong>リクエストを 1 件ずつたどる</strong><br>プロジェクトごとにモデル、キャッシュの読み書き、出力の内訳を確認し、別のモデルに切り替えた場合の費用を試算できます。</p>
  <p><strong>アカウントごとに利用枠を区別</strong><br>ビルド 66 から Codex のアカウントを識別し、共有利用枠に目印を付けられるようになりました。ニックネームと色はこの Mac だけに保存されます。</p>
</td>
</tr>
</table>

[↗ ダッシュボード · 英語版](./docs/images/overview-en.png)

## 使い始めるには

1. Apple シリコン搭載の Mac で macOS 26 以降を使用してください。[リリースページ](https://github.com/Wiiokk/TokenLens/releases/latest)から末尾が `macOS-arm64.zip` のファイルをダウンロードします。
2. 配布元を確認してから展開し、`Token Lens.app` を「アプリケーション」に移動します。配布版はローカル署名済みですが、Apple の公証は受けていません。

ローカル記録の集計に API キーは不要です。Codex の利用枠の自動照会と為替レートの自動更新は初期設定でオンになっており、設定でオフにできます。≈ は推定値です。実際の請求額は請求書でご確認ください。

[**ユーザーガイド →**](./docs/guide.ja.md)

## データソース

「設定 → データソース」で対象のクライアントとフォルダを選択し、サイドバーの「データソース」でファイル数と最終更新時刻を確認します。圧縮されたセッションの読み込みには `zstd` が必要です。

| サービス | 読み取れる情報 |
| --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | `~/.codex` または `$CODEX_HOME` 内のセッションとアーカイブ。ローカルの記録は Codex のものです。 |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Claude Code と Cowork の記録。claude.ai と連携すると利用枠を確認できます。チャットの同期は初期設定ではオフです。 |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Antigravity** | `~/.gemini` 内の使用量を含む記録。対応する CLI に Google アカウントでログインするとモデル別の利用枠を取得できます。 |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | Harness の記録。使用量の集計にキーは不要です。残高照会用の API キーは macOS のキーチェーンに保存されます。 |

---

[問題を報告](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [機能を提案](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [セキュリティ上の問題を非公開で報告](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [利用条件](./LICENSE)
