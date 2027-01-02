# 解説の HTML に採用したデザイン原則

手書きで長い解説 HTML（`assets/note.html` ベース）を作るときに、この原則を使う（`my-explain` の HTML は専用レンダラが同原則を実装している）。計画・調査報告・監査・実験結果の報告書は手書きせず、`my-report` に従う。判断ノートの見た目は Homeport が決めるので、判断ノートでは読まない。書く前に「構成と部品」と「文章」の節を読み、テンプレートを変えるときや新しい要素を足すときは全体を読む。ユーザーの好み（`style.md`）と食い違うときは好みを優先する。

## 文字

- 本文は 16px、行間 1.7、字間 0.02em。14px 未満の文字は使わない。補足・タグ・結果表示も 14px にする。出典: [デジタル庁 タイポグラフィ](https://design.digital.go.jp/dads/foundations/typography/)（本文と UI は 16px 以上、14px 未満は原則不可、本文の行間は 1.5 倍以上で 1.7 前後が標準）
- 見出しは h1 20px・行間 1.5、h2 17px・行間 1.7 で、どちらも太字。階層は h1 → h2 の2段だけにする。出典: 同上（Std-20B-150、Std-17B-170）
- 文字を画像にしない。拡大 200% でも崩れないよう、幅と高さを固定せず rem で組む。出典: [デジタル庁 タイポグラフィのアクセシビリティ](https://design.digital.go.jp/dads/foundations/typography/accessibility/)、[Apple HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)（200% 以上の拡大に対応）
- 日本語の改行は `word-break: auto-phrase` で文節単位にする（対応ブラウザだけ効き、ほかでは通常の改行になる）。

## 色とコントラスト

- 文字と背景は 4.5:1 以上、意味のある枠線とアイコンは 3:1 以上。ライトとダークの両方で満たす。色の組み合わせを足すときは計算して確かめる。出典: [デジタル庁 カラー](https://design.digital.go.jp/dads/foundations/color/)、[Apple HIG Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode)
- 色だけで意味を伝えない。結果は「アイコン＋文言＋色」で示す（✓ 合格、⚠ 注意、✕ 失敗、− 未確認）。文言は消さない。出典: [デジタル庁 チップラベル](https://design.digital.go.jp/dads/components/chip-label/)、[GOV.UK Tag](https://design-system.service.gov.uk/components/tag/)、[Apple HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- 意味の色は色相を変えない（失敗は赤、合格は緑、注意は黄）。色数を増やさない。出典: [デジタル庁 カラー](https://design.digital.go.jp/dads/foundations/color/)、[デジタル庁 チップラベル](https://design.digital.go.jp/dads/components/chip-label/)

## 余白

- 8px を単位に、関連する要素 8px、まとまり 16px、セクション間 32px の3段で揃える。同じ種類の要素には同じ間隔を使い、近いものは関係が深く見えるようにする。出典: [デジタル庁 余白](https://design.digital.go.jp/dads/foundations/spacing/)

## 構成と部品

- 幅に上限を付けない。`body` と `main` に `max-width` を付けず、表示枠いっぱいに流す。PC の Inbox の左の列（900px 前後）では横に広く使い、スマホ（390px）では同じ HTML が縦に流れて横スクロールを出さない。画像の比較は広い画面では横に並べてスマホでは縦に積み、広い表は自分の枠の中だけで横に送る。
- 節は `h2` の見出しで区切る。Inbox はスマホで見出しごとに折りたたみ、PC では開いて全部出すので、見出しのない節を作らない。
- 1列で組み、大事なことを先に置く。結論は強調枠に1〜2文で書く。出典: [GOV.UK Layout](https://design-system.service.gov.uk/styles/layout/)、[GOV.UK Clear structure](https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/clear-structure/)
- タグは状態や分類を示すだけで、押せない。種類と対象の2つまでにする。出典: [デジタル庁 チップラベル](https://design.digital.go.jp/dads/components/chip-label/)、[GOV.UK Tag](https://design-system.service.gov.uk/components/tag/)
- 確かめたことは表にし、行見出しに `th scope="row"`、件数の要約を `caption` に書く。行の区切り線は残す。出典: [GOV.UK Table](https://design-system.service.gov.uk/components/table/)、[GOV.UK Summary list](https://design-system.service.gov.uk/components/summary-list/)
- リンクは下線付きで、タップ領域を高さ 48px（44pt 以上）取る。新しいタブで開くリンクは末尾に印を付ける。出典: [デジタル庁 リンクテキスト](https://design.digital.go.jp/dads/foundations/link-text/)、[Apple HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)（iOS の推奨 44×44pt）
- フォーカスは黒と黄の二重の輪で示す。出典: [デジタル庁 カラー](https://design.digital.go.jp/dads/foundations/color/)

## 文章

デジタル庁デザインシステムには文章の書き方のページがないため、GOV.UK の基準を日本語に当てはめる。

- スマホ（幅 390px）で読む前提で書く。PC でも同じ HTML が広がるだけにする。
- 理解と判断に要る情報だけを書く。過去の履歴、調べた経緯、試したことの羅列は書かない。今わかっている事実と、それが何を意味するかだけを残す。
- 節は中身を表す `h2` の見出しで区切る。1段落に1つの話題を2〜3文で書き、長くなったら段落を分ける。出典: [GOV.UK Clear structure](https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/clear-structure/)
- 書き上げた本文は `gemini-polish.md` の手順で Gemini に日本語を整えてもらい、事実・数値・識別子を元と照合する。

- 平易な言葉で、主語と動詞をはっきりさせ、一文を短くする。プロジェクトや資料固有の用語は初出で1文で説明する（一般的な業界用語の解説は省く）。出典: [GOV.UK Clear language](https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/clear-language/)
- 見出しは中身を表す言葉にし、大事な語を前に置く。「概要」のような汎用の見出しは使わない。出典: [GOV.UK Clear structure](https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/clear-structure/)
- リンクの文言はリンク先の名前にする。「こちら」「詳細」は使わない。出典: [GOV.UK Add links](https://guidance.publishing.service.gov.uk/writing-to-gov-uk-standards/writing-guidelines/add-links/)
- 画像の `alt` には、何が写っているかを一言で書く。
