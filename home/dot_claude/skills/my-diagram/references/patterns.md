# Structure patterns

Working fragments for `render_diagram.py --html`. Copy the closest one, then change the shapes to
fit the facts; do not bend the facts to fit the shapes. Each block passes the checks as it is.

## Drawing rules

- A fragment sits in a frame with 24px padding, so the drawing area is `width - 50`: use
  `viewBox="0 0 590 H"` at the default 640. An input that is one `<svg>` and nothing else fills
  the whole frame: use `viewBox="0 0 640 H"` and keep your own margin.
- Never shrink a drawing to fit. When it does not fit, make it taller, cut words, or split it.
- At 18px a Japanese character is 18px wide and a Latin one about 10px. SVG text does not wrap: a
  170px box holds 8 Japanese characters. Break a longer label with a second `<text>` 26px lower.
- Put a label at least 8px off its line, or give it `halo` where it must sit on a line.
- Route lines around boxes with horizontal and vertical segments. Draw lines first, boxes next,
  labels last.
- Use color for meaning only, with a word that says the same. Most boxes stay neutral.

| Class | Use |
|---|---|
| `box` / `zone` | Filled node / dashed boundary |
| `edge` / `link` / `line` | Line with an arrowhead / the same line without one, to join lines / pale guide |
| `dash` | Dashed line, for a reply or an optional path |
| `txt` | 18px label; add `strong`, `mid`, `end`, or `halo` |
| `t1` blue, `t2` green, `t3` amber, `t4` purple, `t5` red | Tone of a shape or a whole `<g>` |

CSS variables for anything else: `--ink`, `--muted`, `--line`, `--border`, `--surface`,
`--canvas`, `--stage`.

## Crossing a boundary

What sits on which side, and what passes through. Color only the crossing the reader must notice.
For a Homeport decision note fitting within 2–10 nodes, 1–4 zones, and 1–14 edges (no self-loops),
prefer built-in `chapters[].graph` (`layout: "layers"`) instead of rendering a PNG.

```html
<h1>社外へ出るのは住所だけ</h1>
<svg viewBox="0 0 590 500">
  <rect class="zone" x="1" y="1" width="588" height="126" rx="12"/>
  <rect class="zone t1" x="1" y="196" width="588" height="303" rx="12"/>
  <path class="edge" d="M130 104V250"/>
  <path class="edge" d="M130 306V400"/>
  <path class="edge t5" d="M230 428H460V104"/>
  <rect class="box" x="30" y="48" width="200" height="56" rx="8"/>
  <rect class="box" x="360" y="48" width="200" height="56" rx="8"/>
  <rect class="box" x="30" y="250" width="200" height="56" rx="8"/>
  <rect class="box" x="30" y="400" width="200" height="56" rx="8"/>
  <text class="txt strong" x="20" y="30">社外</text>
  <text class="txt strong t1" x="20" y="226">社内</text>
  <text class="txt mid" x="130" y="82">利用者の端末</text>
  <text class="txt mid" x="460" y="82">地図サービス</text>
  <text class="txt mid" x="130" y="284">受付サーバー</text>
  <text class="txt mid" x="130" y="434">予約の本体</text>
  <text class="txt" x="142" y="168">氏名・住所</text>
  <text class="txt" x="142" y="360">検証済みの予約</text>
  <text class="txt end strong t5" x="448" y="168">住所だけ</text>
</svg>
```

## States with a loop and a merge

Where work comes back, and where separate paths meet again. For a Homeport decision note fitting
within 2–10 nodes and 1–14 edges (no self-loops), prefer built-in `chapters[].graph`
(`layout: "flow"`) instead of rendering a PNG.

```html
<h1>失敗した送信は2つの道で戻る</h1>
<svg viewBox="0 0 590 480">
  <path class="edge" d="M140 66V150"/>
  <path class="edge t3" d="M240 166H350"/>
  <path class="edge t3" d="M350 192H240"/>
  <path class="edge" d="M140 206V290"/>
  <path class="edge t5" d="M450 206V290"/>
  <path class="edge t5 dash" d="M550 318H578V38H240"/>
  <path class="link" d="M140 346V385H450V346"/>
  <path class="edge" d="M295 385V422"/>
  <rect class="box" x="40" y="10" width="200" height="56" rx="28"/>
  <rect class="box t1" x="40" y="150" width="200" height="56" rx="28"/>
  <rect class="box t3" x="350" y="150" width="200" height="56" rx="28"/>
  <rect class="box t2" x="40" y="290" width="200" height="56" rx="28"/>
  <rect class="box t5" x="350" y="290" width="200" height="56" rx="28"/>
  <rect class="box" x="195" y="422" width="200" height="56" rx="28"/>
  <text class="txt mid" x="140" y="44">受付済み</text>
  <text class="txt mid strong t1" x="140" y="184">送信中</text>
  <text class="txt mid t3" x="450" y="184">再試行待ち</text>
  <text class="txt mid t2" x="140" y="324">完了</text>
  <text class="txt mid t5" x="450" y="324">要確認</text>
  <text class="txt mid" x="295" y="456">結果を通知</text>
  <text class="txt mid" x="295" y="152">失敗</text>
  <text class="txt mid" x="295" y="222">30秒後</text>
  <text class="txt" x="154" y="254">成功</text>
  <text class="txt end" x="438" y="254">3回失敗</text>
  <text class="txt mid" x="410" y="26">人が直して再開</text>
</svg>
```

