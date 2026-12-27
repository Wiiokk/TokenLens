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
  <a href="#start">インストール</a> &nbsp; · &nbsp; <a href="#flow">使用量と費用</a> &nbsp; · &nbsp; <a href="#live">利用枠</a> &nbsp; · &nbsp; <a href="#turns">セッション</a> &nbsp; · &nbsp; <a href="#work">エージェント</a> &nbsp; · &nbsp; <a href="#projects">プロジェクト</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">対応サービス</a> &nbsp; · &nbsp; <a href="#help">よくある質問</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-ja-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-ja-light.png"><img src="./docs/images/0.25/dashboard-operating-en.gif" alt="2 種類の利用枠、累積利用量、キャッシュの内訳を示す Token Lens のダッシュボード" width="992"></picture></a>
  <br><sub>macOS ネイティブの画面 · 画像と動画にはサンプルデータを使用 · 追加のデモは英語版で収録しています</sub>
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

<a id="flow"></a>

## トークンの 61.3% を占めるのに、費用は 6.4%？

サンプルの 1 か月分を見てみましょう。全 **5,930 万トークン**のうち、**3,640 万**がキャッシュの読み取りです。API 換算額は合計 **105.11 米ドル**で、読み取り分は **6.77 米ドル**。この例のモデルでは、キャッシュを読む単価が新規入力より安く設定されています。

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-en.png"><img src="./docs/images/0.25/tour/flow-en.gif" alt="8 件のプロジェクトでキャッシュ読み取りを選び、同じ 560 件の記録をトークン数と API 換算額で比較" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">トークン数で見る · 61.3%</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">費用で見る · 6.4%</a></sub>
</p>

**使用量フロー**（⌘9）を開き、プロジェクトからモデルまで帯をたどります。右側でキャッシュの読み取りを選び、そのまま **API 換算額**に切り替えてください。下端の数字は全体に占める割合、図の中の数字は選んだ部分の内訳です。

個別の呼び出しは**リクエスト一覧**（⌘2）で確認できます。プロジェクトかモデルで絞り込み、行を開いて新規入力、キャッシュ読み取り、出力を比較します。絞り込んだ結果だけを CSV に書き出せます。

<details>
<summary>同じ使用量に別のモデルの単価を適用すると？</summary>

**セッション**で行を選び、**モデルの費用を比較**を開きます。下の別の例では、同じ 160 件に 2 通りの単価を当てると、**41.89 米ドル**と **4.61 米ドル**になります。プロンプトの再送はありません。回答の品質は比較の対象外です。

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-en.png"><img src="./docs/images/0.25/tour/reprice-en.png" width="600" alt="同じ使用量に別のモデルの単価を適用すると？"></a>
</p>

</details>

<a id="live"></a>

## エディタを開いたまま確認

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-en.png"><img src="./docs/images/0.25/tour/capsule-en.webp" alt="ノッチのない画面でカプセルを開き、ChatGPT から Antigravity に切り替えて閉じる様子" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="./docs/images/0.25/tour/history-en.png" width="467" alt="利用枠の実測値とリセット、その時間帯のローカル作業"></a>
</p>

<p><strong>リセットまで利用枠は持ちそう？</strong><br>ノッチや画面上部のカプセルにポインタを合わせ、サービスのアイコンをクリックします。残りの利用枠とリセット時刻に加え、記録が十分にある場合は使い切る時刻の目安も表示します。</p>

<p><strong>返事が必要なタスクは？</strong><br>返信、質問、承認依頼を区別して通知します。初期設定では質問と承認依頼が画面に残ります。</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-en.png"><img src="./docs/images/0.25/tour/reply-en.webp" alt="ノッチの下に新しい返信が現れ、閉じると吸い込まれる様子" width="520"></picture></a><br><sub>× の周りのリングは残り時間です。通知を閉じても承認は保留のままです。</sub>
</p>

### 今回の作業だけを計測する

リファクタリングを始める前に **Boost** をオンにし、対象のプロジェクトを選びます。ほかのセッションが動いていても、選んだ作業のカウンターはゼロから始まります。ダッシュボードには今日の合計が残り、Boost を止めても履歴は消えません。

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="./docs/images/0.25/tour/live-en.png" width="992" alt="5 時間と週間の利用枠の上に、Boost の加算分と直近のリクエストを表示"></a>
</p>

<details>
<summary>短期と長期の傾向をリセット時刻と照らし合わせる</summary>

短時間にリクエストが集中しても、長期のペースは一定のことがあります。小さな棒グラフをクリックすると両方の期間を確認できます。時間幅は最近の利用状況に応じて変わります。

