# アクセラレータの選択と利用枠

- `colab new --help` で CLI が受け付ける種類を確認する。v0.7.4 は GPU が
  `T4`・`L4`・`G4`・`A100`・`H100`、TPU が `v5e1`・`v6e1`。
  この版には、アカウントごとの割り当て候補や機種別の消費レートを、確保前に一覧取得するコマンドがない。
- 候補は利用枠のあるアカウントで Colab のノートブックを開き、
  「ランタイム」→「ランタイムのタイプを変更」のハードウェア アクセラレータ欄で確認する。
  空き状況は変動する。確保して確認するのは今回のジョブに使う機種だけにする。

| 機種 | 公称デバイスメモリ | 使いどころと出典 |
| --- | --- | --- |
| `T4` | 16 GB GDDR6 | FP16 や INT8 で収まる小規模な推論、CUDA の動作確認。ネイティブ BF16・FP8 非対応。[NVIDIA T4](https://www.nvidia.com/en-us/data-center/tesla-t4/) |
| `L4` | 24 GB GDDR6 | 24 GB クラスで収まる BF16 の軽量な学習や、対応カーネルでの FP8 推論。[NVIDIA L4](https://www.nvidia.com/en-us/data-center/l4/) |
| `G4` | 96 GB GDDR7 | RTX PRO 6000 Blackwell Server Edition。長い系列や大きいバッチなど、80 GB クラスを超える BF16・FP8 ジョブにも使える。[Colab リリースノート](https://colab.research.google.com/notebooks/relnotes.ipynb)、[NVIDIA RTX PRO 6000](https://www.nvidia.com/en-us/data-center/rtx-pro-6000-blackwell-server-edition/) |
| `A100` | 40 / 80 GB HBM | BF16 の学習や推論で、L4 の容量やメモリ帯域が足りないときの候補。ネイティブ FP8 非対応。容量は割り当てを確認する。[NVIDIA A100](https://www.nvidia.com/en-us/data-center/a100/) |
| `H100` | 80 GB HBM3 | 高いメモリ帯域を活かせる大規模な BF16 学習や、Hopper 対応カーネルでの FP8 学習・推論。[NVIDIA H100](https://www.nvidia.com/en-us/data-center/h100/) |
| `v5e1` | 16 GiB HBM（1 チップ） | TPU 対応のコードで、小規模な BF16 学習や推論を行う場合の候補。[Google Cloud TPU v5e](https://docs.cloud.google.com/tpu/docs/v5e) |
| `v6e1` | 32 GiB HBM（1 チップ） | TPU 対応の Transformer などの BF16 学習・推論で、v5e より容量や処理性能が必要な場合の候補。[Google Cloud TPU v6e](https://docs.cloud.google.com/tpu/docs/v6e) |

- 重み、活性化、勾配、オプティマイザ状態、一時バッファなど、実行時のピークを見積もる。
  系列長やバッチサイズを反映し、実際に使えるデバイスメモリに余裕を持たせる。
  24 GB クラスに収まらない CUDA ジョブは `A100`・`H100`・`G4` から必要容量を満たす構成を選ぶ。
  ネイティブ BF16 が必須なら `T4` を外す。CUDA で FP8 が必須なら `L4`・`G4`・`H100` のうち、
  必要な FP8 形式を使うライブラリ、CUDA バージョン、カーネルが対応する機種に絞る。
  TPU は JAX などの TPU 対応バックエンドで、処理に必要な演算や精度を使える場合に比較する。
  [NVIDIA Transformer Engine の対応表](https://docs.nvidia.com/deeplearning/transformer-engine/support_matrix.html)
- データの展開や CPU オフロードに使うシステム RAM も別に見積もり、足りる構成に絞る。
  必要なら対応機種で `--high-mem` を使う。確保後は GPU の VRAM を `nvidia-smi`、
  TPU の HBM をフレームワークの表示、システム RAM を VM 上で確認する。
- 候補ごとに、モデル・系列長・バッチサイズ・精度・実装が近い過去ログや公開ベンチマークから
  秒/ステップやトークン/秒を見積もる。長い学習では全エポック・全 fold に外挿し、
  起動後のデータ準備、コンパイル、評価、保存にかかる時間も足す。
  **総ユニットの見込み = 確保から停止までの見込み時間（時） × 毎時ユニット**。
  毎時ユニットは同じアカウント・構成での直近の `colab usage` を参考にする。
  毎時レートが 2 倍でも、完了までの時間が半分未満なら総ユニットは少なくなる。
  比較に足りない値は前提や不明点を明示し、実ジョブに使う 1 台で見積もりを更新する。
- 稼働時の目安は `colab usage` で測る。開始前と対象ランタイムの稼働中に実行し、
  `Active assignments` と `Usage rate` を確認する。対象1台だけが稼働中なら、表示された毎時レートを
  その実行条件での目安にできる。複数台が稼働している場合はアカウント合計なので、
  個々の GPU のレートには使わない。確認のためだけに複数の機種を順に確保しない。
  長い学習は、選んだ機種でウォームアップ後の短い区間の速度と毎時レートを確認し、
  残り時間・ユニットを再計算する。残高や期限に収まる見込みが立たなければ、継続前にユーザーに確認する。

CLI の受け付ける指定は導入済み版のヘルプを優先する。割り当てや停止の仕様は
[公式 Colab CLI のセッション管理](https://github.com/googlecolab/google-colab-cli/blob/main/docs/01_session_management.md)
を参照する。