## Exchange between people or systems over time

One lane each, time running down. The bars show who is busy, so overlap is visible.

```html
<h1>利用者は決済を待たずに戻れる</h1>
<svg viewBox="0 0 590 450">
  <path class="line" d="M85 52V440M295 52V440M505 52V440"/>
  <rect class="box t2" x="77" y="230" width="16" height="140" rx="4"/>
  <rect class="box" x="287" y="110" width="16" height="300" rx="4"/>
  <rect class="box t3" x="497" y="170" width="16" height="170" rx="4"/>
  <path class="edge" d="M85 110H285"/>
  <path class="edge" d="M303 170H495"/>
  <path class="edge dash t2" d="M287 230H95"/>
  <path class="edge dash" d="M497 340H305"/>
  <path class="edge dash" d="M287 410H87"/>
  <rect class="box" x="1" y="1" width="168" height="50" rx="8"/>
  <rect class="box" x="211" y="1" width="168" height="50" rx="8"/>
  <rect class="box" x="421" y="1" width="168" height="50" rx="8"/>
  <text class="txt strong mid" x="85" y="33">利用者</text>
  <text class="txt strong mid" x="295" y="33">注文サーバー</text>
  <text class="txt strong mid" x="505" y="33">決済会社</text>
  <text class="txt mid" x="188" y="98">注文する</text>
  <text class="txt mid" x="400" y="158">請求する</text>
  <text class="txt mid strong t2" x="190" y="218">受付を表示</text>
  <text class="txt t2" x="104" y="290">別の操作が</text>
  <text class="txt t2" x="104" y="316">できる時間</text>
  <text class="txt mid" x="400" y="328">決済の結果</text>
  <text class="txt mid" x="190" y="398">完了メール</text>
</svg>
```

## Two-by-two map

Where each candidate falls on two independent axes. Use a table when the position is not the point.

```html
<h1>先にやるのは左上の2件</h1>
<svg viewBox="0 0 590 500">
  <rect class="box t2" x="40" y="36" width="270" height="210"/>
  <rect class="box" x="310" y="36" width="270" height="210"/>
  <rect class="box" x="40" y="246" width="270" height="210"/>
  <rect class="box" x="310" y="246" width="270" height="210"/>
  <text class="txt strong t2" x="54" y="64">すぐやる</text>
  <text class="txt strong" x="324" y="64">計画してやる</text>
  <text class="txt strong" x="54" y="274">ついでにやる</text>
  <text class="txt strong" x="324" y="274">やらない</text>
  <text class="txt" x="40" y="22">効果が大きい ↑</text>
  <text class="txt" x="40" y="486">手間が少ない</text>
  <text class="txt end" x="580" y="486">手間が多い →</text>
  <g class="t2"><circle cx="80" cy="116" r="9" fill="var(--b)"/><circle cx="130" cy="186" r="9" fill="var(--b)"/></g>
  <g fill="var(--muted)"><circle cx="420" cy="136" r="9"/><circle cx="110" cy="366" r="9"/><circle cx="470" cy="396" r="9"/></g>
  <text class="txt" x="98" y="122">索引の追加</text>
  <text class="txt" x="148" y="192">画像の圧縮</text>
  <text class="txt" x="438" y="142">保存先の移行</text>
  <text class="txt" x="128" y="372">文言の修正</text>
  <text class="txt end" x="452" y="402">画面の刷新</text>
</svg>
```

## What changes in a structure

One drawing with the removed and the added parts in place, instead of two that must be compared.

```html
<h1>集計を予約の処理から切り離す</h1>
<svg viewBox="0 0 590 470">
  <path class="edge" d="M150 66V160"/>
  <path class="edge t5 dash" d="M150 216V390"/>
  <path class="edge t2" d="M250 188H350"/>
  <path class="edge t2" d="M450 216V280"/>
  <path class="edge t2" d="M450 336V418H250"/>
  <rect class="box" x="50" y="10" width="200" height="56" rx="8"/>
  <rect class="box" x="50" y="160" width="200" height="56" rx="8"/>
  <rect class="box" x="50" y="390" width="200" height="56" rx="8"/>
  <rect class="box t2" x="350" y="160" width="200" height="56" rx="8"/>
  <rect class="box t2" x="350" y="280" width="200" height="56" rx="8"/>
  <text class="txt mid" x="150" y="44">予約画面</text>
  <text class="txt mid" x="150" y="194">予約サーバー</text>
  <text class="txt mid" x="150" y="424">データベース</text>
  <text class="txt mid t2" x="450" y="194">＋ 順番待ち</text>
  <text class="txt mid t2" x="450" y="314">＋ 集計係</text>
  <text class="txt strong t5 halo" x="164" y="290">− 予約のたびに</text>
  <text class="txt strong t5 halo" x="164" y="316">　 集計する</text>
  <text class="txt end t2" x="438" y="372">1分ごとに</text>
  <text class="txt end t2" x="438" y="398">まとめて集計</text>
</svg>
```
