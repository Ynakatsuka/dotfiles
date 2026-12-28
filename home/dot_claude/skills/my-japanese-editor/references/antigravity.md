# Antigravityによる書き直し

文章推敲ではAntigravity CLI経由のGeminiを既定の書き直し担当にする。意味とトーンの判定は、
呼び出し元のモデルが原文と候補を直接比較して行う。通常の推敲依頼は追加確認なしで進める。
本文の送信範囲と例外を適用し、Gemini を使わなかった場合は理由を報告する。

## 初回の書き直し

1回の呼び出しで送る`original`は合計で約2,500字までにする。長いほどGeminiの思考が長引き、
120秒の制限内に応答が終わらなくなる。超える原稿は見出しや段落の切れ目で分け、塊ごとに別の
呼び出しとして実行する。並列に実行してよいが、入出力ファイルは塊ごとに分ける。

原稿全体を一つの `original` に入れる。長い原稿は分けた塊ごとに次の JSON を組み立てる。

```json
{
  "blocks": [
    {
      "id": "p001",
      "original": "書き直す原稿",
      "guidance": "ユーザーが今回指定した条件。なければ省略する"
    }
  ]
}
```

書き込み可能な作業領域に今回専用の一時ディレクトリを作る。以下の `job_dir` にその絶対パス、
`skill_root` にこのスキルの `SKILL.md` があるディレクトリの絶対パスを設定する。
JSON エンコーダーかファイル書き込みツールで `rewrite.json` と `repair.json` を作る。
シェルによってはヒアドキュメントを作る段階で既定の一時領域に書き込むため、JSON はファイルから
標準入力に渡し、スクリプト自身の一時領域は `TMPDIR` で指定する。
コマンド実行のタイムアウトは180秒（180000ミリ秒）以上にする。

```bash
TMPDIR="$job_dir" python3 "$skill_root/scripts/rewrite_with_antigravity.py" rewrite \
  < "$job_dir/rewrite.json" >| "$job_dir/rewrite-result.json"
```

原稿は JSON ファイルの中だけに置く。`>|` は zsh の `noclobber` が有効でも同じ試行の出力を更新する。

出力は入力と同じ`id`順の次のJSONで、書き直した本文は`blocks[].text`から読む。`candidate`キーは
出力に存在しない。

```json
{
  "blocks": [
    {
      "id": "p001",
      "text": "書き直された本文"
    }
  ]
}
```

## 問題箇所の修復

照合で見つかった問題だけを`issues`に入れる。一般的なチェックリストを追加しない。

```json
{
  "blocks": [
    {
      "id": "p001",
      "original": "最初の原稿",
      "candidate": "Geminiの候補",
      "issues": [
        "原文では実施予定だが、候補では実施済みになっている"
      ]
    }
  ]
}
```

```bash
TMPDIR="$job_dir" python3 "$skill_root/scripts/rewrite_with_antigravity.py" repair \
  < "$job_dir/repair.json" >| "$job_dir/repair-result.json"
```

入力の`candidate`は、直前のrewrite出力の`blocks[].text`を入れるキーである。

出力の形式はrewriteと同じで、修復後の本文は`blocks[].text`から読む。

```json
{
  "blocks": [
    {
      "id": "p001",
      "text": "修復された本文"
    }
  ]
}
```

修復は一度だけ行い、最初の原文と再照合する。

## 利用不能とする条件

スクリプトが非ゼロで終了した場合は、Antigravityを利用できないものとして現在のモデルへ切り替える。
対象には次を含む。

- `agy`が見つからない。
- 指定モデル`gemini-helium-medium`を利用できない、または認証に失敗した。
- タイムアウト（`timed out after 120s`など）、拒否、CLIエラーが発生した。
- Geminiがツールを呼び出した。
- 応答がJSONでない、IDが欠落・重複する、本文が空である。
- 実際に使われたモデルを指定値として確認できない。

本文の手順に従い、現在のモデルで失敗した箇所を仕上げる。原稿を分けた場合は失敗した塊だけを
扱う。同じ Antigravity 呼び出しの再試行は行わない。