<p align="center">
  <a href="./docs/images/0.25/tour/pace-en.png"><img src="./docs/images/0.25/tour/pace-en.png" width="404" alt="短期はサンプルを収集中、長期にはすでに傾向を表示"></a>
</p>

棒はこの Mac で確認できたトークン数です。利用枠の予測はアカウントの実測値が届くたびに補正されます。Codex はアカウントごとに履歴が分かれています。履歴を開けばリセット前後に動いていたプロジェクトもわかります。

</details>

<a id="turns"></a>

## 47 ターン目に増えたのは？

**T47** で新たに **12.7k トークン**を使い、キャッシュから **7.82k** を読みました。上段は各ターンで増えた量、下段はコンテキストの使用量です。クライアントが圧縮を記録した位置には破線が入ります。

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="./docs/images/0.25/tour/timeline-en.png" width="760" alt="47 ターン目の詳細と、上限 272k のコンテキスト曲線に沿う圧縮マーカー"></a>
</p>

**セッション → タイムライン** で棒をクリックすると、新規入力、推論、出力、キャッシュ読み取りを下のコンテキストグラフと比較できます。クライアントがターン ID を残さない場合はリクエスト単位で表示します。**実行** では、ツールの呼び出しとモデルの応答が重なった時間帯を確認できます。

<details>
<summary><strong>サンプルのセッションをタイムラインで見る</strong></summary>

![サンプルのセッションをタイムラインで見る](./docs/images/0.25/sessions-en.png)

セッションの分類と会話全文の保存は個別に設定します。ローカルでの暗号化保存は初期設定ではオフです。ツールの入出力も別途選択できます。

</details>

<a id="work"></a>

## 返事を待っているのはどのエージェント？

**エージェント**（⇧⌘A）を開くと、ここでは 3 件のうち 2 件が入力待ちです。タスクの詳細を確認して元のクライアントに戻ったり、対応するローカル CLI 向けにメッセージを下書きしたりできます。

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="./docs/images/0.25/tour/task-en.png" width="860" alt="Atlas Studio と Orbit Notes は入力待ち、Gallery は作業中"></a>
</p>

### 2 分 30 秒の内訳を追う

**実行**（⇧⌘E）で、最初のトークンまで **4.6 秒**、全 **2 分 30 秒**のうちツールが動いていたのは **2 分 2 秒**とわかります。帯が重なる時間を単純に足すと二重に数えてしまいます。残る **28 秒**はこの記録だけでは特定できません。

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="./docs/images/0.25/tour/execution-en.png" width="992" alt="コマンド、コネクタ、検索、サブエージェントの並列実行を同じ時間軸で表示"></a>
</p>

<a id="projects"></a>

## 忙しかった 1 日から、1 か月のプロジェクトへ

**傾向**（⌘3）で日付を固定して 2 つの期間を比べ、費用の差をプロジェクト別またはモデル別に表示します。ウォーターフォール図で増減がどう相殺されたかを追えます。**モデル**（⌘4）では記録がある場合に速度、遅延、推論の強度を比較できます。

この**月間マップ**には 8 件のプロジェクトがあります。円の大きさはトークン数、色は主なモデル、線は同じ日に動いたプロジェクト同士を表します。**プロジェクト**（⌘5）では個々のセッションと節目を時系列にたどれます。

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="./docs/images/0.25/tour/atlas-en.png" width="444" alt="同じ日に動いた 8 件のプロジェクトを線で結んだ月間マップ"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="./docs/images/0.25/tour/report-en.png" width="335" alt="プロジェクト名、セッション名、金額を隠した 204 件のリクエストの週間レポート"></a>
</p>

**週間レポート**はプロジェクト名、セッション名、金額を個別に隠せます。プレビューを確認してから PNG で保存してください。CSV は別名を使っても時刻、モデル名、費用が残ることがあります。

<details>
<summary>プロジェクトごとに 1 日の作業を再生する</summary>

**利用時間帯**（⌘7）のヒートマップはトークン数、リクエスト数、費用で切り替えられます。日付を選んで再生すると、何もなかった時間を飛ばしながらプロジェクトごとの動きを追えます。

<p align="center">
  <a href="./docs/images/0.25/tour/heat-en.png"><img src="./docs/images/0.25/tour/heat-en.png" width="928" alt="プロジェクトごとに 1 日の作業を再生する"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass、デスクトップ HUD、リン

