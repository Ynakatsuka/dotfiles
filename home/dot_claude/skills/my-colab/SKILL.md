---
name: my-colab
description: >-
  Runs Python, notebooks, or training on a Google Colab GPU or TPU and brings the results back.
  Use only when the request names Colab (「Colab で回して」). Not for local or other cloud GPUs.
compatibility: Requires the official google-colab-cli on macOS or Linux, network access, and a Google account with access to the requested Colab runtime.
---

# Google Colab で実行する

割り振られた作業も、スキルを名指しされた作業も、許可されたデータで実行し、成果物を手元に
回収してランタイムの停止まで確かめる。

## 確保前

1. 入力、成果物のローカル保存先、GPU・TPU、期限、利用枠を確認する。入力のサイズ、転送先、
   チェックポイントの保存先は [データ転送](references/data-transfer.md) を確認する。
   アップロードできるデータと送信先の範囲を守る。本人の認可が要る場合は、操作できることを
   ランタイムの確保前に確認する。
2. `command -v colab` で見つからなければ `"$HOME/.local/bin/colab"` を確認する。
   `colab sessions` で既存ランタイムとサインインを確認し、一覧を控える。`colab usage` で残高と
   アカウント全体の毎時消費量を確認する。認証が必要なら [サインイン](references/sign-in.md) へ進む。
3. 指定機種を優先する。指定がなければ [機種と利用枠](references/accelerators.md) を使い、実行要件と
   期限を満たす構成から見込み消費ユニットが最小のものを選ぶ。指定機種で不足するか割り当てを
   拒否された場合は、依頼や適用される作業上の好みで認められた代替機種や再試行の条件に従う。
   その範囲で要件を満たせない場合や、機種・利用枠を許可の範囲外に変える場合はユーザーに確認する。
   別途必要な費用や利用枠の承認は確保前に得る。

## 確保、実行、回収

一意の名前を選び、停止確認まで控える。続く各コマンドで同じ `-s` を使う。認証や設定の
グローバルオプションを指定した場合は、停止と確認にも引き継ぐ。
**今回のランタイムは、途中の失敗や中断も含め、作業を離れる前に停止と確認へ進む。**

```bash
session="train-$(date +%Y%m%d-%H%M%S)-$$"
colab new -s "$session" --gpu T4
colab status -s "$session"
```

上の機種は例。TPU は `--tpu v5e1` など、選んだ機種を指定する。`new` が成功してから `status` を
実行し、機種と容量を確認する。GPU は `colab exec -s "$session"` から `nvidia-smi` を実行できる。
TPU メモリはフレームワーク、システム RAM は VM 上で確認する。確保が失敗したように見える場合は、
`colab sessions` を確保前の一覧と照合して、今回のランタイムが残っていないかを確認する。

| 用途 | コマンドまたは手順 |
| --- | --- |
| 入力と依存関係 | `colab upload -s "$session" ./data.csv /content/data.csv` と `colab install -s "$session" -r requirements.txt`。大きい転送や Drive は [データ転送](references/data-transfer.md)。 |
| 短い Python | `colab exec -s "$session" --timeout 120 -f train.py`。引数が必要ならアップロードし、`exec` の標準入力から `subprocess.run` で実行する。 |
| ノートブック | `colab exec -s "$session" --timeout 300 -f analysis.ipynb`。入力の隣の `analysis_output.ipynb` を書くため、既存出力があれば別ディレクトリに入力をコピーする。出力セルのエラーを確認する。 |
| 長い学習 | [バックグラウンド実行](references/background-training.md)。進捗を報告し、終了コードや停止条件に達するまで見届ける。 |
| 標準出力だけの単発 Python | `colab run -s "$session" --gpu T4 --timeout 120 smoke.py`。スクリプトパスより後ろはスクリプトの引数。新規 VM を使って解放するので、終了後は下の手順で残っていないか確かめる。 |
| 成果物とログ | `colab ls -s "$session" /content` で必要なファイルを確認し、`colab download -s "$session" /content/result.json ./result.json` で回収する。既存ファイルと衝突しない保存先を選び、内容を確認する。 |

## 停止と完了

1. 成功時は成果物、失敗時は調査に使えるログを回収する。回収に失敗しても停止へ進む。
2. `colab stop -s "$session"` を実行し、`colab sessions` のサーバー側一覧で名前と対応する
   割り当て ID が消えたことを確認する。`colab run` で解放済みなら一覧での確認で足りる。
   今回確保したランタイムだけを停止する。
3. 停止に失敗したら一覧を再確認し、対象が残っていれば原因を解消して停止と確認をやり直す。
   ローカルの名前が失われた場合、当該版が割り当て ID に対応していれば `colab stop -s "<ID>"`。
   導入済み版で止められない場合は [Colab のセッション管理画面](https://colab.research.google.com/)
   で特定できた対象を終了する。本人操作が必要なときは、対象名・割り当て ID・エラーを伝え、
   停止未確認として扱う。残った候補を一意に特定できない場合は他のランタイムに触れない。

機種、ジョブの成否、ローカル成果物とログ、停止確認の結果を報告する。