ウインドウを動かしたとき、サイドバー越しに壁紙の色が移る様子に注目してください。**設定 → 外観**で透明度や背景のグリッドを調整できます。HUD は素材を選び、作業中と待機中の光り方、通知を残す時間も設定できます。

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-en.png"><img src="./docs/images/0.25/tour/glass-en.webp" alt="Mac のデスクトップ上を動く Liquid Glass のウインドウ" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-en.png"><img src="./docs/images/0.25/tour/ling-en.webp" alt="予告編の最後にリンがシグナルのリングに飛び込む" width="411"></picture></a><br><sub>予告編の 00:15 に Mac で収録した Liquid Glass、00:55 にリンが登場します</sub>
</p>

サイドバーから**リン**をデスクトップに呼んでみましょう。集中タイマーを始めたり、今日の使用量を確認したり、おやつをあげたりできます。お気に入りにはハートが付きます。

<details>
<summary>リンの 25 分間の集中タイマーと今日のモデル別使用量</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-en.png"><img src="./docs/images/0.25/tour/companion-en.png" width="800" alt="リンの 25 分間の集中タイマーと今日のモデル別使用量"></a>
</p>

</details>

<a id="start"></a>

## 3 ステップで始める

1. 上の ZIP をダウンロードして展開し、**Token Lens.app** を「アプリケーション」に移動します。アプリはローカル署名済みで、Apple の公証は受けていません。インストール済みの方はアプリで **アップデートを確認** を選択できます。
2. **データソース** でクライアントのフォルダから利用記録を読み取れることを確認します。ローカル集計に API キーは不要です。
3. サービスと期間を選び、**⌘2** でリクエストを開きます。言語はシステムに合わせるか、**設定 → 一般** で 8 言語から選択できます。

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [使い方](./docs/guide.ja.md)

<a id="clients"></a>

## 対応クライアント

| 対応クライアント | 確認できる情報 |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | 現在とアーカイブ済みの Codex セッション、アカウントごとの利用枠の履歴、提供元が明示した共有枠。Codex のローカル記録だけでは Web チャットの利用量は測れません。 |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code と Cowork の利用量、取得できた利用枠、任意の claude.ai 会話同期。 |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | デスクトップ、IDE、CLI で利用量が記録されたステップ。対応する CLI にログインしている場合、モデルごとの利用枠も取得できます。 |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness のセッションと識別可能な DeepSeek リクエスト。アカウント残高の確認には API キーが必要です。 |

**≈** は推定値です。API 換算額は既知の単価で計算します。価格が不明でもトークン数には含めます。実際の請求額は提供元の明細をご確認ください。

Antigravity はクライアント単位で集計するため、複数の提供元のモデルが含まれることがあります。他の表示と重複する場合があり、4 つの合計を足すと同じリクエストを二重に数えることがあります。

<a id="help"></a>

## よくある質問

<details>
<summary>ファイルが見つかったのに使用量が空なのはなぜ？</summary>

サービスと対象の日付を確認し、**データソース**（⌘8）で使用量を含む最近の記録を探します。Codex の圧縮ログには **zstd** が必要です。書き込みが完了したら **⌘R** で更新します。

</details>

<details>
<summary>トークンが表示されているのに利用枠が「—」なのは？</summary>

ローカルのログに使用量があっても、利用枠の値が届いていない場合があります。ログイン中のアカウントと最終取得時刻を確認してください。「—」は未取得を表すので、使い切ったとは限りません。

</details>

<details>
<summary>新しいモデルの単価はどこで確認できますか？</summary>

**設定 → 料金**で正確なモデル ID を検索し、価格とローカルルールを確認します。単価が不明な分もトークン数には含まれます。費用には単価がわかる分だけを集計します。

</details>

## Mac に残るデータ

利用量のインデックスはローカルに保存されます。Codex の利用枠の自動確認と為替レートの更新は初期設定でオンです。アカウントや価格の照会、任意の同期、アプリの更新には通信が発生します。共有前に書き出した内容を確認し、必要に応じてプロジェクト名を隠してください。認証情報、生のログ、会話は公開の Issue に投稿しないでください。

[Liquid Glass · HUD · リン](./docs/guide.ja.md#desktop)

---

**[Token Lens を支援](./SUPPORT.md)** &nbsp; · &nbsp; [不具合の報告・機能の提案](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [セキュリティの問題を非公開で報告](./SECURITY.md) &nbsp; · &nbsp; [利用条件](./LICENSE)

公式配布版は個人の非商用利用に限り無料です。ソースは閲覧用に公開しています。改変、再配布、商用利用には事前の書面による許可が必要です。第三者のコードには各ライセンスが適用されます。 [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
